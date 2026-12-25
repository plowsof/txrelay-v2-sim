#!/bin/bash
# Builds monerosim and Shadow at the commits the tests use, without monerosim's own test simulation.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
git clone -q https://github.com/Fountain5405/monerosim "$HOME/monerosim"; cd "$HOME/monerosim"
git checkout -q 8cfc00ede0edcad75b6a7d0387cd15ef8bc63e33
git apply "$HERE/monerosim-stop-mining.patch" "$HERE/monerosim-ready-chain.patch"
# Changes to the installer only: files for any 64-bit PC, and stop before the test simulation.
cp setup.sh /tmp/setup.orig
sed -i -e 's/cmake -DCMAKE_BUILD_TYPE=Release -DUSE_DEVICE_TREZOR=OFF/& -DARCH=x86-64/' -e 's/^log_header "Step 10.*/exit 0/' setup.sh
grep -q 'ARCH=x86-64' setup.sh; grep -q '^exit 0' setup.sh
./setup.sh < <(yes)
cp /tmp/setup.orig setup.sh
# The timing file describes this machine, not the one that runs the tests.
rm -f "$HOME/.monerosim/calibration.json"
cp target/release/monerosim /tmp/m; rm -rf target sibling_repos; mkdir -p target/release; cp /tmp/m target/release/monerosim
"$HOME/.monerosim/bin/shadow" --version
