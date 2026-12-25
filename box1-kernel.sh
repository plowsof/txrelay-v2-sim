#!/bin/bash
# Run first, as root, on a fresh Ubuntu 22.04 VM. Installs a kernel with per-process KSM (6.4+), then reboots.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
# Vast writes unquoted SSH keys here; a package script sources the file and fails on them.
sed -i -E '/^((SSH_)?PUBLIC_KEY=|ssh-)/d' /etc/environment
K=/sys/kernel/mm/ksm
printf 'w %s/pages_to_scan - - - - 20000\nw %s/sleep_millisecs - - - - 20\nw %s/run - - - - 1\n' $K $K $K > /etc/tmpfiles.d/monerosim-ksm.conf
systemd-tmpfiles --create /etc/tmpfiles.d/monerosim-ksm.conf || true  # the stock VM kernel has no KSM
if printf '6.4\n%s\n' "$(uname -r)" | sort -VC; then echo "kernel $(uname -r) is new enough"; exit 0; fi
apt-get update -q
apt-get install -yq linux-generic-hwe-22.04 python3-yaml
# Boot with an initrd: the cloud image otherwise tries without one first.
rm -f /etc/default/grub.d/40-force-partuuid.cfg
update-grub
echo "rebooting from $(uname -r)"
reboot
