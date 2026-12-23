#!/usr/bin/env python3
"""Measure tx relay in one archived monerosim run.   usage: analyze.py RUN_DIR [--from-hour 5]

Reads daemon_logs/*/bitmonero.log. Accepts the old ("Including transaction") and new ("Including tx") delivery lines.
Spread times count only each node's FIRST copy. "tail" is the time from 5% to 95% of nodes, so it leaves out most of
the Dandelion++ stem, which is random and the same in both versions.
"""
import argparse, gzip, json, re, statistics as st
from collections import Counter, defaultdict
from concurrent.futures import ProcessPoolExecutor
from datetime import datetime
from pathlib import Path
INC = re.compile(r"Including (?:tx|transaction) <([0-9a-f]{64})>")
TRAF = re.compile(r"\] (\d+) bytes (sent|received)\S* for category command-(\d+)")
NAMES = {"2002": "full txs", "2008": "fluffy block", "2010": "pool complement", "2011": "tx hashes", "2012": "tx requests"}
EVENTS = {"timeouts": "Removing stale request for tx", "peers_dropped": "Missed tx request more than threshold",
          "requests_sent": "transactions via NOTIFY_REQUEST_TX_POOL_TXS", "withheld": "SIM withholding",
          "late_empty_replies": "SIM late empty reply", "verify_drops": "Tx verification failed, dropping"}
EPOCH = datetime(2000, 1, 1)

def ts(line):
    return (datetime.strptime(line[:23], "%Y-%m-%d %H:%M:%S.%f") - EPOCH).total_seconds()

def one(job):
    path, start = job
    first, copies, sent, ev = {}, Counter(), Counter(), Counter()
    op = gzip.open if path.suffix == ".gz" else open
    with op(path, "rt", errors="replace") as f:
        for line in f:
            if "Including t" in line and (m := INC.search(line)):
                t = ts(line)
                first[m[1]] = min(t, first.get(m[1], t))
                copies[m[1]] += 1
            elif " bytes " in line and (m := TRAF.search(line)):
                if m[2] == "sent" and ts(line) >= start:
                    sent[m[3]] += int(m[1])
            else:
                for k, s in EVENTS.items():
                    if s in line:
                        ev[k] += 1
    return path.parent.name, first, copies, sent, ev

def pct(v, q):
    v = sorted(v)
    return v[min(len(v) - 1, int(q * len(v)))] if v else None

def main():
    p = argparse.ArgumentParser()
    p.add_argument("run", type=Path)
    p.add_argument("--from-hour", type=float, default=5)
    p.add_argument("--settle", type=float, default=600, help="skip txs first seen this many seconds before the end")
    a = p.parse_args()
    start = a.from_hour * 3600
    logs = sorted(a.run.glob("daemon_logs/*/bitmonero.log*"))
    if not logs:
        raise SystemExit(f"no daemon logs under {a.run}/daemon_logs")
    first, copies, sent, ev, nodes = defaultdict(dict), defaultdict(dict), Counter(), Counter(), set()
    with ProcessPoolExecutor() as ex:
        for node, f, c, s, e in ex.map(one, [(x, start) for x in logs]):
            nodes.add(node); sent += s; ev += e
            for h, t in f.items():
                first[h][node] = min(t, first[h].get(node, t))
            for h, n in c.items():
                copies[h][node] = copies[h].get(node, 0) + n
    if not first:
        raise SystemExit("no tx deliveries found: check the daemon log level and the delivery log line")
    end = max(max(v.values()) for v in first.values())
    txs = [h for h, v in first.items() if start <= min(v.values()) <= end - a.settle]
    # The sender never receives its own tx as a first copy, so full coverage is nodes - 1.
    need = len(nodes) - 1
    t50, t95, tail, last, late_nodes = [], [], [], [], []
    for h in txs:
        v = sorted(first[h].values()); z = v[0]
        at = lambda q: v[max(0, -(-int(q * need * 100) // 100) - 1)] if len(v) >= q * need else None
        a5, a50, a95 = at(.05), at(.5), at(.95)
        if a95 is not None:
            t50.append(a50 - z); t95.append(a95 - z); tail.append(a95 - a5); last.append(v[-1] - z)
            late_nodes.append(sum(x - a50 > 20 for x in v) / need)
    per_tx = len(txs) or 1
    out = {"run": a.run.name, "nodes": len(nodes), "txs": len(txs), "txs_reaching_95pct": len(t95),
           "copies_per_node_per_tx": round(sum(sum(copies[h].values()) for h in txs) / sum(len(copies[h]) for h in txs), 2) if txs else None}
    for name, v in (("t50", t50), ("t95", t95), ("tail_5_95", tail), ("last_node", last)):
        out[name + "_s"] = {"median": pct(v, .5), "p95": pct(v, .95), "max": max(v)} if v else None
    out["share_of_nodes_over_20s_late"] = round(st.mean(late_nodes), 4) if late_nodes else None
    out["MB_sent_by_message"] = {NAMES.get(k, k): round(n / 1e6, 2) for k, n in sent.most_common()}
    out["relay_kB_sent_per_node_per_tx"] = round(sum(sent[k] for k in ("2002", "2011", "2012")) / 1e3 / len(nodes) / per_tx, 2)
    out["events_whole_run"] = dict(ev)
    print(json.dumps(out, indent=1))
if __name__ == "__main__":
    main()
