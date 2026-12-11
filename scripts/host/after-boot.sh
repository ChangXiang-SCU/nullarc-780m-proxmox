#!/bin/bash
# After the reboot from to-mac.sh: arm the hardware watchdog (so a host hang reboots by itself), then start macOS.
set -u
. "$(dirname "$0")/igpu.conf"
if [ "$WATCHDOG" = 1 ]; then
    modprobe sp5100_tco; sleep 1
    WDT=""
    for w in /sys/class/watchdog/watchdog*; do
        grep -qi 'sp5100' "$w/identity" 2>/dev/null && WDT=/dev/$(basename "$w")
    done
    if [ -n "$WDT" ]; then
        systemctl reset-failed igpu-wdpet 2>/dev/null
        systemd-run --unit=igpu-wdpet --description="pet $WDT while macOS owns the iGPU" \
            python3 "$(realpath "$(dirname "$0")")/wdpet.py" "$WDT"
        sleep 2; echo "watchdog $WDT: $(systemctl is-active igpu-wdpet)"
    else
        echo "no SP5100 TCO watchdog found; continuing without one"
    fi
fi
qm start "$MAC_VMID" && echo "VM $MAC_VMID started; in macOS run: sudo bash /Users/Shared/gpu/igpu-up.sh"
