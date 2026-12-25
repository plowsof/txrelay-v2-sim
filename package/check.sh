#!/bin/bash
# In a clean Ubuntu 22.04: is the package complete? Makes the ready-made chain and runs three small simulations with it.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); BIN=$HOME/.monerosim/bin
for f in "$BIN"/* "$HOME/monerosim/target/release/monerosim"; do ! ldd "$f" | grep "not found" || { echo "$f misses a library"; exit 1; }; done
n=$(ls "$BIN"/monerod-* | wc -l); [ "$(sha256sum "$BIN"/monerod-* | cut -d' ' -f1 | sort -u | wc -l)" = "$n" ] || { echo "two daemons are identical"; exit 1; }
echo "$n monerod versions, all different"
ulimit -n "$(ulimit -Hn)"; sysctl -qw vm.max_map_count=1048576 fs.inotify.max_user_instances=65536
[ -d "$HOME/ready/chain" ] || python3 "$HERE/make-chain.py" "$HOME/ready" "$BIN/monerod-v1" "$BIN/monero-wallet-rpc-v1" --users 50 --each 60
cd "$HERE"; mkdir -p configs; python3 gen.py p11924new-miss50 configs/check.yaml --nodes 14 --users 4 --short --window 6 --bad 0.2 --fake-pow --fast-start
export MONEROSIM_READY_CHAIN=$HOME/ready FROM_HOUR=0.2 SETTLE=30
JOBS=1 GAP=1 ./box3-run.sh check || true
python3 - <<'P' || { tail -40 "$HOME/results/check.log"; exit 1; }
import json, os
j = json.load(open(os.path.expanduser("~/results/check.json"))); print("small simulation:", j["nodes"], "nodes,", j["txs"], "txs,", j["txs_reaching_95pct"], "reached 95% of nodes")
assert j["txs"] >= 20 and j["txs_reaching_95pct"] >= 0.9 * j["txs"]
P

# The privacy test: is the quiet phase in the logs, and do the spies really swallow txs?
python3 privacy.py --test
small="--nodes 24 --users 8 --short --window 9 --reachable 0.5 --fake-pow --fast-start"
python3 gen.py stemp9295 configs/stemcheck.yaml $small
python3 gen.py stemmaster-spy configs/stemcheck-spy.yaml $small --bad 0.3
JOBS=2 GAP=60 ./box3-run.sh stemcheck stemcheck-spy || true
python3 - <<'P' || { tail -40 "$HOME"/results/stemcheck*.log; exit 1; }
import json, os
quiet, spy = (json.load(open(os.path.expanduser(f"~/results/stemcheck{x}.privacy.json"))) for x in ("", "-spy"))
print(json.dumps([quiet, spy], indent=1))
assert quiet["txs"] >= 40 and quiet["quiet_phase_nodes_mean"] > 1.5 and quiet["spies"]["quiet 20%"]["reached_a_spy_in_quiet_phase"] > 0
# A swallowed tx waits for a timer (about 39 s on master); others are public within a few seconds.
assert spy["spies"]["blocking"]["reached_a_spy_in_quiet_phase"] > 10 and spy["seconds_until_announced_if_swallowed"]["median"] > 15
assert quiet["seconds_until_announced"]["median"] < 10
P
