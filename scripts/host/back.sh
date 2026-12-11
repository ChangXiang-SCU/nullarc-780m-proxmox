#!/bin/bash
# Take the iGPU back from macOS: stop the VM, detach the iGPU, let the VMs that autostarted before to-mac.sh do so
# again, disarm the watchdog, reboot the host (the iGPU has no reset, so the next owner needs it fresh as well).
# Run with nohup, e.g.: nohup bash back.sh > back.log 2>&1 &
set -u
. "$(dirname "$0")/igpu.conf"
STATE=/root/igpu-onboot.state
st(){ qm status "$1" | awk '{print $2}'; }
echo "== $(date '+%F %T') back start"
if [ "$(st "$MAC_VMID")" = running ]; then qm shutdown "$MAC_VMID" --timeout 120; fi
[ "$(st "$MAC_VMID")" = stopped ] || qm stop "$MAC_VMID"
qm set "$MAC_VMID" --delete hostpci0 >/dev/null
[ -f "$STATE" ] && while read -r v; do qm set "$v" --onboot 1 >/dev/null; done < "$STATE"
systemctl stop igpu-wdpet 2>/dev/null
echo "== $(date '+%F %T') rebooting the host"
sync; sleep 1; systemctl reboot
