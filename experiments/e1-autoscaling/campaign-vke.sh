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
# Start:  nohup setsid ./campaign-vke.sh > /dev/null 2>&1 &
# Watch:  tail -f results/E3-vke-campaign.log
# Stop after the current run:  touch results/E3-vke-STOP
# Env: REPS="1 2 3"  IMAGE  (defaults below)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../.." && pwd)"
export KUBECONFIG="${KUBECONFIG:-${ROOT}/infra/vke/kubeconfig-mn-vke.yaml}"
IMAGE="${IMAGE:-ghcr.io/vbhilare11/ngs-worker:0.3.1}"
REPS="${REPS:-1 2 3}"
LOG="${ROOT}/results/E3-vke-campaign.log"
ORDER="${ROOT}/results/E3-vke-order.txt"
STOP="${ROOT}/results/E3-vke-STOP"
mkdir -p "${ROOT}/results"

log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${LOG}"; }

ctx=$(kubectl config current-context 2>/dev/null || true)
if [[ "${ctx}" != *vke* ]]; then log "refusing to run: context '${ctx}' is not the VKE cluster"; exit 1; fi
rm -f "${STOP}"
log "campaign start: reps=[${REPS}] image=${IMAGE} context=${ctx}"

cells() {  # one line per cell: mode gap jobs stab
  local gap jobs stab
  for gap in 240 900; do for jobs in 48 96; do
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
    exp="E3-vke-g${gap}-sd${stab}"
    out="${ROOT}/results/${exp}/${mode}-n${jobs}-b3-r${rep}"
    if [[ -f "${out}/meta.json" ]]; then log "skip (done): ${exp}/${mode}-n${jobs}-b3-r${rep}"; continue; fi
    if [[ -f "${STOP}" ]]; then log "STOP file present; exiting before ${exp}/${mode}-n${jobs}-b3-r${rep}"; exit 0; fi
    log "run: ${exp} ${mode} jobs=${jobs} gap=${gap} stab=${stab} rep=${rep}"
    mkdir -p "${ROOT}/results/${exp}"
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
