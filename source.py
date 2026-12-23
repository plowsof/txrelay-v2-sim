#!/usr/bin/env python3
"""Split txs by who announced them first, a bad peer or an honest one.   usage: source.py RUN_DIR [--settle 120]
A tx whose first public broadcaster is bad is stuck at its source, whatever the honest nodes do."""
import argparse, re, statistics as st
from bisect import bisect_right
from collections import defaultdict, Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from analyze import pct, ts
A = re.compile(r"\[([\d.]+):\d+ \w+\] SIMTX (ann|pub) <([0-9a-f]{64})>")
ADD = re.compile(r"added to pool: txid <([0-9a-f]{64})>")
def one(p):
    ann, pub, add = {}, {}, {}
    for l in open(p, errors="replace"):
        if "SIMTX ann" in l or "SIMTX pub" in l:
            m = A.search(l)
            (ann if m[2] == "ann" else pub).setdefault(m[3], (ts(l), m[1]))
        elif "added to pool" in l and (m := ADD.search(l)): add.setdefault(m[1], ts(l))
    return p.parent.name[7:], ann, pub, add
def main():
    ap = argparse.ArgumentParser(); ap.add_argument("run", type=Path); ap.add_argument("--settle", type=float, default=120)
    a = ap.parse_args(); bad, ip = set(), {}
    for host, body in re.findall(r"^  (\S+):\n((?:    .*\n|\n)+)", (a.run / "shadow_agents.yaml").read_text(), re.M):
        if m := re.search(r"ip_addr: *[\"']?([\d.]+)", body): ip[m[1]] = host
        if re.search(r"bin/monerod-(late|silent)\b", body): bad.add(host)
    with ProcessPoolExecutor(6) as ex: res = list(ex.map(one, sorted(a.run.glob("daemon_logs/*/bitmonero.log"))))
    first, owner = {}, {}
    for n, ann, pub, add in res:
        for d in (ann, pub):
            for h, v in d.items(): first[h] = min(v, first.get(h, v))
        for h, t in add.items(): owner[h] = min((t, n), owner.get(h, (t, n)))
    end = max(t for t, _ in first.values()); groups = defaultdict(list); via = Counter()
    for h, (z, src) in first.items():
        if not 18000 <= z <= end - a.settle: continue
        k = "bad first" if ip.get(src) in bad else "honest first"
        got = sorted(pub[h][0] - z for n, ann, pub, add in res if n not in bad and h in pub and not (h in add and add[h] < (ann[h][0] if h in ann else z)))
        groups[k].append([100 * bisect_right(got, w) / len(got) for w in (2, 5, 10, 20, 30)] + [pct(got, .95), got[-1]])
        if k == "bad first": via[owner[h][1], ip[src]] += 1
    print(a.run.name)
    for k, v in sorted(groups.items()):
        c = list(zip(*v))
        print(f" {k}: {len(v)} txs, reach at 2/5/10/20/30 s", [round(st.mean(x), 1) for x in c[:5]], "95%% of nodes: median %.1f p95 %.1f max %.1f; last node max %.1f" % (pct(c[5], .5), pct(c[5], .95), max(c[5]), max(c[6])))
    print(" sender and bad broadcaster:", len(via), "pairs", via.most_common(6))
if __name__ == "__main__": main()
