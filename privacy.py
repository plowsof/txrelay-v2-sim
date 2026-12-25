#!/usr/bin/env python3
"""How often can spies name the sender of a tx?   usage: privacy.py RUN_DIR > run.json | --compare run.json... [--pair OLD NEW] | --test

Needs stem-log.patch. In a run with blocking spies (monerod-spy), those are the spies. In any other run, quiet spies are
picked afterwards: random sets of relays that accept incoming connections. A share of spies is a share of all such nodes.
Spies work together and use fixed rules:
  handed     the peer that first handed one of them the tx in the quiet phase (no guess if none got it that way)
  announced  the first peer that announced the tx to one of them
  combined   handed, or else announced
Main number, chosen before the real runs: combined for quiet spies, announced for blocking spies.
The 33% share was added after the first two networks: about that share of the reachable real network looks modified.
"""
import argparse, json, random, re, statistics as st, sys, tempfile
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from analyze import pct, ts
SEEN = re.compile(r"\[([\d.]+):\d+ \w+\] SIMTX (stem|ann) <([0-9a-f]{64})>")
SENT = re.compile(r"\[RPC.*added to pool: txid <([0-9a-f]{64})>")
RULES = ("handed", "announced", "combined")

def one(path):
    """First time each peer handed or announced each tx to this node, the txs its own wallet sent, and if peers can connect."""
    seen, sent, reachable = {"stem": {}, "ann": {}}, {}, False
    with open(path, errors="replace") as f:
        for line in f:
            if "SIMTX " in line:
                reachable = reachable or " INC] " in line
                if m := SEEN.search(line): seen[m[2]].setdefault((m[3], m[1]), ts(line))
            elif "added to pool" in line and (m := SENT.search(line)): sent.setdefault(m[1], ts(line))
    return path.parent.name.removeprefix("monero-"), seen, sent, reachable

def guess(spies, stem, ann):
    """stem and ann: [(time, node, peer)] for one tx, oldest first. Peers that are spies themselves are no candidates."""
    first = lambda rows: next((p for _, n, p in rows if n in spies and p not in spies), None)
    handed, announced = first(stem), first(ann)
    return handed, announced, handed or announced

def score(txs, spies):
    right, touched, n = [0] * 3, 0, 0
    for sender, _, stem, ann in txs:
        if sender in spies: continue
        g = guess(spies, stem, ann); n += 1; touched += g[0] is not None
        for i in range(3): right[i] += g[i] == sender
    return {"txs": n, "reached_a_spy_in_quiet_phase": 100 * touched / n} | {f"{k}_right": 100 * r / n for k, r in zip(RULES, right)}

def measure(run, from_hour, settle, draws):
    hosts = re.findall(r"^  (\S+):\n((?:    .*\n|\n)+)", (run / "shadow_agents.yaml").read_text(), re.M)
    ip = {m[1]: h for h, body in hosts if (m := re.search(r"ip_addr: *[\"']?([\d.]+)", body))}
    blocking = {h for h, body in hosts if "bin/monerod-spy" in body}
    with ProcessPoolExecutor() as ex: res = list(ex.map(one, sorted(run.glob("daemon_logs/*/bitmonero.log"))))
    open_nodes = {n for n, _, _, r in res if r}
    got, senders = {"stem": defaultdict(list), "ann": defaultdict(list)}, {}
    for n, seen, sent, _ in res:
        for kind, d in seen.items():
            for (h, peer), t in d.items(): got[kind][h].append((t, n, ip.get(peer, peer)))
        for h, t in sent.items(): senders[h] = (n, t)
    if not got["stem"]: raise SystemExit("no quiet phase in the logs: was monerod built with stem-log.patch?")
    end = max(t for _, t in senders.values()) - settle
    txs = [(n, t, sorted(got["stem"][h]), sorted(got["ann"][h])) for h, (n, t) in senders.items() if from_hour * 3600 <= t <= end and h in got["ann"]]
    hops = [len({n for _, n, _ in s}) for _, _, s, _ in txs]
    wait = lambda rows: {"median": round(pct(rows, .5), 1), "p95": round(pct(rows, .95), 1)} if rows else None
    public = [(a[0][0] - t, any(n in blocking for _, n, _ in s)) for _, t, s, a in txs]
    out = {"run": run.name, "txs": len(txs), "senders": len({t[0] for t in txs}), "nodes_accepting_connections": len(open_nodes),
           "quiet_phase_nodes_mean": round(st.mean(hops), 2), "seconds_until_announced": wait([w for w, _ in public])}
    if blocking:
        out["seconds_until_announced_if_swallowed"] = wait([w for w, s in public if s])
        out["spies"] = {"blocking": {"nodes": len(blocking)} | score(txs, blocking)}
    else:
        pool, rng, out["spies"] = sorted(n for n in open_nodes if n.startswith("relay")), random.Random(1), {}
        for share in (5, 10, 20, 33):
            k = round(share * len(open_nodes) / 100)
            s = [score(txs, set(rng.sample(pool, k))) for _ in range(draws)]
            out["spies"][f"quiet {share}%"] = {"nodes": k} | {m: st.mean(x[m] for x in s) for m in s[0]}
    return out

def compare(files, old, new):
    """Pairs runs that differ only in the version. The unit is a whole run: txs of one node share their route."""
    runs = {f.stem.removesuffix(".privacy"): json.loads(f.read_text()) for f in files}
    pairs = [(r, runs[o]) for n, r in sorted(runs.items()) if n.split("-")[0] == old and (o := n.replace(old, new, 1)) in runs]
    print(f"| Spies | Networks | Rule | {old} | {new} | Difference (95% interval) |\n|---|---|---|---|---|---|")
    T = [0, 12.71, 4.30, 3.18, 2.78, 2.57, 2.45, 2.36, 2.31, 2.26, 2.23]
    for kind in ("quiet 5%", "quiet 10%", "quiet 20%", "quiet 33%", "blocking"):
        p = [(a["spies"][kind], b["spies"][kind]) for a, b in pairs if kind in a["spies"]]
        for m in ("combined_right", "handed_right", "announced_right", "reached_a_spy_in_quiet_phase") if len(p) > 1 else ():
            d = [b[m] - a[m] for a, b in p]; e = T[min(len(d) - 1, 10)] * st.stdev(d) / len(d) ** .5
            print(f"| {kind} | {len(p)} | {m.replace('_', ' ')} | {st.mean(a[m] for a, _ in p):.1f}% | {st.mean(b[m] for _, b in p):.1f}% "
                  f"| {st.mean(d):+.1f} ({st.mean(d) - e:+.1f} to {st.mean(d) + e:+.1f}) |")

def test():
    """A made-up network where every answer is known: relay-1 to relay-4 accept connections, users u and w send."""
    ips = {"u": "1.0.0.9", "w": "1.0.0.8"} | {f"relay-{i}": f"1.0.0.{i}" for i in range(1, 5)}
    a, b, c = "a" * 64, "b" * 64, "c" * 64
    rows = [("u", 0, None, a), ("relay-1", 1, "u", a), ("relay-2", 2, "relay-1", a),   # u -> relay-1 -> relay-2, who announces
            ("relay-3", 5, "relay-2", a), ("relay-4", 6, "relay-3", a),
            ("w", 10, None, b), ("relay-3", 11, "w", b), ("relay-1", 50, "w", b), ("relay-4", 51, "relay-1", b),  # relay-3 swallows it
            ("w", 90, None, c)]  # too late to count
    kind = {0: "sent", 1: "stem", 2: "stem", 10: "sent", 11: "stem", 90: "sent"}
    for spy in (None, "relay-3"):
        with tempfile.TemporaryDirectory() as d:
            run = Path(d); logs = defaultdict(str)
            for n, t, peer, h in rows:
                at = f"2000-01-01 00:{t // 60:02}:{t % 60:02}.000 "
                logs[n] += at + (f"[RPC0] INFO txpool Transaction added to pool: txid <{h}> x\n" if peer is None else
                                 f"[P2P1] INFO net.p2p.msg [{ips[peer]}:1 INC] SIMTX {kind.get(t, 'ann')} <{h}> id\n")
            for n in ips:
                (run / "daemon_logs" / f"monero-{n}").mkdir(parents=True); (run / "daemon_logs" / f"monero-{n}" / "bitmonero.log").write_text(logs[n])
            (run / "shadow_agents.yaml").write_text("hosts:\n" + "".join(f"  {n}:\n    ip_addr: {i}\n    path: bin/monerod-{'spy' if n == spy else 'x'}\n" for n, i in ips.items()))
            r = measure(run, 0, 30, 1)
            assert (r["txs"], r["senders"], r["nodes_accepting_connections"]) == (2, 2, 4), r
            assert r["quiet_phase_nodes_mean"] == 1.5, r
            if spy: assert r["spies"]["blocking"] == {"nodes": 1, "txs": 2, "reached_a_spy_in_quiet_phase": 50, "handed_right": 50, "announced_right": 0, "combined_right": 50}, r
    txs = [("u", 0, [(1, "relay-1", "u"), (2, "relay-2", "relay-1")], [(5, "relay-3", "relay-2"), (6, "relay-4", "relay-3")]),
           ("w", 10, [(11, "relay-3", "w")], [(50, "relay-1", "w"), (51, "relay-4", "relay-1")])]
    want = {("relay-1",): (50, 50, 50, 100), ("relay-2",): (50, 0, 0, 0), ("relay-4",): (0, 0, 0, 0),
            ("relay-1", "relay-2"): (50, 50, 50, 100), ("relay-1", "relay-4"): (50, 50, 50, 100)}
    for spies, w in want.items():
        s = score(txs, set(spies)); assert (s["reached_a_spy_in_quiet_phase"], s["handed_right"], s["announced_right"], s["combined_right"]) == w, (spies, s)
    print("privacy.py: all known answers right")

if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("runs", nargs="*", type=Path); p.add_argument("--compare", action="store_true"); p.add_argument("--test", action="store_true")
    p.add_argument("--from-hour", type=float, default=0.2); p.add_argument("--settle", type=float, default=200, help="skip txs sent this many seconds before the last one: timers run for up to 180 s")
    p.add_argument("--draws", type=int, default=200, help="random sets of quiet spies")
    p.add_argument("--pair", nargs=2, default=("stemmaster", "stemp9295"), help="the two versions --compare looks at")
    a = p.parse_args()
    if a.test: test()
    elif a.compare: compare(a.runs, *a.pair)
    else: print(json.dumps(measure(a.runs[0], a.from_hour, a.settle, a.draws), indent=1))
