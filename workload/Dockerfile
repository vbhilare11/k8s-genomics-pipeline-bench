# NGS pipeline worker: fastp -> bwa mem -> samtools, driven by a Redis job queue.
#
# Build args:
#   DATA_DIR  default data mount (default /data). Building with a non-existent
#             path (e.g. --build-arg DATA_DIR=/nonexistent) yields an image whose
#             jobs all fail; used by the progressive-delivery experiment (E2).
FROM debian:bookworm-slim
LABEL org.opencontainers.image.source=https://github.com/vbhilare11/k8s-genomics-pipeline-bench

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      fastp bwa samtools curl ca-certificates gzip \
      python3 python3-redis python3-prometheus-client \
 && rm -rf /var/lib/apt/lists/*

COPY worker.py prepare-data.sh /app/
RUN chmod +x /app/prepare-data.sh && mkdir -p /tmp/work && chown 65532:65532 /tmp/work

ARG DATA_DIR=/data
ARG FAIL_RATE=0
ENV DATA_DIR=${DATA_DIR} FAIL_RATE=${FAIL_RATE}
USER 65532:65532
ENV PYTHONUNBUFFERED=1
ENTRYPOINT ["python3", "/app/worker.py"]
