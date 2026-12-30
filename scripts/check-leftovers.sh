#!/usr/bin/env bash
# Read-only. Lists anything from this project that is still in the account and
# could cost money. Exit code 0 means nothing was found.
#
# Usage: scripts/check-leftovers.sh [cluster-name] [region]
set -uo pipefail

CLUSTER="${1:-eks-demo}"
REGION="${2:-${AWS_REGION:-eu-west-1}}"
found=0

check() {
  local label="$1" out="$2"
  if [ -n "$out" ] && [ "$out" != "None" ]; then
    printf 'LEFT: %-28s %s\n' "$label" "$out"
    found=1
  else
    printf 'ok:   %s\n' "$label"
  fi
}

echo "Checking ${REGION} for resources from ${CLUSTER}"

check "EKS cluster" "$(aws eks list-clusters --region "$REGION" --query "clusters[?@=='${CLUSTER}']" --output text)"

check "EC2 instances (nodes)" "$(aws ec2 describe-instances --region "$REGION" \
  --filters "Name=tag:eks:cluster-name,Values=${CLUSTER}" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text)"

check "Load balancers" "$(aws resourcegroupstaggingapi get-resources --region "$REGION" \
  --resource-type-filters elasticloadbalancing:loadbalancer \
  --tag-filters "Key=elbv2.k8s.aws/cluster,Values=${CLUSTER}" \
  --query 'ResourceTagMappingList[].ResourceARN' --output text)"

check "NAT gateways" "$(aws ec2 describe-nat-gateways --region "$REGION" \
  --filter "Name=tag:Project,Values=${CLUSTER}" "Name=state,Values=pending,available,deleting" \
  --query 'NatGateways[].NatGatewayId' --output text)"

check "Elastic IPs" "$(aws ec2 describe-addresses --region "$REGION" \
  --filters "Name=tag:Project,Values=${CLUSTER}" \
  --query 'Addresses[].PublicIp' --output text)"

check "EBS volumes" "$(aws ec2 describe-volumes --region "$REGION" \
  --filters "Name=tag:Name,Values=${CLUSTER}-node" \
  --query 'Volumes[].VolumeId' --output text)"

check "VPC" "$(aws ec2 describe-vpcs --region "$REGION" \
  --filters "Name=tag:Project,Values=${CLUSTER}" \
  --query 'Vpcs[].VpcId' --output text)"

check "Load balancer security groups" "$(aws ec2 describe-security-groups --region "$REGION" \
  --filters "Name=tag:elbv2.k8s.aws/cluster,Values=${CLUSTER}" \
  --query 'SecurityGroups[].GroupId' --output text)"

check "CloudWatch log groups" "$(aws logs describe-log-groups --region "$REGION" \
  --log-group-name-prefix "/aws/eks/${CLUSTER}/" \
  --query 'logGroups[].logGroupName' --output text)"

check "ECR repositories" "$(aws ecr describe-repositories --region "$REGION" \
  --query "repositories[?starts_with(repositoryName, '${CLUSTER}/')].repositoryName" --output text 2>/dev/null)"

check "IAM roles" "$(aws iam list-roles \
  --query "Roles[?starts_with(RoleName, '${CLUSTER}-')].RoleName" --output text)"

echo
if [ "$found" -eq 0 ]; then
  echo "Nothing left. The project is fully removed."
else
  echo "Some resources are still there. Delete them in the console, or run scripts/destroy.sh again."
  echo "A NAT gateway in the 'deleting' state goes away by itself within a few minutes."
fi
exit "$found"
