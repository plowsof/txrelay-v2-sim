#!/usr/bin/env python3
"""Follow every tx request in one archived run.   usage: requests.py RUN_DIR [--from-hour 5] [--slowest 10]

Needs daemons built with instrument.patch (SIMTX log lines). Bad peers' own logs are left out.
Times start at the first public announcement or delivery of each tx anywhere in the network.
"""
import argparse, csv, gzip, io, json, re
from bisect import bisect_right
from collections import Counter, defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from analyze import pct, ts
H = r"<([0-9a-f]{64})>"
RX = {"ann": re.compile(rf"SIMTX ann {H} (\S+)"), "req": re.compile(rf"SIMTX req {H} (\S+) (\d+)"),
      "rep": re.compile(r"SIMTX rep (\S+) (\d+) (\d+)"), "pub": re.compile(rf"SIMTX pub {H} (\S+)"),
      "close": re.compile(r"SIMTX close (\S+)")}
HEIGHT = re.compile(r"HEIGHT (\d+)")
ADDED = re.compile(rf"Transaction added to pool: txid {H}")
WITHIN = (1, 2, 3, 4, 5, 6, 8, 10, 15, 20, 30, 60, 120)
TIMEOUT = 30

def one(path):
    """Per tx on this node: pub time, announcements, and how each request ended."""
    ann, req, pub, added = defaultdict(dict), defaultdict(list), {}, {}
    reps, closes, bad, blocks, drops = {}, {}, False, {}, []
    with open(path, errors="replace") as f:
        for line in f:
            if "SIM withholding" in line:
                bad = True
            elif "SIMTX " in line:
                kind = line.split("SIMTX ", 1)[1].split(" ", 1)[0]
                if kind not in RX: continue
                m, t = RX[kind].search(line), ts(line)
                if kind == "ann": ann[m[1]].setdefault(m[2], t)
                elif kind == "req": req[m[1]].append((t, m[2], m[3]))
                elif kind == "rep": reps[m[1], m[2]] = t
                elif kind == "pub": pub.setdefault(m[1], (t, m[2]))
                else: closes[m[1]] = t
            elif "added to pool" in line and (m := ADDED.search(line)):
                added.setdefault(m[1], ts(line))
            elif "HEIGHT" in line and (m := HEIGHT.search(line)):
                blocks.setdefault(int(m[1]), ts(line))
            elif "Missed tx request more than threshold" in line:
                drops.append(ts(line))
    out = {}
    for h in set(ann) | set(pub):
        got = pub.get(h)
        rows = []
        for t, conn, nonce in req.get(h, []):
            ends = [(t + TIMEOUT, "timeout")]
            if got and got[0] >= t:
                ends.append((got[0], "delivered" if got[1] == conn else "other_peer_delivered"))
            r = reps.get((conn, nonce))
            if r is not None and not (got and got[1] == conn and got[0] >= t):
                ends.append((r, "empty_reply"))
            if closes.get(conn, -1) >= t:
                ends.append((closes[conn], "closed"))
            end, how = min(ends)
            rows.append((t, end - t, how, sum(a <= end for c, a in ann[h].items() if c != conn)))
        out[h] = (got[0] if got else None, sorted(ann[h].values()), rows)
    return path.parent.name, bad, out, added, blocks, drops

def dist(v):
    return {"median": round(pct(v, .5), 2), "p95": round(pct(v, .95), 2), "p99": round(pct(v, .99), 2),
            "max": round(max(v), 2)} if v else None

def main():
    p = argparse.ArgumentParser()
    p.add_argument("run", type=Path)
    p.add_argument("--from-hour", type=float, default=5)
    p.add_argument("--settle", type=float, default=600, help="skip txs fluffed this many seconds before the last one")
    p.add_argument("--slowest", type=int, default=10)
    p.add_argument("--csv", metavar="PREFIX", help="also write PREFIX-{arrivals,requests,txs,drops}.csv.gz for plots.R")
    a = p.parse_args()
    with ProcessPoolExecutor() as ex:
        res = list(ex.map(one, sorted(a.run.glob("daemon_logs/*/bitmonero.log"))))
    # Bad peers come from the scenario: one that was never asked for a tx logs nothing unusual.
    cfg = a.run / "shadow_agents.yaml"
    listed = set()
    if cfg.exists():
        for host, body in re.findall(r"^  (\S+):\n((?:    .*\n|\n)+)", cfg.read_text(), re.M):
            if re.search(r"bin/monerod-(late|silent|spy)\b", body): listed.add(f"monero-{host}")
    nodes = {n: d for n, bad, d, *_ in res if not bad and n not in listed}
    fluff, submit, skip = {}, {}, defaultdict(set)
    for _, _, d, added, *_ in res:
        for h, (t, anns, _) in d.items():
            # An announcement also means the tx is public: a bad first broadcaster holds back the tx itself.
            for t in [t] * (t is not None) + anns[:1]: fluff[h] = min(t, fluff.get(h, t))
        for h, t in added.items(): submit[h] = min(t, submit.get(h, t))
    if not fluff:
        raise SystemExit("no SIMTX lines: was the daemon built with instrument.patch?")
    # Leave out nodes that already held a tx privately (its sender and the stem nodes): they were not waiting for it.
    held = 0
    for n, _, _, added, *_ in res:
        for h in [h for h in nodes.get(n, ()) if h in added and h in fluff]:
            t, anns, _ = nodes[n][h]
            if added[h] < (anns[0] if anns else fluff[h]) or t is None:
                del nodes[n][h]; skip[h].add(n); held += 1
        for h, t in added.items():
            if n in nodes and h in fluff and h not in nodes[n]: skip[h].add(n)
    end = max(fluff.values())
    found = {}
    for *_, blocks, _ in res:
        for k, t in blocks.items(): found[k] = min(t, found.get(k, t))
    found = sorted(found.values())
    txs = [h for h, t in fluff.items() if a.from_hour * 3600 <= t <= end - a.settle]
    reach, spread, outcome, waits = [], defaultdict(list), Counter(), []
    first_ann, ann_to_req, req_to_tx, gaps, alts, nreq, slow = [], [], [], [], [], Counter(), []
    blocked = undelivered = undelivered_offered = 0
    rows_a, rows_r = [("tx", "node", "seconds")], [("tx", "node", "seconds", "ended")]
    # When each tx started, and how long after that a block came: a node can also get the tx inside the block.
    rows_t, rows_d = [("tx", "start", "next_block")], [("seconds",)] + [(round(t, 3),) for t in sorted(t for *_, d in res for t in d)]
    for i, h in enumerate(sorted(txs, key=fluff.get), 1):
        z = fluff[h]
        k = bisect_right(found, z)
        rows_t.append((i, round(z, 3), round(found[k] - z, 3) if k < len(found) else ""))
        got = sorted(d[h][0] - z for d in nodes.values() if h in d and d[h][0] is not None)
        want = len(nodes) - len(skip[h])
        reach.append([100 * bisect_right(got, w) / want for w in WITHIN])
        for q in (50, 90, 95, 99):
            k = -(-q * want // 100)
            if len(got) >= k: spread[q].append(got[k - 1])
        for n, d in nodes.items():
            if n in skip[h]: continue
            t, anns, rows = d.get(h, (None, [], []))
            rows_a.append((i, n[7:], "" if t is None else round(t - z, 3)))
            rows_r += [(i, n[7:], round(x[1], 3), x[2]) for x in rows]
            if t is None:
                undelivered += 1; undelivered_offered += bool(anns)
            if anns:
                first_ann.append(anns[0] - z)
                gaps += [b - anns[0] for b in anns[1:2]]
            if rows:
                nreq[min(len(rows), 4)] += 1
                ann_to_req.append(rows[0][0] - anns[0] if anns else 0)
                for _, took, how, alt in rows:
                    outcome[how] += 1; waits.append(took); alts.append(alt)
                    if how == "delivered": req_to_tx.append(took)
            late = (t if t is not None else end) - (anns[0] if anns else z)
            if anns and late > 5:
                failed = any(how in ("timeout", "empty_reply", "other_peer_delivered") for _, _, how, _ in rows)
                blocked += failed
                slow.append((round(late, 1), h[:12], n, len(anns), [(round(x[0] - z, 1), round(x[1], 1), x[2]) for x in rows]))
    for name, rows in (("arrivals", rows_a), ("requests", rows_r), ("txs", rows_t), ("drops", rows_d)) if a.csv else ():
        with open(f"{a.csv}-{name}.csv.gz", "wb") as f, gzip.GzipFile("", "wb", 9, f, 0) as z, io.TextIOWrapper(z, newline="") as t:
            csv.writer(t, lineterminator="\n").writerows(rows)
    total, pairs = sum(outcome.values()) or 1, (len(txs) * len(nodes)) or 1
    out = {"run": a.run.name, "honest_nodes": len(nodes), "bad_nodes": len(res) - len(nodes), "already_held_pairs_left_out": held, "txs": len(txs),
        "submit_to_first_fluff_s": dist([fluff[h] - submit[h] for h in txs if h in submit]),
        "seconds_from_first_fluff_to_reach": {f"{q}%": dist(v) | {"txs": len(v)} for q, v in sorted(spread.items())},
        "mean_percent_of_nodes_reached_within_s": {w: round(sum(r[i] for r in reach) / len(reach), 2) for i, w in enumerate(WITHIN)} if reach else None,
        "worst_tx_percent_reached_within_s": {w: round(min(r[i] for r in reach), 2) for i, w in enumerate(WITHIN)} if reach else None,
        "first_fluff_to_first_announcement_s": dist(first_ann), "announcement_to_request_s": dist(ann_to_req),
        "request_to_tx_s": dist(req_to_tx), "first_to_second_announcement_s": dist(gaps),
        "requests": total, "requests_ended_percent": {k: round(100 * v / total, 2) for k, v in outcome.most_common()},
        "requests_open_after_s_percent": {w: round(100 * sum(x >= w for x in waits) / total, 2) for w in (1, 5, 10, 15, 30)},
        "node_tx_pairs_by_request_count": {("4+" if k == 4 else k): v for k, v in sorted(nreq.items())},
        "other_announcers_while_waiting": dist(alts),
        "node_tx_pairs_over_5s_after_announcement_percent": round(100 * len(slow) / pairs, 3),
        "of_those_with_a_failed_request": blocked,
        "never_received": undelivered, "never_received_though_announced": undelivered_offered,
        "slowest": [dict(zip(("wait_s", "tx", "node", "announcers", "requests_start_took_end"), x)) for x in sorted(slow, reverse=True)[:a.slowest]]}
    print(json.dumps(out, indent=1))
if __name__ == "__main__":
    main()
