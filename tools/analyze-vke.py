#!/usr/bin/env python3
"""Summarise the multi-node (VKE) campaign E3.

Per run (results/E3-vke-g<gap>-sd<stab>/<mode>-n<jobs>-b3-r<rep>/):
  wait p50/p95/max   submit -> start latency over all jobs (s)
  makespan           from meta.json (s)
  completed/foreign  this run's jobs / results of other runs found on the queue (runs with
                     completed < jobs are excluded from the per-cell table)
  replica_s          integral of ready replicas over the run window (replica-seconds)
  node_s             integral of Ready worker nodes over the run window (node-seconds; infra excluded)
  usd                node_s x hourly node price / 3600 (default: Vultr vc2-2c-4gb, $0.027/h; --node-usd)
  nodes_new          worker nodes that first appeared during the run (provisioned by the autoscaler)
  nodes_new_used     of those, nodes that ran at least one job
  pend_max           longest time a worker pod stayed Pending (s) = node provisioning + image pull + start
  burst_first_wait   wait of the first job of each burst (s), '|'-separated
Then per cell (gap, stab, mode, jobs): median over replicates with min-max, n.

Usage: tools/analyze-vke.py [--node-usd 0.027] [--csv out.csv] [results_dir]
"""
import argparse
import csv
import glob
import json
import os
import re
import statistics as st
import sys
from collections import defaultdict

ap = argparse.ArgumentParser()
ap.add_argument("root", nargs="?", default=os.path.join(os.path.dirname(__file__), "..", "results"))
ap.add_argument("--node-usd", type=float, default=0.027, help="USD per worker-node hour")
ap.add_argument("--csv", default=None, help="write per-run rows to this CSV")
ap.add_argument("--prefix", default="E3-vke-", help="experiment directory prefix")
args = ap.parse_args()


def pct(xs, p):
    xs = sorted(xs)
    if not xs:
        return float("nan")
    k = (len(xs) - 1) * p
    f, c = int(k), min(int(k) + 1, len(xs) - 1)
    return xs[f] + (xs[c] - xs[f]) * (k - f)


def integrate(rows, col):
    """Sum col * dt over consecutive timeline rows."""
    tot = 0.0
    for a, b in zip(rows, rows[1:]):
        tot += a[col] * (b["ts"] - a["ts"])
    return tot


def read_csv(path):
    with open(path) as f:
        return list(csv.DictReader(f))


def node_names(path):
    try:
        with open(path) as f:
            return {l.split()[0] for l in f if l.startswith("workers-")}
    except FileNotFoundError:
        return set()


def analyse(run):
    meta = json.load(open(os.path.join(run, "meta.json")))
    jobs = [json.loads(l) for l in open(os.path.join(run, "results.jsonl")) if l.strip()]
    tl = [{k: int(v) for k, v in r.items()} for r in read_csv(os.path.join(run, "timeline.csv"))]
    pods = read_csv(os.path.join(run, "pods.csv")) if os.path.exists(os.path.join(run, "pods.csv")) else []

    prefix = f"{meta['experiment']}-{meta['mode']}-r{meta['replicate']}-"
    foreign = [j for j in jobs if not j["id"].startswith(prefix)]
    jobs = [j for j in jobs if j["id"].startswith(prefix)]
    waits = [j["started_at"] - j["submitted_at"] for j in jobs]
    # bursts: split submitted_at by gaps larger than half the configured gap
    gap = meta.get("gap_s", 0)
    js = sorted(jobs, key=lambda j: j["submitted_at"])
    bursts, cur = [], [js[0]]
    for j in js[1:]:
        if gap and j["submitted_at"] - cur[-1]["submitted_at"] > gap / 2:
            bursts.append(cur); cur = []
        cur.append(j)
    bursts.append(cur)
    burst_first = [min(b, key=lambda j: j["started_at"])["started_at"] - b[0]["submitted_at"] for b in bursts]

    replica_s = integrate(tl, "ready_replicas")
    node_s = integrate([{**r, "workers": max(r["nodes_ready"] - 1, 0)} for r in tl], "workers")

    start_nodes = node_names(os.path.join(run, "nodes-start.txt"))
    pod_node, pending_first, running_first, seen_nodes = {}, {}, {}, set()
    for r in pods:
        ts, pod, phase, node = int(r["ts"]), r["pod"], r["phase"], r["node"]
        if node:
            pod_node[pod] = node; seen_nodes.add(node)
        if phase == "Pending":
            pending_first.setdefault(pod, ts)
        elif phase == "Running":
            running_first.setdefault(pod, ts)
    nodes_new = seen_nodes - start_nodes
    used_nodes = {pod_node.get(j["worker"]) for j in jobs} - {None}
    pend = [running_first[p] - pending_first[p] for p in pending_first if p in running_first]
    # a pod seen Pending but never Running was cancelled by a scale-down before its node arrived
    cancelled = sum(1 for p in pending_first if p not in running_first)

    return {
        "exp": meta["experiment"], "mode": meta["mode"], "jobs": meta["jobs"], "gap": gap,
        "stab": meta.get("scaledown_stabilization_s", ""), "rep": meta["replicate"],
        "completed": len(jobs), "foreign": len(foreign), "errors": meta.get("errors", 0),
        "makespan": meta["makespan_s"],
        "wait_p50": pct(waits, 0.5), "wait_p95": pct(waits, 0.95), "wait_max": max(waits),
        "job_s_med": st.median(j["duration_s"] for j in jobs),
        "replica_s": round(replica_s), "node_s": round(node_s),
        "usd": round(node_s / 3600 * args.node_usd, 3),
        "nodes_start": len(start_nodes), "nodes_new": len(nodes_new),
        "nodes_new_used": len(nodes_new & used_nodes), "pods_cancelled": cancelled,
        "pend_max": max(pend) if pend else 0,
        "burst_first_wait": "|".join(f"{w:.0f}" for w in burst_first),
    }


rows = []
for meta_path in sorted(glob.glob(os.path.join(args.root, f"{args.prefix}*", "*", "meta.json"))):
    run = os.path.dirname(meta_path)
    if "_contaminated" in run:
        continue
    try:
        rows.append(analyse(run))
    except Exception as exc:  # noqa: BLE001
        print(f"skip {run}: {exc}", file=sys.stderr)

if not rows:
    sys.exit("no runs found")

cols = ["exp", "mode", "jobs", "rep", "completed", "foreign", "makespan", "wait_p50", "wait_p95", "wait_max",
        "replica_s", "node_s", "usd", "nodes_new", "nodes_new_used", "pods_cancelled", "pend_max", "burst_first_wait"]
if args.csv:
    with open(args.csv, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader(); w.writerows(rows)

print("## Per run")
print("| " + " | ".join(cols) + " |")
print("|" + "---|" * len(cols))
for r in rows:
    print("| " + " | ".join(f"{r[c]:.0f}" if isinstance(r[c], float) else str(r[c]) for c in cols) + " |")

# per cell aggregation
cells = defaultdict(list)
for r in rows:
    if r["completed"] != r["jobs"] or r["errors"]:
        continue
    cells[(r["gap"], r["stab"], r["mode"], r["jobs"])].append(r)


def agg(xs, nd=0):
    if len(xs) == 1:
        return f"{xs[0]:.{nd}f}"
    return f"{st.median(xs):.{nd}f} [{min(xs):.{nd}f}-{max(xs):.{nd}f}]"


print("\n## Per cell: median [min-max] over replicates (complete runs only)")
hdr = ["gap", "stab", "mode", "jobs", "n", "makespan", "wait_p95", "wait_max", "replica_s", "node_s", "usd", "nodes_new", "new_used", "cancelled", "pend_max"]
print("| " + " | ".join(hdr) + " |")
print("|" + "---|" * len(hdr))
for key in sorted(cells, key=lambda k: (k[0], k[3], str(k[1]), k[2])):
    rs = cells[key]
    g = lambda c, nd=0: agg([x[c] for x in rs], nd)  # noqa: E731
    print(f"| {key[0]} | {key[1]} | {key[2]} | {key[3]} | {len(rs)} | {g('makespan')} | {g('wait_p95')} | {g('wait_max')} | "
          f"{g('replica_s')} | {g('node_s')} | {g('usd', 2)} | {g('nodes_new')} | {g('nodes_new_used')} | {g('pods_cancelled')} | {g('pend_max')} |")

print(f"\n{len(rows)} runs; node price ${args.node_usd}/h; node_s counts Ready worker nodes inside the run window only "
      "(nodes the autoscaler keeps for ~10 min after a run are not attributed).")
