#!/bin/bash
# Ubuntu 22.04 packages: "run" for running the simulations, "build" also for compiling them.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
P="ca-certificates curl git python3 python3-venv python3-yaml faketime procps iproute2 util-linux kmod xz-utils zstd
  libglib2.0-0 libunbound8 libsodium23 libzmq5 libunwind8 libreadline8 libssl3 libexpat1 libusb-1.0-0 libhidapi-libusb0 libudev1 libprotobuf23
  $(for b in chrono date-time filesystem locale program-options regex serialization thread; do echo "libboost-$b"1.74.0; done)"
[ "${1:-run}" = run ] || P="$P sudo build-essential cmake pkg-config ccache clang libclang-dev findutils xxd netbase libglib2.0-dev
  libssl-dev libzmq3-dev libunbound-dev libsodium-dev libunwind8-dev liblzma-dev libreadline-dev libexpat1-dev libpgm-dev qttools5-dev-tools
  libhidapi-dev libusb-1.0-0-dev libprotobuf-dev protobuf-compiler libudev-dev
  $(for b in chrono date-time filesystem locale program-options regex serialization system thread; do echo "libboost-$b-dev"; done)"
apt-get update -q && apt-get install -yq --no-install-recommends $P
