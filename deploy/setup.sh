#!/usr/bin/env bash
# One-time AWS setup. Safe to run twice: anything that already exists is reused, never changed.
#
#   deploy/setup.sh OWNER/REPO
#
# Creates: the ECR repository, the two roles ECS needs, the GitHub OIDC provider,
# and the role GitHub Actions uses to deploy (only from the main branch of OWNER/REPO).
set -euo pipefail

REGION=eu-west-3
NAME=guess-my-drawing
REPO=${1:?usage: deploy/setup.sh OWNER/REPO}
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
OIDC=arn:aws:iam::$ACCOUNT:oidc-provider/token.actions.githubusercontent.com

echo "== 1/4 ECR repository $NAME (where the images go)"
if aws ecr describe-repositories --region $REGION --repository-names $NAME >/dev/null 2>&1; then
  echo "   exists, reused"
else
  aws ecr create-repository --region $REGION --repository-name $NAME --query repository.repositoryUri --output text
fi

# service_role NAME TRUSTED_SERVICE MANAGED_POLICY: a role that an AWS service can use
service_role() {
  if aws iam get-role --role-name "$1" >/dev/null 2>&1; then
    echo "   $1 exists, reused"
    aws iam list-attached-role-policies --role-name "$1" --query "AttachedPolicies[].PolicyArn" --output text |
      grep -q "policy/$3" || echo "   WARNING: $1 does not have $3 attached"
    return
  fi
  aws iam create-role --role-name "$1" --query Role.Arn --output text --assume-role-policy-document "$(printf \
    '{"Version": "2012-10-17", "Statement": [{"Effect": "Allow", "Principal": {"Service": "%s"}, "Action": "sts:AssumeRole"}]}' "$2")"
  aws iam attach-role-policy --role-name "$1" --policy-arn "arn:aws:iam::aws:policy/$3"
}

echo "== 2/4 Roles for ECS"
# Used by ECS to pull the image and write the logs
service_role ecsTaskExecutionRole ecs-tasks.amazonaws.com service-role/AmazonECSTaskExecutionRolePolicy
# Used by Express Mode to create the load balancer, security groups, certificate and scaling
service_role ecsInfrastructureRoleForExpressServices ecs.amazonaws.com \
  service-role/AmazonECSInfrastructureRoleforExpressGatewayServices

echo "== 3/4 GitHub OIDC provider (lets AWS trust GitHub's tokens, so no AWS keys are stored in GitHub)"
if aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$OIDC" >/dev/null 2>&1; then
  echo "   exists, reused"
else
  aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com \
    --client-id-list sts.amazonaws.com --query OpenIDConnectProviderArn --output text
fi

echo "== 4/4 Deploy role $NAME-deploy (used by GitHub Actions)"
# Repos created after 15 July 2026 use numeric IDs in the token's "sub": ask GitHub for the real prefix.
PREFIX=$(gh api "repos/$REPO/actions/oidc/customization/sub" --jq '.sub_claim_prefix // "repo:'"$REPO"'"')
SUB="$PREFIX:ref:refs/heads/main"
echo "   trusts only: $SUB"
TRUST=$(cat <<EOF
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {"Federated": "$OIDC"},
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {"StringEquals": {
      "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
      "token.actions.githubusercontent.com:sub": "$SUB"
    }}
  }]
}
EOF
)
if aws iam get-role --role-name $NAME-deploy >/dev/null 2>&1; then
  aws iam update-assume-role-policy --role-name $NAME-deploy --policy-document "$TRUST"
else
  aws iam create-role --role-name $NAME-deploy --assume-role-policy-document "$TRUST" >/dev/null
fi
# Least privilege: push to this one repository, update this one service, pass only the two ECS roles.
POLICY=$(cat <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {"Sid": "LogInToEcr", "Effect": "Allow", "Action": "ecr:GetAuthorizationToken", "Resource": "*"},
    {"Sid": "PushToThisRepository", "Effect": "Allow",
     "Action": ["ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
                "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage"],
     "Resource": "arn:aws:ecr:$REGION:$ACCOUNT:repository/$NAME"},
    {"Sid": "UpdateThisService", "Effect": "Allow",
     "Action": ["ecs:UpdateExpressGatewayService", "ecs:DescribeExpressGatewayService"],
     "Resource": "arn:aws:ecs:$REGION:$ACCOUNT:service/default/$NAME"},
    {"Sid": "UpdateRegistersATaskDefinition", "Effect": "Allow", "Action": "ecs:RegisterTaskDefinition", "Resource": "*"},
    {"Sid": "PassOnlyTheTwoEcsRoles", "Effect": "Allow", "Action": "iam:PassRole",
     "Resource": ["arn:aws:iam::$ACCOUNT:role/ecsTaskExecutionRole",
                  "arn:aws:iam::$ACCOUNT:role/ecsInfrastructureRoleForExpressServices"],
     "Condition": {"StringEquals": {"iam:PassedToService": ["ecs-tasks.amazonaws.com", "ecs.amazonaws.com"]}}}
  ]
}
EOF
)
aws iam put-role-policy --role-name $NAME-deploy --policy-name deploy --policy-document "$POLICY"

echo
echo "Done. Next, store the deploy role in GitHub (it is a secret, so it never shows in the logs):"
echo "  gh secret set AWS_DEPLOY_ROLE_ARN --repo $REPO --body \"\$(aws iam get-role --role-name $NAME-deploy --query Role.Arn --output text)\""
echo "New roles can take about a minute to work."
