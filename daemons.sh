#!/bin/bash
# usage: [ONLY="v1 master"] [ARCH=x86-64] daemons.sh   Builds every monerod version the tests use into ~/.monerosim/bin.
# ARCH defaults to this machine's own CPU. x86-64 gives files that run on any 64-bit PC.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
V2=e392a944e55d5cc2e1c876bc10f2c442bc7ffcf8
BIN=$HOME/.monerosim/bin
mkdir -p "$BIN"
[ -d "$HOME/monero" ] || git clone https://github.com/monero-project/monero "$HOME/monero"
cd "$HOME/monero"
MASTER=83d90c7cc
P11924=fe8ef144042bb1977c14d96eb8820222c9a8ac91
P11924NEW=82307fff8121c1c87218b8e2a91b567b9f53cdd1
P11925=9e677039909b1849c495af3a338c4ad6c55ef4e4
git fetch -q origin "$P11924" "$P11924NEW" "$P11925"
INL=src/cryptonote_protocol/cryptonote_protocol_handler.inl
# One build directory for all, so later builds recompile only what changed.
# ONLY="v1 late" builds just those. v1 is always needed: it gives the wallet.
build() { # name, commit, bad-peer mode (0 = none, 1 = silent, 2 = late, slow, miss20, miss50, or stem or spy: see stem-log.patch), extra commit whose diff from master is added, extra patch files (FILE:PATH leaves out the changes to PATH)
  [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]] || return 0
  BUILT="${BUILT:-} $BIN/monerod-$1"
  git checkout -qf "$2"
  git submodule update -q --init --recursive --force
  [ -z "${4:-}" ] || git diff "$MASTER" "$4" | git apply
  for p in ${5:-}; do git apply --exclude="${p#*:}" "$HERE/${p%%:*}"; done
  # The merge commit and older do not take the request logging patch.
  case $1 in v1|v2) ;; *) git apply "$HERE/instrument.patch" "$HERE/fake-pow.patch" ;; esac
  if [[ "$3" =~ ^(slow|miss([0-9]+))$ ]]; then
    git apply "$HERE/slow.patch"
    sed -i "1i #define SIM_TX_SLOW 7\n#define SIM_TX_MISS ${BASH_REMATCH[2]:-0}" $INL
  elif [[ "$3" =~ ^(stem|spy)$ ]]; then
    git apply "$HERE/stem-log.patch"
    [ "$3" = stem ] || sed -i "1i #define SIM_TX_SPY" $INL
  elif [ "$3" != 0 ]; then
    git apply "$HERE/withhold.patch"
    sed -i "1i #define SIM_TX_WITHHOLD $3" $INL
  fi
  cmake -S . -B build/sim -DCMAKE_BUILD_TYPE=Release -DUSE_DEVICE_TREZOR=OFF -DARCH="${ARCH:-native}" \
    -DCMAKE_DISABLE_FIND_PACKAGE_HIDAPI=TRUE > "$HOME/build-$1.log"
  local targets=daemon
  [ "$1" != v1 ] || targets="daemon wallet_rpc_server"
  make -C build/sim -j"$(nproc)" $targets >> "$HOME/build-$1.log" 2>&1 || { tail -30 "$HOME/build-$1.log"; exit 1; }
  install build/sim/bin/monerod "$BIN/monerod-$1"
  echo "monerod-$1: $("$BIN/monerod-$1" --version) sha256 $(sha256sum < "$BIN/monerod-$1" | cut -c1-16)"
}
build v1 "$V2^1" 0
[[ " ${BUILT:-} " != *"/monerod-v1 "* ]] || install build/sim/bin/monero-wallet-rpc "$BIN/monero-wallet-rpc-v1"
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
build p11924new "$P11924NEW" 0
build slowp11924new "$P11924NEW" slow
build p9295 "$MASTER" 0 "" pr-9295.patch
build stemmaster "$MASTER" stem
build stemp9295 "$MASTER" stem "" pr-9295.patch
build stemp9295exp "$MASTER" stem "" "pr-9295.patch pr-9295-exponential.patch"
build stemp9295embargo "$MASTER" stem "" "pr-9295.patch pr-9295-exponential.patch:src/cryptonote_protocol/levin_notify.cpp"
build stemp9295fluff "$MASTER" stem "" "pr-9295.patch pr-9295-exponential.patch:src/cryptonote_core/tx_pool.cpp"
build stemp9295short "$MASTER" stem "" "pr-9295.patch pr-9295-exponential.patch pr-9295-short-embargo.patch"
build spy "$MASTER" spy
for m in miss20 miss50; do
  build ${m}master "$MASTER" $m
  build ${m}p11924new "$P11924NEW" $m
done
[ "$(sha256sum $BUILT | cut -d' ' -f1 | sort -u | wc -l)" = "$(wc -w <<< "$BUILT")" ] || { echo "two daemons are identical"; exit 1; }
