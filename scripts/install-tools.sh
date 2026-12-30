#!/usr/bin/env bash
# Installs terraform, helm and kubectl into ~/.local/bin if they are missing.
# Made for AWS CloudShell (Amazon Linux, x86_64), works on most Linux machines.
# Every download is checked against the checksum the project publishes.
set -euo pipefail

TERRAFORM_VERSION="${TERRAFORM_VERSION:-1.17.3}"
HELM_VERSION="${HELM_VERSION:-v3.19.0}"
KUBECTL_VERSION="${KUBECTL_VERSION:-v1.34.0}"

BIN="${HOME}/.local/bin"
mkdir -p "$BIN"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

case "$(uname -m)" in
  x86_64) ARCH=amd64 ;;
  aarch64 | arm64) ARCH=arm64 ;;
  *) echo "Unsupported CPU: $(uname -m)" >&2; exit 1 ;;
esac

if ! command -v terraform >/dev/null 2>&1; then
  echo "Installing terraform ${TERRAFORM_VERSION}"
  base="https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}"
  zip="terraform_${TERRAFORM_VERSION}_linux_${ARCH}.zip"
  curl -fsSL -o "${WORK}/${zip}" "${base}/${zip}"
  curl -fsSL -o "${WORK}/SHA256SUMS" "${base}/terraform_${TERRAFORM_VERSION}_SHA256SUMS"
  (cd "$WORK" && grep " ${zip}\$" SHA256SUMS | sha256sum -c -)
  unzip -o -q "${WORK}/${zip}" terraform -d "$BIN"
fi

if ! command -v helm >/dev/null 2>&1; then
  echo "Installing helm ${HELM_VERSION}"
  tgz="helm-${HELM_VERSION}-linux-${ARCH}.tar.gz"
  curl -fsSL -o "${WORK}/${tgz}" "https://get.helm.sh/${tgz}"
  curl -fsSL -o "${WORK}/${tgz}.sha256sum" "https://get.helm.sh/${tgz}.sha256sum"
  (cd "$WORK" && sha256sum -c "${tgz}.sha256sum")
  tar -xzf "${WORK}/${tgz}" -C "$WORK"
  install -m 0755 "${WORK}/linux-${ARCH}/helm" "${BIN}/helm"
fi

if ! command -v kubectl >/dev/null 2>&1; then
  echo "Installing kubectl ${KUBECTL_VERSION}"
  base="https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${ARCH}"
  curl -fsSL -o "${WORK}/kubectl" "${base}/kubectl"
  echo "$(curl -fsSL "${base}/kubectl.sha256")  ${WORK}/kubectl" | sha256sum -c -
  install -m 0755 "${WORK}/kubectl" "${BIN}/kubectl"
fi

case ":${PATH}:" in
  *":${BIN}:"*) ;;
  *) echo "Add ${BIN} to your PATH:  export PATH=\"${BIN}:\$PATH\"" ;;
esac

echo
for tool in terraform helm kubectl; do
  printf '%-10s %s\n' "$tool" "$(PATH="${BIN}:${PATH}" command -v "$tool")"
done
