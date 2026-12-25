#!/bin/bash
# Run after the reboot. Builds monerosim at a fixed commit and the daemons, and runs the stock quickstart (setup.sh does that).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# The VM rewrites this file at boot with unquoted SSH keys, which break a package script that sources it.
# It can do so some time after boot, so keep watching while this script runs.
clean_env() { ! grep -qE '^((SSH_)?PUBLIC_KEY=|ssh-)' /etc/environment || sed -i -E '/^((SSH_)?PUBLIC_KEY=|ssh-)/d' /etc/environment; }
clean_env
while sleep 1; do clean_env; done &
trap "kill $!" EXIT
DEBIAN_FRONTEND=noninteractive dpkg --configure -a
cd "$HOME"
[ -d monerosim ] || git clone https://github.com/Fountain5405/monerosim
cd monerosim
git checkout -q 8cfc00ede0edcad75b6a7d0387cd15ef8bc63e33
git apply --check "$HERE/monerosim-stop-mining.patch" 2>/dev/null && git apply "$HERE/monerosim-stop-mining.patch"
grep -q stop_mining_at agents/autonomous_miner.py
git apply --check "$HERE/monerosim-ready-chain.patch" 2>/dev/null && git apply "$HERE/monerosim-ready-chain.patch"
grep -q MONEROSIM_READY_CHAIN src/orchestrator.rs
# Process substitution, not a pipe: pipefail would report the killed "yes" as a failure.
grep -q "Setup Complete" "$HOME/setup.log" 2>/dev/null \
  || ./setup.sh < <(yes) > "$HOME/setup.log" 2>&1 || { tail -30 "$HOME/setup.log"; exit 1; }
# Newer monerod builds Rust code; setup.sh installs cargo here.
. "$HOME/.cargo/env"
cargo --version
scripts/ksm_check.sh || true
"$HERE/daemons.sh"
echo BUILD_OK
