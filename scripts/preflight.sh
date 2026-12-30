#!/usr/bin/env bash
# Checks before the first terraform apply. Makes no changes and creates nothing.
#   - the tools are installed
#   - which AWS account and identity you are using
#   - whether the account is on the AWS Free plan
#   - whether the account may start the node instance type (EC2 dry run)
#   - which Kubernetes versions EKS offers in standard support
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$(dirname "$0")/lib.sh"

REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-eu-west-1}}"
INSTANCE_TYPE="${INSTANCE_TYPE:-t3.small}"
problems=0

log "Tools"
for tool in aws terraform helm kubectl docker; do
  if command -v "$tool" >/dev/null 2>&1; then
    printf '  %-10s ok\n' "$tool"
  else
    printf '  %-10s MISSING\n' "$tool"
    problems=$((problems + 1))
  fi
done

log "AWS identity (region ${REGION})"
if ! identity="$(aws sts get-caller-identity --output json 2>&1)"; then
  die "Can't call AWS: ${identity}"
fi
account="$(echo "$identity" | sed -n 's/.*"Account": "\([0-9]*\)".*/\1/p')"
arn="$(echo "$identity" | sed -n 's/.*"Arn": "\([^"]*\)".*/\1/p')"
echo "  Account: ${account}"
echo "  Identity: ${arn}"
case "$arn" in
  *":root") warn "You are signed in as the root user. It works, but an IAM Identity Center or IAM user with admin rights is safer." ;;
esac
echo "  This identity becomes the cluster admin through an EKS access entry."

log "Account plan"
if plan="$(aws freetier get-account-plan-state --region us-east-1 --query accountPlanType --output text 2>/dev/null)"; then
  echo "  Plan: ${plan}"
  if [ "$plan" = "FREE" ]; then
    warn "This account is on the AWS Free plan. Free plan accounts can't use every service or instance type."
    echo "  If terraform apply fails on the EKS cluster or node group with a message about"
    echo "  your account plan, run scripts/destroy.sh to remove what was created, then"
    echo "  either upgrade the plan in the Billing console or stop there."
  fi
else
  echo "  Could not read the plan (older AWS CLI or no permission). Skipping."
fi

log "EC2 dry run: can this account start ${INSTANCE_TYPE}?"
dry="$(aws ec2 run-instances --dry-run --region "$REGION" \
  --instance-type "$INSTANCE_TYPE" \
  --image-id "resolve:ssm:/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64" \
  --count 1 2>&1 || true)"
case "$dry" in
  *DryRunOperation*) echo "  ok: the request would have succeeded" ;;
  *VPCIdNotSpecified* | *MissingInput*)
    echo "  inconclusive: the account has no default VPC for the dry run to use."
    echo "  That is fine, Terraform creates its own VPC." ;;
  *) echo "  not ok:"; printf '    %s\n' "$dry"; problems=$((problems + 1)) ;;
esac

log "Kubernetes versions in EKS standard support"
aws eks describe-cluster-versions --region "$REGION" \
  --query "clusterVersions[?versionStatus=='STANDARD_SUPPORT'].[clusterVersion, defaultVersion, endOfStandardSupportDate]" \
  --output table 2>/dev/null || echo "  Could not list versions (older AWS CLI). The cluster uses the EKS default."
echo "  The cluster uses the row marked True unless you set kubernetes_version."

log "Existing clusters in ${REGION}"
aws eks list-clusters --region "$REGION" --query clusters --output text || true

echo
if [ "$problems" -gt 0 ]; then
  echo "Preflight found ${problems} problem(s). Fix them before terraform apply."
  exit 1
fi
echo "Preflight passed. Next: cd terraform && terraform init && terraform apply"
