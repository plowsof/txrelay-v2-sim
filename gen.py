#!/usr/bin/env python3
"""Write one monerosim scenario. Every arm has the same nodes, start times and seed; only the binaries differ.

usage: gen.py ARM OUT [--nodes 125] [--users 25] [--seed 12345] [--bad 0.1] [--rate 0.3] [--window 30]
ARM is a daemon, optionally followed by a kind of bad peer: v1, v2, master, p11924, p11925, both, mixed (half v1,
half v2); then -silent (some relays never answer requests), -late (some send an empty reply after 22-27 s) or
-slow (some are honest but take 7-8 s to deliver a tx), -miss20 or -miss50 (slow, and that share of their replies comes
after 35 s, past the 30 s timeout). p11924fix and bothfix add count-silent-peers.patch; p11924new is the PR at 82307fff8,
p9295 is master with #9295.
stemmaster and stemp9295 log the quiet phase of Dandelion++, for privacy.py. stemp9295exp adds pr-9295-exponential.patch,
stemp9295embargo and stemp9295fluff only its embargo or its fluff timers, stemp9295short also pr-9295-short-embargo.patch. With -spy, some relays that accept incoming
connections swallow the txs they get in that phase; the others then depend on their timers.
Example: p11924-late. The bad daemons are always built from master, so only the honest nodes' code differs.
Slow relays run the same version as the other nodes.
"""
import argparse, random
import yaml
LOG = ("*:WARNING,default:INFO,blockchain:INFO,txpool:INFO,net.p2p.msg:INFO,net.p2p.traffic:INFO,daemon.rpc:INFO,"
       "global:INFO,stacktrace:INFO,logging:INFO,msgwriter:INFO,verify:FATAL,serialization:FATAL,perf.*:FATAL")
p = argparse.ArgumentParser()
p.add_argument("arm")
p.add_argument("out")
p.add_argument("--nodes", type=int, default=125)
p.add_argument("--users", type=int, help="nodes with a wallet that sends txs (default: a fifth of the nodes)")
p.add_argument("--seed", type=int, default=12345)
p.add_argument("--bad", type=float, default=0.1)
p.add_argument("--rate", type=float, default=0.3, help="network-wide tx/s during the window")
p.add_argument("--window", type=int, default=30, help="minutes measured, from 5h")
p.add_argument("--short", action="store_true", help="for a ready-made chain (make-chain.py): no mining, txs from minute 15")
p.add_argument("--blocks", action="store_true", help="with --short: a block about every 2 minutes, for long windows")
p.add_argument("--reachable", type=float, default=0.15, help="share of users and relays that accept inbound")
p.add_argument("--fake-pow", action="store_true", help="no RandomX (fake-pow.patch): less memory; only when no block needs real proof of work")
p.add_argument("--fast-start", action="store_true", help="start relays 20 at a time, without RPC encryption (never for wallet nodes: their wallets would stall)")
a = p.parse_args()
good, _, badkind = a.arm.partition("-")
if good not in ("v1", "v2", "master", "p11924", "p11925", "both", "p11924fix", "bothfix", "p11924new", "p9295", "stemmaster", "stemp9295", "stemp9295exp", "stemp9295embargo", "stemp9295fluff", "stemp9295short", "mixed") \
        or badkind not in ("", "silent", "late", "slow", "miss20", "miss50", "spy") \
        or (badkind == "spy") > good.startswith("stem") \
        or (badkind == "slow" and good not in ("master", "p11924", "both", "p11924fix", "p11924new")) \
        or (badkind.startswith("miss") and good not in ("master", "p11924new")):
    p.error(f"unknown arm {a.arm}")
users = a.users or a.nodes // 5
interval = max(1, round(users / a.rate))
relays = a.nodes - users
r = [f"relay-{i:03d}" for i in range(1, relays + 1)]
nodes = [f"miner-{i:03d}" for i in range(1, 6)] + [f"user-{i:03d}" for i in range(1, users + 1)] + r
rng = random.Random(a.seed)
binary = {n: "monerod-v2" if good == "mixed" else f"monerod-{good}" for n in nodes}
if good == "mixed":
    binary.update({n: "monerod-v1" for n in rng.sample(nodes, len(nodes) // 2)})
if badkind == "spy":
    # Quiet-phase txs only go to nodes that accept incoming connections, so the share of spies is a share of those.
    # Miners and seed nodes always accept them.
    spies = rng.sample(r, round(a.bad * (a.reachable * (len(nodes) - 5) + 11)))
    binary.update({n: "monerod-spy" for n in spies})
elif badkind:
    odd = f"monerod-{badkind}{good}" if badkind.startswith(("slow", "miss")) else f"monerod-{badkind}"
    binary.update({n: odd for n in rng.sample(r, round(a.bad * len(nodes)))})
begin = 900 if a.short else 18000  # when wallets start sending
stagger = min(10, 300 / max(1, relays))  # short: every node is up within 6 minutes
agents = {}
for i, n in enumerate(nodes):
    d = {"daemon": binary[n]}
    if binary[n] == "monerod-spy":
        d["daemon_options"] = {"hide-my-port": False}  # monerosim keeps such a node reachable
    if not n.startswith("relay"):
        d.update(wallet="monero-wallet-rpc-v1", can_receive_distributions=True)
    if n.startswith("miner"):
        d.update(script="agents.autonomous_miner", start_time=f"{i}s", hashrate=20,
                 attributes={"daa_window": "0"} if a.blocks else {"stop_mining_at": "1" if a.short else "17400"})  # 4h50: no blocks while measuring
    elif n.startswith("user"):
        k = i - 5
        d.update(script="agents.regular_user", start_time=f"{60 + 5 * k if a.short else 2400 + 15 * k}s", transaction_interval=interval,
                 activity_start_time=begin + interval * k // users,
                 attributes={"tx_send_probability": "1.0", "min_transaction_amount": "0.05",
                             "max_transaction_amount": "0.3"})
    else:
        d.update(start_time=f"{int(60 + stagger * (i - 5 - users)) if a.short else 60 + 10 * (i - 5 - users)}s")
    agents[n] = d
# Without this monerosim adds six seeds on its stock (old relay) monerod. They have many peers and send whole transactions.
for i in range(6):
    seed = f"monerod-{('v1', 'v2')[i % 2] if good == 'mixed' else good}"
    agents[f"monero-seed-{i + 1:03d}"] = {"daemon": seed, "start_time": f"{i}s"}
if not a.short:
    agents["miner-distributor"] = {"script": "agents.miner_distributor", "wait_time": 4200, "md_n_recipients": 3, "md_out_per_tx": 5,
                               "md_output_amount": 0.5, "attributes": {"md_funding_cycle_interval": "60"}}
if a.fake_pow:
    for d in agents.values():
        if "daemon" in d:
            d["daemon_env"] = {"SIM_FAKE_POW": "1"}
if a.fast_start:
    starts = [agents[n]["start_time"] for n in r]
    for i, n in enumerate(r):
        agents[n].update(start_time=starts[i // 20 * 20], daemon_options=agents[n].get("daemon_options", {}) | {"rpc-ssl": "disabled"})
agents["simulation-monitor"] = {"script": "agents.simulation_monitor", "poll_interval": 300}
cfg = {"general": {"stop_time": f"{begin // 60 + a.window + (3 if a.short else 10)}m", "simulation_seed": a.seed, "bootstrap_end_time": "10m" if a.short else "4h",
        "enable_dns_server": True, "shadow_log_level": "warning", "progress": True, "runahead": "100ms",
        "process_threads": 2, "reachable_fraction": a.reachable, "native_preemption": True,
        "daemon_defaults": {"log-level": LOG, "max-log-file-size": 0, "db-sync-mode": "fastest", "no-zmq": True,
                            "non-interactive": True},
        "wallet_defaults": {"log-level": 0}},
       "network": {"path": "gml_processing/1200_nodes_caida_with_loops.gml", "peer_mode": "Dynamic"},
       "agents": agents}
if a.blocks:
    # The ready-made chain was mined in minutes, which would leave a high difficulty and slow miners.
    cfg["general"]["daemon_defaults"]["fixed-difficulty"] = 1
with open(a.out, "w") as f:
    yaml.safe_dump(cfg, f, sort_keys=False, width=1000)
bad = sum(b.startswith(("monerod-silent", "monerod-late", "monerod-slow", "monerod-miss", "monerod-spy")) for b in binary.values())
print(f"{a.out}: {len(nodes)} nodes, {users} users, {sum(b == 'monerod-v1' for b in binary.values())} v1, {bad} bad or slow")
