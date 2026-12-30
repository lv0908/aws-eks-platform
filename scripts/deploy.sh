#!/usr/bin/env bash
# Run after terraform apply. Installs what goes inside the cluster:
#   1. points kubectl at the cluster
#   2. installs the AWS Load Balancer Controller with Helm
#   3. builds the app image and pushes it to ECR
#   4. installs the app chart, which creates an Ingress, which creates an ALB
#   5. waits for the ALB and calls /health
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$(dirname "$0")/lib.sh"

for tool in aws terraform helm kubectl docker; do need "$tool"; done

log "Reading Terraform outputs"
tf_init
CLUSTER="$(tf_out cluster_name)"
REGION="$(tf_out region)"
VPC_ID="$(tf_out vpc_id)"
ECR_URL="$(tf_out ecr_repository_url)"
[ -n "$CLUSTER" ] || die "No Terraform outputs. Run terraform apply in terraform/ first."
echo "  cluster ${CLUSTER} in ${REGION}"

log "Pointing kubectl at the cluster"
aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER" >/dev/null
kubectl get nodes -o wide

log "Installing the AWS Load Balancer Controller ${LBC_CHART_VERSION}"
helm repo add eks https://aws.github.io/eks-charts --force-update >/dev/null
helm repo update eks >/dev/null
# region and vpcId are passed because the nodes block pods from the instance
# metadata service (hop limit 1), so the controller can't look them up itself.
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --version "$LBC_CHART_VERSION" \
  --set clusterName="$CLUSTER" \
  --set region="$REGION" \
  --set vpcId="$VPC_ID" \
  --set serviceAccount.create=true \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set defaultTags.Project="$CLUSTER" \
  --wait --timeout 5m
kubectl -n kube-system get deployment aws-load-balancer-controller

log "Building and pushing the app image"
if git -C "$REPO_ROOT" rev-parse --short HEAD >/dev/null 2>&1; then
  TAG="$(git -C "$REPO_ROOT" rev-parse --short HEAD)-$(date -u +%Y%m%d%H%M%S)"
else
  TAG="local-$(date -u +%Y%m%d%H%M%S)"
fi
TAG="${IMAGE_TAG:-$TAG}"
REGISTRY="${ECR_URL%%/*}"
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY" >/dev/null
docker build --build-arg APP_VERSION="$TAG" -t "${ECR_URL}:${TAG}" "${REPO_ROOT}/app"
docker push "${ECR_URL}:${TAG}"

log "Installing the app chart (tag ${TAG})"
helm upgrade --install "$APP_RELEASE" "${REPO_ROOT}/charts/web" \
  --namespace "$APP_NAMESPACE" --create-namespace \
  -f "${REPO_ROOT}/charts/values-eks.yaml" \
  --set image.repository="$ECR_URL" \
  --set image.tag="$TAG" \
  --wait --timeout 5m
kubectl -n "$APP_NAMESPACE" get deployment,pods,svc,ingress,hpa,pdb

log "Waiting for the ALB (usually 2 to 3 minutes)"
HOST=""
for _ in $(seq 1 60); do
  HOST="$(kubectl -n "$APP_NAMESPACE" get ingress "$APP_RELEASE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
  [ -n "$HOST" ] && break
  sleep 5
done
[ -n "$HOST" ] || die "The Ingress has no address after 5 minutes. Check: kubectl -n kube-system logs deploy/aws-load-balancer-controller"
echo "  ALB: ${HOST}"

log "Calling http://${HOST}/health (DNS and target registration can take a few minutes)"
for _ in $(seq 1 60); do
  if curl -fsS --max-time 5 "http://${HOST}/health" >/dev/null 2>&1; then
    echo "  ok"
    echo
    echo "App:     http://${HOST}/"
    echo "Version: $(curl -fsS --max-time 5 "http://${HOST}/version")"
    echo
    echo "When you are done, run scripts/destroy.sh. The stack costs about 0.25 USD an hour while it runs."
    exit 0
  fi
  sleep 10
done
die "The ALB did not answer after 10 minutes. Check the target group health in the EC2 console."
