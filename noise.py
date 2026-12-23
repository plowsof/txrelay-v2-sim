#!/usr/bin/env python3
"""Is the gap in reach between two runs bigger than chance?   usage: noise.py RUN_A RUN_B [--settle 120]
Prints B minus A in points with a 95% bootstrap range over txs. One seed each, so it covers tx-to-tx noise only."""
import argparse, random, statistics as st
from bisect import bisect_right
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
import requests as R
p = argparse.ArgumentParser(); p.add_argument("runs", type=Path, nargs=2); p.add_argument("--settle", type=float, default=120)
a = p.parse_args()
AT = (1, 2, 3, 4, 5, 6, 8, 10, 20)
def reach(run):
    with ProcessPoolExecutor() as ex: res = list(ex.map(R.one, sorted(run.glob("daemon_logs/*/bitmonero.log"))))
    print(run.name, "bad nodes left out:", sum(r[1] for r in res))
    fl = {}
    for _, _, d, _ in res:
        for h, (t, anns, _) in d.items():
            for x in [t] * (t is not None) + anns[:1]: fl[h] = min(x, fl.get(h, x))
    end, out = max(fl.values()), []
    for h, z in fl.items():
        if not 18000 <= z <= end - a.settle: continue
        got = [d[h][0] - z for _, bad, d, add in res if not bad and h in d and d[h][0] is not None
               and not (h in add and add[h] < (d[h][1][0] if d[h][1] else z))]
        got.sort(); out.append([100 * bisect_right(got, w) / len(got) for w in AT] + [got[-(-95 * len(got) // 100) - 1]])
    return out
A, C = map(reach, a.runs); rng = random.Random(1)
print("txs where under half the nodes had it at 10 s: A %.1f%% of %d, B %.1f%% of %d" % sum(((100 * st.mean(r[7] < 50 for r in v), len(v)) for v in (A, C)), ()))
for i, w in enumerate(AT + ("t95 s",)):
    x, y = [r[i] for r in A], [r[i] for r in C]
    b = sorted(st.mean(rng.choices(y, k=len(y))) - st.mean(rng.choices(x, k=len(x))) for _ in range(2000))
    print(w, "A %.2f B %.2f diff %+.2f range %+.2f to %+.2f" % (st.mean(x), st.mean(y), st.mean(y) - st.mean(x), b[50], b[1949]))
