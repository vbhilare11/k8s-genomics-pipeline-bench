#!/usr/bin/env bash
# E3: multi-node (VKE) autoscaling campaign. Runs every cell of the design below, one
# replicate block at a time, in a randomised order (seed = replicate number, recorded in
# results/E3-vke-order.txt). Resumable: a cell whose meta.json exists is skipped, so the
# script can be stopped and restarted at any time.
#
#   mode            keda-inflight | keda | hpa | fixed      (fixed = FIXED_REPLICAS=MAX_REPLICAS)
#   SCALEDOWN_STAB  30 | 300 s   (keda-inflight only; others run at 30, the published setting)
#   gap             240 | 900 s between the 3 bursts
#   jobs            48 | 96 total  (= bursts of 16 | 32)
#   MAX_REPLICAS=4, one worker per node, VKE worker pool autoscaled 1-4.
#
# E4 (CAMPAIGN=E4): the 900-s-gap cells only, each started from a COLD worker pool: the
# driver scales the workers to 0, waits until the autoscaler has removed every node but
# one (up to 60 min), and only then starts the run; if the pool does not shrink, the cell is
# skipped, never run warm. E3 runs inherit whatever nodes the
# previous run left ("warm pool"); E4 measures the same cells from an idle cluster.
#
# Start:  nohup setsid ./campaign-vke.sh > /dev/null 2>&1 &        (E3)
#         CAMPAIGN=E4 REPS="1 2" nohup setsid ./campaign-vke.sh > /dev/null 2>&1 &
# Watch:  tail -f results/<CAMPAIGN>-vke-campaign.log
# Stop after the current run:  touch results/<CAMPAIGN>-vke-STOP
# Env: CAMPAIGN=E3|E4  REPS="1 2 3"  IMAGE  (defaults below)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../.." && pwd)"
export KUBECONFIG="${KUBECONFIG:-${ROOT}/infra/vke/kubeconfig-mn-vke.yaml}"
IMAGE="${IMAGE:-ghcr.io/vbhilare11/ngs-worker:0.3.1}"
REPS="${REPS:-1 2 3}"
CAMPAIGN="${CAMPAIGN:-E3}"
COLD_TIMEOUT="${COLD_TIMEOUT:-3600}"; COLD_POLL="${COLD_POLL:-30}"   # E4 cold-pool wait (s)
POOL_LABEL="vke.vultr.com/node-pool=workers"
LOG="${ROOT}/results/${CAMPAIGN}-vke-campaign.log"
ORDER="${ROOT}/results/${CAMPAIGN}-vke-order.txt"
STOP="${ROOT}/results/${CAMPAIGN}-vke-STOP"
mkdir -p "${ROOT}/results"

log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${LOG}"; }

ctx=$(kubectl config current-context 2>/dev/null || true)
if [[ "${ctx}" != *vke* ]]; then log "refusing to run: context '${ctx}' is not the VKE cluster"; exit 1; fi
rm -f "${STOP}"
log "campaign ${CAMPAIGN} start: reps=[${REPS}] image=${IMAGE} context=${ctx}"

# Prints the number of worker nodes, or "?" if the API call failed (a failed call must not look like an empty pool).
worker_nodes() { local o; if o=$(kubectl get nodes -l "${POOL_LABEL}" --no-headers 2>/dev/null); then grep -c . <<< "${o}"; else echo "?"; fi; }

cold_pool() {  # E4: scale workers to 0, wait until exactly one worker node is left (3 checks in a row); 1 = gave up
  kubectl -n ngs-bench delete scaledobject ngs-worker --ignore-not-found >/dev/null 2>&1
  kubectl -n ngs-bench delete hpa ngs-worker-cpu --ignore-not-found >/dev/null 2>&1
  kubectl -n ngs-bench scale deploy ngs-worker --replicas=0 >/dev/null 2>&1
  local t=0 n ok=0
  while :; do
    n=$(worker_nodes)
    if [[ "${n}" == "1" ]]; then ok=$((ok + 1)); else ok=0; fi
    if (( ok >= 3 )); then log "cold_pool: 1 worker node after ${t}s"; return 0; fi
    if (( t >= COLD_TIMEOUT )); then log "cold_pool: ${n} worker nodes after ${t}s; gave up"; return 1; fi
    sleep "${COLD_POLL}"; t=$((t + COLD_POLL))
  done
}

cells() {  # one line per cell: mode gap jobs stab
  local gap jobs stab gaps="240 900"
  [[ "${CAMPAIGN}" == "E4" ]] && gaps="900"
  for gap in ${gaps}; do for jobs in 48 96; do
    for stab in 30 300; do echo "keda-inflight ${gap} ${jobs} ${stab}"; done
    echo "keda ${gap} ${jobs} 30"
    echo "hpa ${gap} ${jobs} 30"
    echo "fixed ${gap} ${jobs} 30"
  done; done
}

for rep in ${REPS}; do
  # shuffle this replicate block with a fixed seed so the order is reproducible
  mapfile -t block < <(cells | python3 -c "import random,sys; l=sys.stdin.read().splitlines(); random.Random(${rep}).shuffle(l); print('\n'.join(l))")
  { echo "# replicate ${rep}, seed ${rep}, $(date -u +%FT%TZ)"; printf '%s\n' "${block[@]}"; } >> "${ORDER}"
  for cell in "${block[@]}"; do
    read -r mode gap jobs stab <<< "${cell}"
    exp="${CAMPAIGN}-vke-g${gap}-sd${stab}"
    [[ "${CAMPAIGN}" == "E4" ]] && exp="E4-vke-cold-g${gap}-sd${stab}"
    out="${ROOT}/results/${exp}/${mode}-n${jobs}-b3-r${rep}"
    if [[ -f "${out}/meta.json" ]]; then log "skip (done): ${exp}/${mode}-n${jobs}-b3-r${rep}"; continue; fi
    if [[ -f "${STOP}" ]]; then log "STOP file present; exiting before ${exp}/${mode}-n${jobs}-b3-r${rep}"; exit 0; fi
    log "run: ${exp} ${mode} jobs=${jobs} gap=${gap} stab=${stab} rep=${rep}"
    mkdir -p "${ROOT}/results/${exp}"
    if [[ "${CAMPAIGN}" == "E4" ]] && ! cold_pool; then
      log "SKIPPED (pool not cold): ${exp}/${mode}-n${jobs}-b3-r${rep}; restart the driver to retry"; continue
    fi
    ( cd "${HERE}" && EXP="${exp}" BURSTS=3 GAP="${gap}" MAX_REPLICAS=4 CLUSTER=vke TIMEOUT=7200 \
        WORKER_IMAGE="${IMAGE}" VERSIONS_LOCK="${ROOT}/cluster/versions-vke.lock" SCALEDOWN_STAB="${stab}" \
        ./run.sh "${mode}" "${jobs}" "${rep}" ) > "${ROOT}/results/${exp}/${mode}-n${jobs}-b3-r${rep}.log" 2>&1
    rc=$?
    log "done: ${exp}/${mode}-n${jobs}-b3-r${rep} rc=${rc} $(tail -1 "${ROOT}/results/${exp}/${mode}-n${jobs}-b3-r${rep}.log")"
    if [[ -f "${out}/CONTAMINATED" ]]; then log "CONTAMINATED run; stopping the campaign for inspection"; exit 1; fi
    sleep 30
  done
  log "replicate ${rep} complete"
done
log "campaign complete"
