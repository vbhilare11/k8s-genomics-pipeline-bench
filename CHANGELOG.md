# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project adheres to
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- Security policy, changelog, code owners, editor config, and pull request template.
- Multi-node campaign on Vultr Kubernetes Engine: Terraform (`infra/vke`), data-baked
  worker image on GHCR, `cluster/bootstrap-vke.sh`, node/pod timing in `run.sh`.
- `tools/audit-concurrency.py`: flags runs in which more jobs ran concurrently than the
  replica cap allows (a worker that outlived its deletion). All single-node E1 runs pass.

### Fixed

- Platform notes corrected to Ubuntu 26.04 LTS.
- Worker (image 0.2.3 / data image 0.3.1): signal handlers are installed before the slow
  imports. As PID 1 the worker silently dropped a SIGTERM that arrived during start-up and
  then ran jobs for the whole 600-s grace period while no longer counted as a replica
  (VKE pilot, 28 Dec 2026). `run.sh` now also waits until no worker pod exists before a
  run starts, and `terminationGracePeriodSeconds` is 180 s.

## [0.1.0] - 2026-11-03

### Added

- Idempotent single-node k3s bootstrap with kube-prometheus-stack and KEDA.
- Generated Grafana credentials stored only in-cluster; `grafana-password.sh` helper.
- `versions.lock` capturing installed component versions for reproducibility.
- Teardown script, CI linting (ShellCheck, yamllint, markdownlint), contribution guide.

[Unreleased]: https://github.com/vbhilare11/k8s-genomics-pipeline-bench/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/vbhilare11/k8s-genomics-pipeline-bench/releases/tag/v0.1.0
