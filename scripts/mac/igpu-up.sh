#!/bin/bash
# Bring the passed-through 780M up inside the macOS VM and hand it to Metal (apps only; the desktop stays on the
# emulated display). Run as root after every VM start: sudo bash igpu-up.sh
#
# The same sequence as nullarc's tools/phxctl/bringup5.sh + mesboot, without its reboot timer, with every address
# taken from what PhxBringup published for this machine (phx-fb-phys / -mc-base / -size). Expects a nullarc install
# in /Users/Shared/gpu (fw/, phxctl/phxctl, phxctl/mesboot).
#
# Safety checks before anything touches the GPU:
#   - the carve-out layout is present and sane (the PSP writes the TMR at a system physical address, past the IOMMU);
#   - PhxBringup puts user page tables in the carve-out (phx-ptvram = 1). Without that, the first Metal submission
#     faults in a VM and the GPU stays hung until the host reboots. FORCE=1 skips this check.
set -u
cd /Users/Shared/gpu || exit 1
P(){ ./phxctl/phxctl "$@"; }
M(){ env HOME=/Users/Shared ./phxctl/mesboot "$@" 2>&1 | tail -8; }
L(){ P loadfw "$@" 2>&1 | grep -oE 'fwtype [0-9]+ .*status 0x[0-9a-f]+'; }
prop(){ ioreg -r -c PhxBringup -l -w0 | sed -n 's/.*"'"$1"'" = \([0-9][0-9]*\)$/\1/p' | head -1; }
echo "== $(date '+%T') up start"

FB_PHYS=$(prop phx-fb-phys); FB_MC=$(prop phx-fb-mc-base); FB_SIZE=$(prop phx-fb-size); PTV=$(prop phx-ptvram)
if [ -z "$FB_PHYS" ] || [ -z "$FB_MC" ] || [ -z "$FB_SIZE" ]; then echo "ABORT: PhxBringup is not loaded or published no layout"; exit 1; fi
if (( FB_PHYS == 0 || FB_MC == 0 || (FB_PHYS & 0xffffff) || (FB_MC & 0xffffff) || FB_SIZE < 0x10000000 )); then
    printf 'ABORT: unusable carve-out: phys 0x%X mc 0x%X size 0x%X\n' "$FB_PHYS" "$FB_MC" "$FB_SIZE"; exit 1
fi
if [ "${PTV:-0}" != 1 ] && [ "${FORCE:-0}" != 1 ]; then
    echo "ABORT: phx-ptvram is '${PTV:-missing}': this PhxBringup keeps page tables in system memory, which hangs the GPU"
    echo "       in a VM. Install a PhxBringup with carve-out page tables (see README), or run with FORCE=1."
    exit 1
fi
TOC_MC=$((FB_MC + 0x4000000)); TMR_MC=$((FB_MC + 0x8000000)); TMR_PHYS=$((FB_PHYS + 0x8000000))
printf 'carve-out phys 0x%X mc 0x%X size %d MiB; TMR at phys 0x%X; ptvram %s\n' \
    "$FB_PHYS" "$FB_MC" $((FB_SIZE >> 20)) "$TMR_PHYS" "${PTV:-0}"

echo "S1 psp status:"; P psp status | tail -1
echo "S2:"; P psp destroy | tail -1; P psp create 0x1100000 | tail -1
echo "S3 toc:"; P stage ./fw/psp_13_0_4_toc.bin 256 2304 0x0 | tail -1
P raw 0x20 $((TOC_MC & 0xffffffff)) $((TOC_MC >> 32)) 0x900 0 0 0 | tail -1
echo "S4 tmr:"; P raw 0x5 $((TMR_MC & 0xffffffff)) $((TMR_MC >> 32)) 0x4000000 0x2 \
    $((TMR_PHYS & 0xffffffff)) $((TMR_PHYS >> 32)) | tail -1
echo "S5 fw:"
L ./fw/gc_11_0_1_pfp.bin 256 263168 2 0x000000
L ./fw/gc_11_0_1_me.bin  256 263168 1 0x100000
L ./fw/gc_11_0_1_mec.bin 256 267008 4 0x200000
L ./fw/sdma_6_0_1.bin    256 17408 71 0x380000
L ./fw/sdma_6_0_1.bin    17664 16896 72 0x3C0000
L ./fw/gc_11_0_1_mes_2.bin 256 135648 33 0x400000
L ./fw/gc_11_0_1_mes_2.bin 135904 131072 34 0x440000
L ./fw/gc_11_0_1_mes1.bin 256 104272 81 0x480000
L ./fw/gc_11_0_1_mes1.bin 104528 131072 82 0x4C0000
L ./fw/gc_11_0_1_imu.bin 256 66048 68 0x500000
L ./fw/gc_11_0_1_imu.bin 66304 66048 69 0x600000
L ./fw/gc_11_0_1_rlc.bin 25344 2560 20 0x700000
L ./fw/gc_11_0_1_rlc.bin 27904 21104 21 0x720000
L ./fw/gc_11_0_1_rlc.bin 49008 66048 26 0x800000
L ./fw/gc_11_0_1_rlc.bin 115056 33280 48 0x840000
L ./fw/gc_11_0_1_rlc.bin 148336 8704 25 0x880000
L ./fw/gc_11_0_1_rlc.bin 256 25088  8 0x300000
echo "S6 autoload:"; P autoload | tail -1
echo "S7 smu:"; P smu 0x3 0 | tail -1; P smu 0x2 0 | tail -1; P smu 0x16 1 | tail -1
sleep 2; P gc | head -8
echo "F1:"; P wreg 0xDE0 1 | tail -1; P wreg 0xA802 0 | tail -1; P wreg 0xA803 0x01000000 | tail -1
echo "F2 gart:"; M gart
echo "F3 mes:"; M mes
echo "F4 kiqsched:"; env HOME=/Users/Shared MESBOOT_MC=1 MESBOOT_CS=1 ADOPT=1 MESBOOT_GFX=1 ADOPT_GFX=1 \
    ./phxctl/mesboot kiqsched 2>&1 | tail -12
echo "F5 claim:"; M claim
sysctl -w debug.phxbos_flush=0 >/dev/null 2>&1
# Metal for every app except a few background daemons (the installer's default list allows only its test tools)
A=/Library/GPUBundles/nvmtl-allow.txt
if ! grep -qx '\*' "$A" 2>/dev/null; then
    [ -f "$A" ] && cp "$A" "$A.orig"
    printf '# Metal for apps on the 780M; WindowServer stays on the emulated display\n-mediaanalysisd\n-photoanalysisd\n-Spotlight\n*\n' > "$A"
fi
ioreg -rc NMXAccel -d0 | grep -m1 -o NMXAccel || echo "no NMXAccel"
echo "== $(date '+%T') up done. Apps see the Metal device about 60 s after the claim."
