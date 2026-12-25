#!/bin/bash
# usage: install.sh [TAG or sha256:DIGEST]   Run after box1-kernel.sh, instead of box2-build.sh: downloads the prebuilt files.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# Vast writes unquoted SSH keys here; a package script sources the file and fails on them.
sed -i -E '/^((SSH_)?PUBLIC_KEY=|ssh-)/d' /etc/environment
"$HERE/deps.sh" run
"$HERE/fetch.py" "$@"
printf 'vm.max_map_count=1048576\nfs.inotify.max_user_instances=65536\n' > /etc/sysctl.d/90-monerosim.conf
sysctl -q -p /etc/sysctl.d/90-monerosim.conf
"$HOME/monerosim/scripts/ksm_check.sh" || true
echo INSTALL_OK
