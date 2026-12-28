#!/usr/bin/env bash
# Fetch the kubeconfig for the cluster in this Terraform state. Needs VULTR_API_KEY.
set -euo pipefail
cd "$(dirname "$0")"
id=$(terraform output -raw cluster_id)
out="kubeconfig-mn-vke.yaml"
umask 077
curl -sf -H "Authorization: Bearer ${VULTR_API_KEY}" "https://api.vultr.com/v2/kubernetes/clusters/${id}/config" \
  | jq -r '.kube_config' | base64 -d > "$out"
grep -q 'apiVersion' "$out" && echo "wrote $out"
