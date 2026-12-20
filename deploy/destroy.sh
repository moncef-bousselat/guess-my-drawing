#!/usr/bin/env bash
# Delete what costs money or what only this project uses, then list anything left that costs money.
# Safe to run twice. Keeps the two ECS roles and the GitHub OIDC provider: they are free and may be
# shared with other projects.
#
#   deploy/destroy.sh
set -uo pipefail # no -e: keep going if one thing is already gone

REGION=eu-west-3
NAME=guess-my-drawing
ACCOUNT=$(aws sts get-caller-identity --query Account --output text) || exit 1

status() {
  aws ecs describe-express-gateway-service --region $REGION --service-arn "$1" \
    --query service.status.statusCode --output text 2>/dev/null || echo MISSING
}

for SERVICE in $NAME $NAME-backup; do
  ARN=arn:aws:ecs:$REGION:$ACCOUNT:service/default/$SERVICE
  if [[ ! $(status "$ARN") =~ ^(MISSING|INACTIVE)$ ]]; then
    echo "== Deleting service $SERVICE (the load balancer goes when no service uses it)"
    aws ecs delete-express-gateway-service --region $REGION --service-arn "$ARN" --query service.status.statusCode --output text
    until [[ $(status "$ARN") =~ ^(MISSING|INACTIVE)$ ]]; do echo "$(date +%T)  $(status "$ARN")"; sleep 10; done
  fi
done

echo "== Deleting ECR repository $NAME and its images"
aws ecr delete-repository --region $REGION --repository-name $NAME --force --query repository.repositoryName --output text

echo "== Deleting log groups (they survive the service)"
for GROUP in $(aws logs describe-log-groups --region $REGION \
                 --query "logGroups[?contains(logGroupName, '$NAME')].logGroupName" --output text); do
  echo "   $GROUP"
  aws logs delete-log-group --region $REGION --log-group-name "$GROUP"
done

echo "== Deleting the GitHub deploy role"
aws iam delete-role-policy --role-name $NAME-deploy --policy-name deploy
aws iam delete-role --role-name $NAME-deploy && echo "   $NAME-deploy deleted"

echo
echo "== Still there in $REGION (should be empty, or not from this project):"
echo "-- ECS services:";   aws ecs list-services --region $REGION --cluster default --output text 2>/dev/null
echo "-- Load balancers:"; aws elbv2 describe-load-balancers --region $REGION --query "LoadBalancers[].LoadBalancerName" --output text
echo "-- ECR repositories:"; aws ecr describe-repositories --region $REGION --query "repositories[].repositoryName" --output text
echo "-- Log groups:";     aws logs describe-log-groups --region $REGION --query "logGroups[?contains(logGroupName, '$NAME')].logGroupName" --output text
echo "-- Public IPv4 addresses:"; aws ec2 describe-addresses --region $REGION --query "Addresses[].PublicIp" --output text
echo "A load balancer can take a few minutes to go after the last service. If one is listed, run this again later."
