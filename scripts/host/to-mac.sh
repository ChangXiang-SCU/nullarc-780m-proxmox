#!/bin/bash
# Give the iGPU to the macOS VM. The iGPU has no function-level reset, so it must reach macOS fresh from a host boot:
# this script stops the macOS VM and the VMs that otherwise use the iGPU, keeps those from autostarting, attaches the
# iGPU to macOS and reboots the host. After the reboot run after-boot.sh.
# Run with nohup, e.g.: nohup bash to-mac.sh > to-mac.log 2>&1 &
set -u
. "$(dirname "$0")/igpu.conf"
STATE=/root/igpu-onboot.state
st(){ qm status "$1" | awk '{print $2}'; }
onboot(){ sed -n '1,/^\[/p' "/etc/pve/qemu-server/$1.conf" | sed -n 's/^onboot: //p'; }
echo "== $(date '+%F %T') to-mac start"
cp "/etc/pve/qemu-server/$MAC_VMID.conf" "/root/$MAC_VMID.conf.bak-$(date +%m%d%H%M)"
for v in $MAC_VMID $OTHER_VMS; do
    if [ "$(st "$v")" = running ]; then qm shutdown "$v" --timeout 180 & fi
done
wait
for v in $MAC_VMID $OTHER_VMS; do [ "$(st "$v")" = stopped ] || qm stop "$v"; done
: > "$STATE"
for v in $OTHER_VMS; do   # remember which ones autostarted, so back.sh restores exactly those
    if [ "$(onboot "$v")" = 1 ]; then echo "$v" >> "$STATE"; qm set "$v" --onboot 0 >/dev/null; fi
done
qm set "$MAC_VMID" --hostpci0 "mapping=$IGPU_MAPPING,pcie=1,romfile=$ROMFILE"
for v in $MAC_VMID $OTHER_VMS; do
    [ "$(st "$v")" = stopped ] || { echo "VM $v did not stop, not rebooting"; exit 1; }
done
echo "== $(date '+%F %T') rebooting the host"
sync; sleep 2; systemctl reboot
