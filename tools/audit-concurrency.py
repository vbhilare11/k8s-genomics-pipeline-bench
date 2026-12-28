#!/usr/bin/env python3
"""Audit every result folder for workers that outlived their deletion.

A worker pod that ignores SIGTERM keeps taking jobs for the whole
terminationGracePeriodSeconds while Kubernetes no longer counts it as a
replica (seen on the VKE pilot, 28 Dec 2026).  Such a "zombie" is visible in
results.jsonl alone: more jobs run concurrently than the replica cap allows,
or the first job of a burst starts with ~0 s wait although the pool was at
zero.  This script reports, per run: the replica cap, the peak number of
concurrently running jobs, the number of distinct worker pod names, and the
smallest first-job wait of any burst.  Runs whose peak exceeds the cap are
flagged ZOMBIE.

Usage: tools/audit-concurrency.py [results_dir]   (default: results/)
"""
import json
import os
import sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "results")
DEFAULT_CAP = 3  # MAX_REPLICAS default of the single-node campaign


def peak_concurrency(jobs):
    ev = []
    for j in jobs:
        if j.get("started_at") and j.get("finished_at"):
            ev.append((j["started_at"], 1))
            ev.append((j["finished_at"], -1))
    ev.sort(key=lambda e: (e[0], e[1]))  # at equal time, end (-1) before start (+1)
    cur = peak = 0
    for _, d in ev:
        cur += d
        peak = max(peak, cur)
    return peak


def burst_first_waits(jobs, gap_s):
    """Smallest submit->start wait of the first job of each burst (bursts split by gap)."""
    jobs = sorted((j for j in jobs if j.get("submitted_at")), key=lambda j: j["submitted_at"])
    if not jobs:
        return None
    bursts, cur, last = [], [jobs[0]], jobs[0]["submitted_at"]
    for j in jobs[1:]:
        if gap_s and j["submitted_at"] - last > gap_s / 2:
            bursts.append(cur); cur = []
        cur.append(j); last = j["submitted_at"]
    bursts.append(cur)
    waits = []
    for b in bursts:
        first = min(b, key=lambda j: j["started_at"])
        waits.append(first["started_at"] - first["submitted_at"])
    return min(waits)


def cap_for(meta):
    mode = meta.get("mode", "")
    if mode.startswith(("canary", "direct")):
        return None  # E2*: primary + canary pods; a concurrency cap is not meaningful
    if "max_replicas" in meta:
        return int(meta["max_replicas"])
    if mode == "fixed":
        return int(meta.get("fixed_replicas", meta.get("replicas", DEFAULT_CAP)))
    return DEFAULT_CAP


rows, flagged = [], 0
for dirpath, _, files in sorted(os.walk(ROOT)):
    if "results.jsonl" not in files or "meta.json" not in files:
        continue
    with open(os.path.join(dirpath, "meta.json")) as f:
        meta = json.load(f)
    with open(os.path.join(dirpath, "results.jsonl")) as f:
        jobs = [json.loads(l) for l in f if l.strip()]
    if not jobs:
        continue
    cap = cap_for(meta)
    peak = peak_concurrency(jobs)
    workers = len({j.get("worker") for j in jobs})
    w0 = burst_first_waits(jobs, meta.get("gap_s", 0))
    rel = os.path.relpath(dirpath, ROOT)
    flag = ""
    if cap is not None and peak > cap:
        flag = "ZOMBIE"; flagged += 1
    rows.append((rel, meta.get("mode", "?"), cap, peak, workers, w0, flag))

print(f"{'run':58} {'mode':14} {'cap':>3} {'peak':>4} {'pods':>4} {'min_first_wait_s':>16}  flag")
for rel, mode, cap, peak, workers, w0, flag in rows:
    print(f"{rel:58} {mode:14} {str(cap) if cap is not None else '-':>3} {peak:>4} {workers:>4} "
          f"{(f'{w0:.1f}' if w0 is not None else '-'):>16}  {flag}")
print(f"\n{len(rows)} runs audited, {flagged} flagged")
sys.exit(1 if flagged else 0)
