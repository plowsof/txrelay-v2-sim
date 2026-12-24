#!/bin/bash
# Run after the reboot. Builds monerosim at a fixed commit and the daemons, and runs the stock quickstart (setup.sh does that).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
V2=e392a944e55d5cc2e1c876bc10f2c442bc7ffcf8
BIN=$HOME/.monerosim/bin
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
[ -d "$HOME/monero" ] || git clone https://github.com/monero-project/monero "$HOME/monero"
cd "$HOME/monero"
MASTER=83d90c7cc
P11924=fe8ef144042bb1977c14d96eb8820222c9a8ac91
P11925=9e677039909b1849c495af3a338c4ad6c55ef4e4
git fetch -q origin "$P11924" "$P11925"
INL=src/cryptonote_protocol/cryptonote_protocol_handler.inl
# One build directory for all, so later builds recompile only what changed.
# ONLY="v1 late" builds just those. v1 is always needed: it gives the wallet.
build() { # name, commit, bad-peer mode (0 = none, 1 = silent, 2 = late, slow), extra commit whose diff from master is added, extra patch file
  [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]] || return 0
  BUILT="${BUILT:-} $BIN/monerod-$1"
  git checkout -qf "$2"
  git submodule update -q --init --recursive --force
  [ -z "${4:-}" ] || git diff "$MASTER" "$4" | git apply
  [ -z "${5:-}" ] || git apply "$HERE/$5"
  # The merge commit and older do not take the request logging patch.
  case $1 in v1|v2) ;; *) git apply "$HERE/instrument.patch" ;; esac
  if [ "$3" = slow ]; then
    git apply "$HERE/slow.patch"
    sed -i "1i #define SIM_TX_SLOW 7" $INL
  elif [ "$3" != 0 ]; then
    git apply "$HERE/withhold.patch"
    sed -i "1i #define SIM_TX_WITHHOLD $3" $INL
  fi
  cmake -S . -B build/sim -DCMAKE_BUILD_TYPE=Release -DUSE_DEVICE_TREZOR=OFF \
    -DCMAKE_DISABLE_FIND_PACKAGE_HIDAPI=TRUE > "$HOME/build-$1.log"
  local targets=daemon
  [ "$1" != v1 ] || targets="daemon wallet_rpc_server"
  make -C build/sim -j"$(nproc)" $targets >> "$HOME/build-$1.log" 2>&1 || { tail -30 "$HOME/build-$1.log"; exit 1; }
  install build/sim/bin/monerod "$BIN/monerod-$1"
  echo "monerod-$1: $("$BIN/monerod-$1" --version) sha256 $(sha256sum < "$BIN/monerod-$1" | cut -c1-16)"
}
build v1 "$V2^1" 0
install build/sim/bin/monero-wallet-rpc "$BIN/monero-wallet-rpc-v1"
build v2 "$V2" 0
build master "$MASTER" 0
build p11924 "$P11924" 0
build p11925 "$P11925" 0
build both "$P11924" 0 "$P11925"
build silent "$MASTER" 1
build late "$MASTER" 2
build slowmaster "$MASTER" slow
build slowp11924 "$P11924" slow
build slowboth "$P11924" slow "$P11925"
build p11924fix "$P11924" 0 "" count-silent-peers.patch
build bothfix "$P11924" 0 "$P11925" count-silent-peers.patch
build slowp11924fix "$P11924" slow "" count-silent-peers.patch
[ "$(sha256sum $BUILT | cut -d' ' -f1 | sort -u | wc -l)" = "$(wc -w <<< "$BUILT")" ] || { echo "two daemons are identical"; exit 1; }
echo BUILD_OK
