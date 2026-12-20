# The running app: applied by the pipeline on every push to main.
# If nothing exists, it creates everything. If only the image tag changed, it only deploys the new image.
#
#   terraform -chdir=infra/app init -backend-config="bucket=guess-my-drawing-tfstate-<account id>"
#   terraform -chdir=infra/app apply -var image_tag=<commit>
#
# Needs infra/bootstrap first (state bucket, image repository, roles).

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.75" }
  }
  backend "s3" {
    # bucket: given to "terraform init" with -backend-config, so the account ID is not written in git
    key          = "app.tfstate"
    region       = "eu-west-3"
    use_lockfile = true # two applies at the same time would break the state: the second one waits
  }
}

provider "aws" {
  region = "eu-west-3"
}

variable "image_tag" {
  description = "The commit to run, for example 1c4baf3. The image must already be in ECR."
  type        = string
}

data "aws_caller_identity" "me" {}

locals {
  name    = "guess-my-drawing"
  account = data.aws_caller_identity.me.account_id
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${local.name}" # created here, so "terraform destroy" deletes it too
  retention_in_days = 7
}

resource "aws_ecs_express_gateway_service" "app" {
  service_name            = local.name
  execution_role_arn      = "arn:aws:iam::${local.account}:role/${local.name}-task-execution"
  infrastructure_role_arn = "arn:aws:iam::${local.account}:role/${local.name}-infrastructure"
  cpu                     = "1024"
  memory                  = "2048"
  health_check_path       = "/health"

  primary_container {
    image          = "${local.account}.dkr.ecr.eu-west-3.amazonaws.com/${local.name}:${var.image_tag}"
    container_port = 8000
    aws_logs_configuration {
      log_group         = aws_cloudwatch_log_group.app.name
      log_stream_prefix = "app" # the provider docs say optional, but the AWS API requires it
    }
  }

  scaling_target {
    min_task_count = 1 # exactly one task: the votes live in its memory
    max_task_count = 1
    # AWS's defaults, written out: left empty, the provider fails with "inconsistent result after apply"
    auto_scaling_metric       = "AVERAGE_CPU"
    auto_scaling_target_value = 60
  }
}

output "url" {
  value = aws_ecs_express_gateway_service.app.ingress_paths[0].endpoint
}
