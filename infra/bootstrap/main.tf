# One-time setup, applied by a person (not by the pipeline). Everything here is free or almost free,
# and changes rarely. It also holds what the pipeline must not be able to change: its own permissions.
#
#   terraform -chdir=infra/bootstrap init
#   terraform -chdir=infra/bootstrap apply
#
# Its state stays on your laptop (terraform.tfstate, not in git).

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.75" }
  }
}

provider "aws" {
  region = "eu-west-3"
}

variable "github_sub_prefix" {
  description = "Start of the 'sub' claim in GitHub's token: gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix"
  type        = string
}

variable "create_github_oidc_provider" {
  description = "true if this AWS account has no GitHub OIDC provider yet. Leave false to reuse the existing one."
  type        = bool
  default     = false
}

data "aws_caller_identity" "me" {}

locals {
  name    = "guess-my-drawing"
  account = data.aws_caller_identity.me.account_id
}

# ---- Where the pipeline keeps the state of infra/app (so the laptop and the pipeline share it)

resource "aws_s3_bucket" "state" {
  bucket        = "${local.name}-tfstate-${local.account}" # bucket names are global: the account ID makes it unique
  force_destroy = true                                     # lets "terraform destroy" delete it with its contents
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration { status = "Enabled" } # every old state is kept, in case one gets broken
}

# ---- Where the images go

resource "aws_ecr_repository" "app" {
  name         = local.name
  force_delete = true # lets "terraform destroy" delete it with its images
}

# ---- The two roles ECS needs

resource "aws_iam_role" "task_execution" {
  name = "${local.name}-task-execution" # used by ECS to pull the image and write the logs
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ecs-tasks.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "task_execution" {
  role       = aws_iam_role.task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role" "infrastructure" {
  name = "${local.name}-infrastructure" # used by Express Mode to create the load balancer, certificate, scaling...
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ecs.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "infrastructure" {
  role       = aws_iam_role.infrastructure.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSInfrastructureRoleforExpressGatewayServices"
}

# ---- GitHub: AWS trusts GitHub's tokens (OIDC), so no AWS key is stored in GitHub

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_github_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 0 : 1 # already there: only read it, never change or delete it
  url   = "https://token.actions.githubusercontent.com"
}

locals {
  github_oidc_arn = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn
}

# ---- The role the pipeline uses: only the main branch of this one repository can use it

resource "aws_iam_role" "deploy" {
  name = "${local.name}-deploy"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = local.github_oidc_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "${var.github_sub_prefix}:ref:refs/heads/main"
        }
      }
    }]
  })
}

# Least privilege: push to this repository, run infra/app (its state, its log group, its service),
# and hand the two ECS roles to ECS. No IAM changes: the pipeline cannot give itself more rights.
resource "aws_iam_role_policy" "deploy" {
  name = "deploy"
  role = aws_iam_role.deploy.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "LogInToEcr", Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
      {
        Sid    = "PushToThisRepository"
        Effect = "Allow"
        Action = ["ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
        "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage"]
        Resource = aws_ecr_repository.app.arn
      },
      { Sid = "ListTheStateBucket", Effect = "Allow", Action = "s3:ListBucket", Resource = aws_s3_bucket.state.arn },
      {
        Sid      = "ReadAndWriteTheAppState"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"] # DeleteObject: for the lock file
        Resource = ["${aws_s3_bucket.state.arn}/app.tfstate", "${aws_s3_bucket.state.arn}/app.tfstate.tflock"]
      },
      {
        Sid      = "ManageTheLogGroup"
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy", "logs:ListTagsForResource"]
        Resource = "arn:aws:logs:eu-west-3:${local.account}:log-group:/ecs/${local.name}*"
      },
      { Sid = "ListLogGroups", Effect = "Allow", Action = "logs:DescribeLogGroups", Resource = "*" },
      {
        Sid    = "ManageThisService"
        Effect = "Allow"
        Action = ["ecs:CreateExpressGatewayService", "ecs:UpdateExpressGatewayService",
          "ecs:DeleteExpressGatewayService", "ecs:DescribeExpressGatewayService",
        "ecs:DescribeServices"] # Terraform checks for a leftover service with the same name before creating
        Resource = "arn:aws:ecs:eu-west-3:${local.account}:service/default/${local.name}"
      },
      { Sid = "ServiceRegistersTaskDefinitions", Effect = "Allow", Action = "ecs:RegisterTaskDefinition", Resource = "*" },
      # Creating an Express service also needs these (AWS Service Authorization Reference, "dependent actions")
      {
        Sid      = "CreateNeedsTheDefaultCluster"
        Effect   = "Allow"
        Action   = "ecs:CreateCluster"
        Resource = "arn:aws:ecs:eu-west-3:${local.account}:cluster/default"
      },
      {
        Sid      = "CreateNeedsAGateway"
        Effect   = "Allow"
        Action   = ["ecs:CreateGateway", "ecs:AssociateGatewayWithCluster"]
        Resource = "*"
      },
      {
        Sid       = "TagOnlyWhileCreating"
        Effect    = "Allow"
        Action    = "ecs:TagResource"
        Resource  = "*"
        Condition = { StringEquals = { "ecs:CreateAction" = ["CreateExpressGatewayService", "CreateCluster", "RegisterTaskDefinition"] } }
      },
      {
        Sid      = "PassOnlyTheTwoEcsRoles"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = [aws_iam_role.task_execution.arn, aws_iam_role.infrastructure.arn]
        Condition = {
          StringEquals = { "iam:PassedToService" = ["ecs-tasks.amazonaws.com", "ecs.amazonaws.com"] }
        }
      },
    ]
  })
}

output "deploy_role_arn" {
  description = "Put it in the GitHub secret AWS_DEPLOY_ROLE_ARN"
  value       = aws_iam_role.deploy.arn
}
