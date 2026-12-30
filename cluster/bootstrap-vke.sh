#!/usr/bin/env bash
# Install the benchmark stack on a VKE cluster created by infra/vke (Terraform).
# Every infra component is pinned to the VKE node pool 'infra' and workers to the pool 'workers',
# using the label VKE sets on every node of a pool (vke.vultr.com/node-pool=<pool>), so autoscaled
# nodes are eligible without any manual labelling.
#
# Env overrides (defaults match cluster/versions.lock from the single-node campaign):
#   KPS_CHART_VERSION (92.17.1)  KEDA_CHART_VERSION (2.21.0)  FLAGGER_CHART_VERSION (latest)
#   PROM_RETENTION (30d)  PROM_SCRAPE_INTERVAL (15s)
# Requires: KUBECONFIG pointing at the VKE cluster, helm, kubectl. Idempotent.
# Usage: bootstrap-vke.sh [all|monitoring|metrics-server|keda|flagger|workload]  (default all)
#   METRICS_SERVER_INSECURE_TLS=true  if `kubectl top nodes` fails with a kubelet x509 error.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
KPS_CHART_VERSION="${KPS_CHART_VERSION:-92.17.1}"
KEDA_CHART_VERSION="${KEDA_CHART_VERSION:-2.21.0}"
FLAGGER_CHART_VERSION="${FLAGGER_CHART_VERSION:-}"
PROM_RETENTION="${PROM_RETENTION:-30d}"
PROM_SCRAPE_INTERVAL="${PROM_SCRAPE_INTERVAL:-15s}"
METRICS_SERVER_CHART_VERSION="${METRICS_SERVER_CHART_VERSION:-}"
METRICS_SERVER_INSECURE_TLS="${METRICS_SERVER_INSECURE_TLS:-false}"
STEP="${1:-all}"
POOL_LABEL="vke.vultr.com/node-pool"
POOL_LABEL_HELM='vke\.vultr\.com/node-pool'   # dots escaped for helm --set

log() { printf '\n==> %s\n' "$*"; }

guard() {
  local ctx; ctx=$(kubectl config current-context)
  if [[ "${ctx}" != *vke* ]]; then
    echo "current context is '${ctx}', not a VKE context. Set KUBECONFIG to infra/vke/kubeconfig-mn-vke.yaml" >&2
    exit 1
  fi
  if ! kubectl get nodes -l "${POOL_LABEL}=infra" --no-headers | grep -q Ready; then
    echo "no Ready node in the VKE pool 'infra' (label ${POOL_LABEL}=infra)" >&2
    exit 1
  fi
}

add_repos() {
  log "Adding Helm repositories"
  helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null
  helm repo add kedacore https://kedacore.github.io/charts >/dev/null
  helm repo add flagger https://flagger.app >/dev/null
  helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ >/dev/null
  helm repo update >/dev/null
}

install_monitoring() {
  log "Installing kube-prometheus-stack ${KPS_CHART_VERSION} (infra pool)"
  local grafana_password
  if kubectl -n monitoring get secret monitoring-grafana >/dev/null 2>&1; then
    grafana_password="$(kubectl -n monitoring get secret monitoring-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
  else
    grafana_password="$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-24)"
  fi
  helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
    --namespace monitoring --create-namespace --version "${KPS_CHART_VERSION}" \
    --set grafana.adminPassword="${grafana_password}" \
    --set "grafana.nodeSelector.${POOL_LABEL_HELM}=infra" \
    --set "prometheusOperator.nodeSelector.${POOL_LABEL_HELM}=infra" \
    --set "kube-state-metrics.nodeSelector.${POOL_LABEL_HELM}=infra" \
    --set "prometheus.prometheusSpec.nodeSelector.${POOL_LABEL_HELM}=infra" \
    --set prometheus.prometheusSpec.retention="${PROM_RETENTION}" \
    --set prometheus.prometheusSpec.scrapeInterval="${PROM_SCRAPE_INTERVAL}" \
    --set alertmanager.enabled=false \
    --wait --timeout 10m
}

install_metrics_server() {
  # VKE ships no metrics-server (k3s does), so a CPU HPA has no metric and never scales.
  log "Installing metrics-server ${METRICS_SERVER_CHART_VERSION:-latest} (infra pool)"
  local version_flag=() tls_flag=()
  [[ -n "${METRICS_SERVER_CHART_VERSION}" ]] && version_flag=(--version "${METRICS_SERVER_CHART_VERSION}")
  [[ "${METRICS_SERVER_INSECURE_TLS}" == "true" ]] && tls_flag=(--set 'args={--kubelet-insecure-tls}')
  helm upgrade --install metrics-server metrics-server/metrics-server \
    --namespace kube-system "${version_flag[@]}" "${tls_flag[@]}" \
    --set "nodeSelector.${POOL_LABEL_HELM}=infra" \
    --wait --timeout 5m
  local t=0
  until kubectl top nodes >/dev/null 2>&1; do
    if (( t >= 180 )); then echo "metrics-server installed but 'kubectl top nodes' still fails; retry with METRICS_SERVER_INSECURE_TLS=true" >&2; exit 1; fi
    sleep 10; t=$((t + 10))
  done
  kubectl top nodes
}

install_keda() {
  log "Installing KEDA ${KEDA_CHART_VERSION} (infra pool)"
  helm upgrade --install keda kedacore/keda \
    --namespace keda --create-namespace --version "${KEDA_CHART_VERSION}" \
    --set "nodeSelector.${POOL_LABEL_HELM}=infra" \
    --wait --timeout 5m
}

install_flagger() {
  log "Installing Flagger ${FLAGGER_CHART_VERSION:-latest} (kubernetes provider, infra pool)"
  local version_flag=()
  [[ -n "${FLAGGER_CHART_VERSION}" ]] && version_flag=(--version "${FLAGGER_CHART_VERSION}")
  helm upgrade --install flagger flagger/flagger \
    --namespace flagger-system --create-namespace "${version_flag[@]}" \
    --set meshProvider=kubernetes \
    --set metricsServer=http://monitoring-kube-prometheus-prometheus.monitoring:9090 \
    --set prometheus.install=false \
    --set "nodeSelector.${POOL_LABEL_HELM}=infra" \
    --wait --timeout 5m
}

deploy_workload() {
  log "Deploying Redis and the worker (VKE manifests)"
  kubectl apply -f "${ROOT}/workload/k8s/namespace.yaml"
  kubectl apply -f "${ROOT}/workload/k8s/vke/redis.yaml"
  kubectl apply -f "${ROOT}/workload/k8s/vke/worker.yaml"
  kubectl -n ngs-bench rollout status deploy/redis --timeout=120s
  kubectl -n ngs-bench rollout status deploy/ngs-worker --timeout=600s
}

write_lockfile() {
  log "Recording installed versions to versions-vke.lock"
  {
    echo "# Generated by bootstrap-vke.sh on $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "platform=Vultr Kubernetes Engine"
    echo "kubernetes=$(kubectl version -o json | python3 -c 'import json,sys;print(json.load(sys.stdin)["serverVersion"]["gitVersion"])')"
    echo "node_os=$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.osImage}')"
    echo "container_runtime=$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.containerRuntimeVersion}')"
    echo "cni=calico $(kubectl -n kube-system get ds calico-node -o jsonpath='{.spec.template.spec.containers[0].image}')"
    echo "cluster_autoscaler=$(kubectl -n kube-system get deploy cluster-autoscaler -o jsonpath='{.spec.template.spec.containers[0].image}') $(kubectl -n kube-system get pod -l app=cluster-autoscaler -o jsonpath='{.items[0].status.containerStatuses[0].imageID}' 2>/dev/null)"
    echo "node_plan_workers=$(kubectl get nodes -l "${POOL_LABEL}=workers" -o jsonpath='{.items[0].status.capacity.cpu}cpu/{.items[0].status.capacity.memory}')"
    echo "helm=$(helm version --template '{{.Version}}')"
    echo "kube-prometheus-stack=$(helm -n monitoring list -o json | python3 -c 'import json,sys;print([r for r in json.load(sys.stdin) if r["name"]=="monitoring"][0]["chart"])')"
    echo "metrics-server=$(helm -n kube-system list -o json | python3 -c 'import json,sys;print([r for r in json.load(sys.stdin) if r["name"]=="metrics-server"][0]["chart"])') insecure_tls=${METRICS_SERVER_INSECURE_TLS}"
    echo "keda=$(helm -n keda list -o json | python3 -c 'import json,sys;print([r for r in json.load(sys.stdin) if r["name"]=="keda"][0]["chart"])')"
    echo "flagger=$(helm -n flagger-system list -o json | python3 -c 'import json,sys;print([r for r in json.load(sys.stdin) if r["name"]=="flagger"][0]["chart"])')"
    echo "worker_image=$(kubectl -n ngs-bench get deploy ngs-worker -o jsonpath='{.spec.template.spec.containers[0].image}')"
  } > "${SCRIPT_DIR}/versions-vke.lock"
  cat "${SCRIPT_DIR}/versions-vke.lock"
}

verify() {
  log "Verifying"
  kubectl get pods -A -o wide | grep -Ev 'Running|Completed' || true
  kubectl get pods -A -o custom-columns='NS:.metadata.namespace,POD:.metadata.name,NODE:.spec.nodeName' | grep -E 'monitoring|keda|flagger|ngs-bench'
}

guard; add_repos
case "${STEP}" in
  all)            install_monitoring; install_metrics_server; install_keda; install_flagger; deploy_workload ;;
  monitoring)     install_monitoring ;;
  metrics-server) install_metrics_server ;;
  keda)           install_keda ;;
  flagger)        install_flagger ;;
  workload)       deploy_workload ;;
  *) echo "unknown step ${STEP}" >&2; exit 2 ;;
esac
write_lockfile; verify
log "Done."
