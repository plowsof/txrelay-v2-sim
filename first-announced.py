"""usage: first-announced.py RUN.tar.gz   One row per tx: seconds from sending to first announcement and to 95% of honest nodes; what triggered the first announcement."""
import csv, gzip, io, re, sys, tarfile, math
from collections import defaultdict
name = sys.argv[1].split("/")[-1].removesuffix(".tar.gz")
with tarfile.open(sys.argv[1]) as t:
    get = lambda f: t.extractfile(f"{name}/{f}").read()
    ev, ag = get("events.csv.gz"), get("shadow_agents.yaml").decode()
hosts = re.findall(r"^  (\S+):\n((?:    .*\n|\n)+)", ag, re.M)
ip = {m[1]: h for h, b in hosts if (m := re.search(r"ip_addr: *[\"']?([\d.]+)", b))}
block = {h for h, b in hosts if "bin/monerod-spy" in b}
nodes, stem, ann, have, sent = set(), defaultdict(list), {}, defaultdict(dict), {}
for r in csv.DictReader(io.TextIOWrapper(gzip.open(io.BytesIO(ev)), newline="")):
    k, n, x = r["kind"], r["node"], r["tx"]
    if k == "node": nodes.add(n); continue
    t = float(r["time"]); p = ip.get(r["peer"], r["peer"])
    if k == "sent": sent[x] = (n, t)
    else:
        if k == "stem": stem[x].append((t, n, p))
        else: a = (t, p); ann[x] = min(ann.get(x, a), a)
    have[x][n] = min(t, have[x].get(n, t))
honest = nodes - block; end = max(t for _, t in sent.values()) - 200; need = math.ceil(.95 * len(honest))
for x, (n, t) in sent.items():
    if not (720 <= t <= end and x in ann) or n in block: continue
    ft, who = ann[x]; before = [s for s in stem[x] if s[0] <= ft]
    fwd = any(p == who for _, _, p in before)
    times = sum(m == who for _, m, _ in before) + (who == n)      # how often this node got it in the quiet phase
    why = "end of quiet phase" if not fwd else "came back" if times > 1 else "timer"
    got = sorted(v for m, v in have[x].items() if m in honest)
    print(name, x, int(any(m in block for _, m, _ in before)), round(ft - t, 3), round(got[need - 1] - t, 3) if len(got) >= need else "", why, len(honest), sep=",")
