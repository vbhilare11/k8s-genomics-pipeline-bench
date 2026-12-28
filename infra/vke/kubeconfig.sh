#!/usr/bin/env bash
# Fetch the kubeconfig for the cluster in this Terraform state. Needs VULTR_API_KEY.
set -euo pipefail
cd "$(dirname "$0")"
id=$(terraform output -raw cluster_id)
label=$(terraform output -raw cluster_id >/dev/null && grep -E '^cluster_label' terraform.tfvars 2>/dev/null | cut -d'"' -f2 || true)
out="kubeconfig-${label:-mn-vke}.yaml"
umask 077
curl -sf -H "Authorization: Bearer ${VULTR_API_KEY}" "https://api.vultr.com/v2/kubernetes/clusters/${id}/config" | base64 -d > "$out"
echo "wrote $out"
