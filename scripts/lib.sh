# Shared settings for the scripts. Sourced, not run.
# shellcheck shell=bash

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${REPO_ROOT}/terraform"

# Terraform's AWS provider is about 800 MB unpacked. CloudShell's home folder is
# 1 GB, so the provider goes in /tmp. The state file stays in terraform/ (in home),
# so it survives a CloudShell restart. If /tmp is cleared, the scripts run init again.
export TF_DATA_DIR="${TF_DATA_DIR:-/tmp/aws-eks-platform-terraform}"
export TF_IN_AUTOMATION=1
export CHECKPOINT_DISABLE=1

# AWS Load Balancer Controller Helm chart. Keep in step with
# terraform/modules/lb-controller-iam/iam-policy.json.
LBC_CHART_VERSION="${LBC_CHART_VERSION:-3.8.0}"

# Used by the scripts that source this file.
# shellcheck disable=SC2034
APP_NAMESPACE="web"
# shellcheck disable=SC2034
APP_RELEASE="web"

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

need() {
  command -v "$1" >/dev/null 2>&1 || die "$1 is not installed. Run scripts/install-tools.sh first."
}

tf_init() {
  terraform -chdir="$TF_DIR" init -input=false >/dev/null
}

# Reads one Terraform output. Prints nothing if there is no state yet.
tf_out() {
  terraform -chdir="$TF_DIR" output -raw "$1" 2>/dev/null || true
}
