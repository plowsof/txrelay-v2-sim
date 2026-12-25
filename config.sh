#!/bin/bash
# usage: config.sh NAME...   Writes configs/NAME.yaml with gen.py. The name says it all: VERSION[-PEERS][-seedN][-LENGTH]
# VERSION is a monerod version from daemons.sh; PEERS is silent, late, slow, miss20, miss50 or spy (10% of nodes; see gen.py).
# LENGTH: short = 25 minutes of txs, 2h = two hours, 1k = 1,000 nodes for 25 minutes, all from a ready-made chain.
#         1k also turns off RandomX and starts relays in groups, to save memory. The silent 1k runs of 24 December did not.
#         privacy = short, for privacy.py: 50 senders, and 40% of the nodes accept incoming connections.
#         none or 125 = starts from an empty chain, 5 hours before the first tx.
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p configs
for name in "$@"; do
  arm=$name; args="--window 30"
  case $name in
    trial-short)   arm=p11924fix-silent;  args="--short --nodes 24 --users 6 --window 6" ;;
    trial-blocks)  arm=p11924fix-silent;  args="--short --blocks --nodes 24 --users 6 --window 15" ;;
    trial-miss)    arm=p11924new-miss50;  args="--short --nodes 60 --users 25 --window 6" ;;
    fakepow-trial) arm=p11924new-silent;  args="--short --window 25 --fake-pow --fast-start" ;;
    *-short) arm=${name%-short}; args="--short --window 25" ;;
    *-privacy) arm=${name%-privacy}; args="--short --users 50 --window 25 --reachable 0.4 --fake-pow --fast-start" ;;
    *-2h)    arm=${name%-2h};    args="--short --blocks --window 120" ;;
    *-1k)    arm=${name%-1k};    args="--short --nodes 989 --users 50 --window 25 --fake-pow --fast-start" ;;
    *-125)   arm=${name%-125} ;;
    *-seed*) args="--window 12" ;;
  esac
  if [[ $arm =~ ^(.*)-seed([0-9]+)$ ]]; then arm=${BASH_REMATCH[1]}; args="$args --seed $((12345 + BASH_REMATCH[2]))"; fi
  python3 gen.py "$arm" "configs/$name.yaml" $args
done
