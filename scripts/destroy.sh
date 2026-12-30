#!/usr/bin/env bash
# Removes everything, in the right order:
#   1. uninstall the app, so the controller deletes the ALB and its security groups
#   2. wait until AWS shows them gone
#   3. uninstall the controller
#   4. terraform destroy
#   5. check for anything left that could still cost money
#
# Order matters. The ALB is created by the controller, not by Terraform. If the
# cluster went first, the ALB would be left running and its security group would
# stop Terraform from deleting the VPC.
#
# Usage: scripts/destroy.sh [--yes]   (--yes skips the terraform destroy prompt)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$(dirname "$0")/lib.sh"

AUTO_APPROVE=""
[ "${1:-}" = "--yes" ] && AUTO_APPROVE="-auto-approve"

for tool in aws terraform; do need "$tool"; done

tf_init
CLUSTER="$(tf_out cluster_name)"
REGION="$(tf_out region)"
CLUSTER="${CLUSTER:-${CLUSTER_NAME:-eks-demo}}"
REGION="${REGION:-${AWS_REGION:-eu-west-1}}"
echo "Cluster ${CLUSTER} in ${REGION}"

# Load balancers and security groups the controller made carry this tag.
lb_arns() {
  aws resourcegroupstaggingapi get-resources --region "$REGION" \
    --resource-type-filters elasticloadbalancing:loadbalancer \
    --tag-filters "Key=elbv2.k8s.aws/cluster,Values=${CLUSTER}" \
    --query 'ResourceTagMappingList[].ResourceARN' --output text
}
lb_security_groups() {
  aws ec2 describe-security-groups --region "$REGION" \
    --filters "Name=tag:elbv2.k8s.aws/cluster,Values=${CLUSTER}" \
    --query 'SecurityGroups[].GroupId' --output text
}

if aws eks describe-cluster --region "$REGION" --name "$CLUSTER" >/dev/null 2>&1 \
   && command -v kubectl >/dev/null 2>&1 && command -v helm >/dev/null 2>&1; then
  aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER" >/dev/null

  log "Uninstalling the app (this deletes its Ingress, so the controller deletes the ALB)"
  helm uninstall "$APP_RELEASE" -n "$APP_NAMESPACE" --wait --timeout 5m 2>/dev/null || echo "  not installed"

  log "Waiting for the ALB and its security groups to be deleted"
  for _ in $(seq 1 36); do
    if [ -z "$(lb_arns)" ] && [ -z "$(lb_security_groups)" ]; then
      echo "  gone"
      break
    fi
    sleep 5
  done
  if [ -n "$(lb_arns)$(lb_security_groups)" ]; then
    warn "Load balancer resources are still there after 3 minutes:"
    lb_arns
    lb_security_groups
    die "Fix this before terraform destroy, or the VPC can't be deleted. Check: kubectl -n kube-system logs deploy/aws-load-balancer-controller"
  fi

  kubectl delete namespace "$APP_NAMESPACE" --ignore-not-found --wait=true

  log "Uninstalling the AWS Load Balancer Controller"
  helm uninstall aws-load-balancer-controller -n kube-system --wait 2>/dev/null || echo "  not installed"
else
  log "No reachable cluster named ${CLUSTER}. Skipping the in-cluster steps."
  if [ -n "$(lb_arns)$(lb_security_groups)" ]; then
    warn "Found load balancer resources tagged for ${CLUSTER} but no cluster to remove them:"
    lb_arns
    lb_security_groups
    echo "Delete them in the EC2 console (Load balancers, then Security groups), then run this script again."
    exit 1
  fi
fi

log "terraform destroy"
# shellcheck disable=SC2086
terraform -chdir="$TF_DIR" destroy -input=false $AUTO_APPROVE

log "Checking for leftovers"
"$(dirname "$0")/check-leftovers.sh" "$CLUSTER" "$REGION"
