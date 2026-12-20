#!/usr/bin/env bash
# First deployment, by hand: create the ECS Express Mode service from an image already in ECR,
# then print its public URL. Safe to run twice: an existing service is left as it is.
#
#   deploy/create.sh IMAGE_TAG [SERVICE_NAME]
set -euo pipefail

REGION=eu-west-3
TAG=${1:?usage: deploy/create.sh IMAGE_TAG [SERVICE_NAME]}
SERVICE=${2:-guess-my-drawing}
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
IMAGE=$ACCOUNT.dkr.ecr.$REGION.amazonaws.com/guess-my-drawing:$TAG
ARN=arn:aws:ecs:$REGION:$ACCOUNT:service/default/$SERVICE

status() {
  aws ecs describe-express-gateway-service --region $REGION --service-arn "$ARN" \
    --query service.status.statusCode --output text 2>/dev/null || echo MISSING
}

if [[ $(status) =~ ^(MISSING|INACTIVE)$ ]]; then
  echo "Creating $SERVICE from $TAG. The first time takes a few minutes (load balancer, certificate...)"
  aws ecs create-express-gateway-service --region $REGION \
    --service-name "$SERVICE" \
    --execution-role-arn "arn:aws:iam::$ACCOUNT:role/ecsTaskExecutionRole" \
    --infrastructure-role-arn "arn:aws:iam::$ACCOUNT:role/ecsInfrastructureRoleForExpressServices" \
    --primary-container "image=$IMAGE,containerPort=8000" \
    --health-check-path /health \
    --cpu 1024 --memory 2048 \
    --scaling-target "minTaskCount=1,maxTaskCount=1" \
    --query service.status.statusCode --output text
else
  echo "$SERVICE already exists ($(status)), not changed"
fi

URL=$(aws ecs describe-express-gateway-service --region $REGION --service-arn "$ARN" \
  --query 'service.activeConfigurations[0].ingressPaths[0].endpoint' --output text)
echo "Waiting for $URL/health to answer..."
# shortcut: no --monitor-resources, it keeps watching after the deployment is done and never exits
until curl -fs --max-time 5 "$URL/health"; do echo "$(date +%T)  not answering yet"; sleep 10; done
echo
echo "Live: $URL     (QR code and votes: $URL/live)"
