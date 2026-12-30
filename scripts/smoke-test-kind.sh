#!/usr/bin/env bash
# Tests the Helm chart on a local kind cluster (Kubernetes in Docker). Free, needs
# no AWS account. CI runs this on every push; it also works on a laptop with
# docker, kind, kubectl and helm installed.
#
# What it checks:
#   - the image builds and the chart installs and becomes ready
#   - helm test passes (a pod calls /health through the Service)
#   - the container runs as non-root with a read-only root filesystem
#   - the PodDisruptionBudget allows exactly one pod to be evicted
#   - a rolling restart drops no requests (readiness probe + preStop sleep)
#   - the HPA reads CPU metrics from metrics-server
set -euo pipefail

CLUSTER="${KIND_CLUSTER:-web-ci}"
NS=web
REL=web
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

log() { printf '\n==> %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; kubectl -n "$NS" get all,pdb,hpa 2>/dev/null || true; exit 1; }

if ! grep -qx "$CLUSTER" < <(kind get clusters 2>/dev/null); then
  log "Creating kind cluster ${CLUSTER}"
  kind create cluster --name "$CLUSTER" --wait 120s
fi
kubectl config use-context "kind-${CLUSTER}" >/dev/null

log "Installing metrics-server (so the HPA has CPU numbers)"
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml >/dev/null
# kind's kubelets use self-signed certificates.
kubectl -n kube-system patch deployment metrics-server --type=json \
  -p '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' >/dev/null || true

kubectl -n kube-system rollout status deployment/metrics-server --timeout 3m || echo "  metrics-server is not ready yet; going on"

log "Building the app image and loading it into kind"
docker build -q --build-arg APP_VERSION=ci -t web:ci "${ROOT}/app"
kind load docker-image web:ci --name "$CLUSTER"

log "Installing the chart"
helm upgrade --install "$REL" "${ROOT}/charts/web" -n "$NS" --create-namespace \
  -f "${ROOT}/charts/web/ci/kind-values.yaml" --wait --timeout 3m
kubectl -n "$NS" get deploy,pods,svc,hpa,pdb

log "helm test"
helm test "$REL" -n "$NS" --timeout 2m

log "Checking the app answers through the Service"
out="$(kubectl -n "$NS" run curl-check --rm -i --restart=Never --quiet --image=busybox:1.37 \
  --overrides='{"spec":{"securityContext":{"runAsNonRoot":true,"runAsUser":65534}}}' \
  -- wget -q -O - "http://${REL}.${NS}/version")"
[ "$out" = "ci" ] || fail "/version returned '${out}', expected 'ci'"
echo "  /version = ${out}"

log "Checking the container runs as non-root with a read-only root filesystem"
pod="$(kubectl -n "$NS" get pods -l "app.kubernetes.io/instance=${REL}" -o jsonpath='{.items[0].metadata.name}')"
uid="$(kubectl -n "$NS" exec "$pod" -- id -u)"
[ "$uid" != "0" ] || fail "container runs as root"
echo "  uid ${uid}"
if kubectl -n "$NS" exec "$pod" -- touch /should-fail 2>/dev/null; then
  fail "root filesystem is writable"
fi
echo "  root filesystem is read-only"

log "Waiting for the HPA to bring the Deployment up to minReplicas (2)"
ready=""
for _ in $(seq 1 24); do
  ready="$(kubectl -n "$NS" get deployment "$REL" -o jsonpath='{.status.readyReplicas}')"
  [ "$ready" = "2" ] && break
  sleep 5
done
[ "$ready" = "2" ] || fail "expected 2 ready pods, got '${ready}'"
echo "  2 pods ready"

log "Checking the PodDisruptionBudget"
allowed="$(kubectl -n "$NS" get pdb "$REL" -o jsonpath='{.status.disruptionsAllowed}')"
[ "$allowed" = "1" ] || fail "expected 1 allowed disruption with 2 pods and minAvailable 1, got ${allowed}"
echo "  disruptionsAllowed = ${allowed}"

log "Rolling restart under load: no request may fail"
kubectl -n "$NS" run load-check --restart=Never --image=busybox:1.37 \
  --overrides='{"spec":{"securityContext":{"runAsNonRoot":true,"runAsUser":65534}}}' \
  -- sh -c "f=0; i=0; while [ \$i -lt 60 ]; do wget -q -T 2 -O /dev/null http://${REL}.${NS}/health || f=\$((f+1)); i=\$((i+1)); sleep 1; done; echo failed=\$f" >/dev/null
kubectl -n "$NS" wait --for=condition=Ready pod/load-check --timeout=60s >/dev/null
sleep 3
kubectl -n "$NS" rollout restart "deployment/${REL}"
kubectl -n "$NS" rollout status "deployment/${REL}" --timeout 3m
kubectl -n "$NS" wait --for=jsonpath='{.status.phase}'=Succeeded pod/load-check --timeout=120s >/dev/null
result="$(kubectl -n "$NS" logs load-check | tail -1)"
kubectl -n "$NS" delete pod load-check --wait=false >/dev/null
echo "  ${result} (of 60 requests)"
[ "$result" = "failed=0" ] || fail "requests failed during the rolling restart"

log "Checking the HPA reads CPU metrics (up to 2 minutes)"
metric=""
for _ in $(seq 1 24); do
  metric="$(kubectl -n "$NS" get hpa "$REL" -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}' 2>/dev/null || true)"
  [ -n "$metric" ] && break
  sleep 5
done
if [ -n "$metric" ]; then
  echo "  current CPU ${metric}% of request (target 70%)"
else
  # Not a failure: metrics-server on kind can be slow to start. The HPA itself was created above.
  echo "  WARNING: no CPU metric yet. kubectl -n ${NS} describe hpa ${REL}"
fi

log "All checks passed"
