#!/usr/bin/env bash
# Label nodes by pool (node names are prefixed with the pool label). Re-run after the autoscaler adds nodes.
set -euo pipefail
for n in $(kubectl get nodes -o name); do
  case "${n#node/}" in
    infra-*)   kubectl label --overwrite "$n" role=infra   >/dev/null ;;
    workers-*) kubectl label --overwrite "$n" role=workers >/dev/null ;;
  esac
done
kubectl get nodes -L role
