#!/bin/bash
# In a clean Ubuntu 22.04: is the package complete? Makes the ready-made chain and runs a small simulation with it.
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
