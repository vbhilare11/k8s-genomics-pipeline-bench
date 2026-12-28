#!/usr/bin/env bash
# Build the code images (if missing) and the data-baked images, and push the
# data-baked images to GHCR. Usage: ./build-push.sh [code_version=0.2.2] [data_version=0.3.0]
# Requires: docker, and `docker login ghcr.io` done beforehand (token with write:packages).
set -euo pipefail
CODE_VER="${1:-0.2.2}"
DATA_VER="${2:-0.3.0}"
REG="${REG:-ghcr.io/vbhilare11/ngs-worker}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

build_code() {  # build_code <tag> [docker build args...]
  local tag="$1"; shift
  if docker image inspect "ngs-worker:${tag}" >/dev/null 2>&1; then
    echo "==> code image ngs-worker:${tag} present"
  else
    echo "==> building code image ngs-worker:${tag}"
    docker build -t "ngs-worker:${tag}" "$@" "${HERE}"
  fi
}

build_data() {  # build_data <code_tag> <data_tag>
  echo "==> building data image ${REG}:$2 from ngs-worker:$1"
  docker build -f "${HERE}/Dockerfile.data" --build-arg "BASE=ngs-worker:$1" -t "${REG}:$2" "${HERE}"
  docker push "${REG}:$2"
  docker image inspect "${REG}:$2" --format '{{.RepoDigests}} size={{.Size}}'
}

build_code "${CODE_VER}"
build_code "${CODE_VER}-broken"  --build-arg DATA_DIR=/nonexistent
build_code "${CODE_VER}-flaky30" --build-arg FAIL_RATE=0.3

build_data "${CODE_VER}"         "${DATA_VER}"
build_data "${CODE_VER}-broken"  "${DATA_VER}-broken"
build_data "${CODE_VER}-flaky30" "${DATA_VER}-flaky30"
echo "==> done. Make the package public once: GitHub -> Packages -> ngs-worker -> Package settings -> Change visibility."
