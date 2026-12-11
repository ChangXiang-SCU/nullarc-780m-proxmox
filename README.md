# nullarc on a Radeon 780M in a Proxmox macOS VM

**English** · [中文](README_zh.md)

How to run [nullarc](https://github.com/luuumi-dev/nullarc) (Metal for the AMD Radeon 780M on macOS) inside a macOS
VM on Proxmox VE, with the iGPU passed through, plus the scripts that make it repeatable and safe for the host.

Tested on a Minisforum N5 Air (Ryzen 7 255, Radeon 780M, 2 GiB UMA carve-out), Proxmox VE 9, macOS Tahoe 26.7.

## What works

| | |
|---|---|
| Metal compute | about 3.0 TFLOP/s (5 × 4M threads × 512 FMA), no GPU faults |
| WebGL in Safari | raymarching demo at 1280×720: 300 frames in about 0.31 s (about 960 fps) |
| Desktop | stays on the emulated display (CPU compositing); only apps use the 780M |

Until [luuumi-dev/nullarc#58](https://github.com/luuumi-dev/nullarc/pull/58) is merged, this needs
PhxBringup and mesboot built from that branch. With the v0.4.0-alpha release, the first Metal submission in a VM
hangs the GPU.

## Why a VM needs extra care

1. **Page tables.** nullarc keeps the GPU page tables of the user VMIDs in system memory. With the iGPU passed
   through, the GPU's page walker reports `MAPPING_ERROR | WALKER_ERROR` for them (fault status `0x008009bc`, VMID 8)
   even though every level of the tables is valid, while data pages in system memory map fine. Keeping the tables in
   the UMA carve-out, as Linux `amdgpu` does, fixes it. That is the PR above (details in
   [nullarc#40](https://github.com/luuumi-dev/nullarc/issues/40)).
2. **Physical addresses.** The PSP writes the TMR at a system physical address, past the IOMMU. v0.4.0-alpha's
   `bringup5.sh` had the reference machine's address hard-coded, which can take the whole host down. Upstream fixed
   it in `2d6597f`; `igpu-up.sh` here computes every address from what PhxBringup published and refuses to start
   if the layout looks wrong.
3. **No reset.** The 780M has no function-level reset. macOS must get it fresh from a host boot (not after Windows
   or Linux used it), and a hung GPU comes back only with a host reboot. The scripts below do the reboots for you.

## Requirements

- Proxmox VE with IOMMU enabled; a Phoenix or Hawk Point APU (780M, PCI `1002:1900` or `1002:15bf`).
- The iGPU and its HDMI audio bound to `vfio-pci` from host boot, so the host never initializes it:

  ```sh
  cat > /etc/modprobe.d/vfio-igpu.conf <<'EOF'
  options vfio-pci ids=1002:1900,1002:1640
  softdep amdgpu pre: vfio-pci
  softdep snd_hda_intel pre: vfio-pci
  EOF
  update-initramfs -u -k all && reboot
  ```

  (Add these IDs to an existing `ids=` line if you already pass other devices through.)
- A PCI resource mapping for the iGPU function (Datacenter → Resource Mappings → PCI), named `igpu-780m` in the
  scripts.
- The iGPU VBIOS, taken from the ACPI VFCT table: `python3 scripts/host/extract-vbios.py`, then copy
  `vbios_1002_1900.bin` to `/usr/share/kvm/`.
- A macOS Tahoe 26.x VM booting with OpenCore (q35, OVMF), keeping `vga: std` for the desktop. On AMD hosts macOS
  also needs `args: -cpu Skylake-Client-v4,vendor=GenuineIntel` and `options kvm ignore_msrs=Y` on the host.

## Setup

1. **Install nullarc in the VM, apps only.** Follow nullarc's
   [docs/INSTALL.md](https://github.com/luuumi-dev/nullarc/blob/main/docs/INSTALL.md) (PhxBringup in the EFI, the
   boot-args), but run the installer **without** `--windowserver`:

   ```sh
   sudo ./install.sh
   ```

2. **Turn off the automatic bring-up at boot**, so the GPU is only started by `igpu-up.sh`, which checks addresses
   first:

   ```sh
   sudo touch /Users/Shared/gpu/phxboot-off
   ```

3. **Build PhxBringup and mesboot from the PR branch** (Command Line Tools and
   [MacKernelSDK](https://github.com/acidanthera/MacKernelSDK) needed):

   ```sh
   git clone -b fix/vm-pagetables-in-carveout https://github.com/ChangXiang-SCU/nullarc.git nullarc-pr
   cd nullarc-pr/src/phxbringup && sh build.sh ~/src/MacKernelSDK
   sudo diskutil mount disk1s1                     # your EFI partition
   sudo rm -rf /Volumes/EFI/EFI/OC/Kexts/PhxBringup.kext
   sudo cp -R build/PhxBringup.kext /Volumes/EFI/EFI/OC/Kexts/
   cd ../../tools/phxctl
   clang -O2 -Wall -o mesboot mesboot.c -framework IOKit -framework CoreFoundation
   sudo cp mesboot /Users/Shared/gpu/phxctl/mesboot
   ```

   Keep a copy of the release's `PhxBringup.kext` and `mesboot` to go back. The tested combination is PhxBringup and
   mesboot from this branch with PhxAccel, the Metal plugin, Mesa and the firmware from the v0.4.0-alpha release.

4. **Copy the scripts.** `scripts/host/` to the Proxmox host (for example `/root/igpu-mac/`) and edit `igpu.conf`
   (VM IDs, mapping name, VBIOS file). `scripts/mac/` to `/Users/Shared/gpu/` in the VM.

## Use

On the host, give the iGPU to macOS (the host reboots), then start the VM:

```sh
cd /root/igpu-mac
nohup bash to-mac.sh > to-mac.log 2>&1 &
# after the reboot:
bash after-boot.sh
```

In macOS:

```sh
sudo bash /Users/Shared/gpu/igpu-up.sh
# wait about 60 s: PhxAccel keeps the Metal device hidden for a minute after the claim
osascript -l JavaScript /Users/Shared/gpu/metal-test.js
```

`ioreg -l | grep phx-ptvram` should print `= 1` (page tables in the carve-out). PhxBringup chooses this by itself
under a hypervisor; the boot-arg `phxptvram=1` or `phxptvram=0` forces it either way.

To give the iGPU back to the other VM (the host reboots again):

```sh
nohup bash back.sh > back.log 2>&1 &
```

## Files

| File | Where | What |
|---|---|---|
| `scripts/host/igpu.conf` | host | VM IDs, mapping name, VBIOS file, watchdog on/off |
| `scripts/host/extract-vbios.py` | host | writes the VBIOS images found in the ACPI VFCT table |
| `scripts/host/to-mac.sh` | host | stops the VMs, attaches the iGPU to macOS, disables autostart of the other iGPU users, reboots |
| `scripts/host/after-boot.sh` | host | arms the AMD FCH hardware watchdog (SP5100 TCO) and starts macOS |
| `scripts/host/wdpet.py` | host | keeps the watchdog fed; stopping it disarms the watchdog cleanly |
| `scripts/host/back.sh` | host | detaches the iGPU, restores autostart, disarms the watchdog, reboots |
| `scripts/mac/igpu-up.sh` | macOS | checks the layout and the page-table mode, brings the GPU up, enables Metal for apps |
| `scripts/mac/metal-test.js` | macOS | quick Metal compute check |

## Known limits

- Apps only: the desktop is composited on the CPU on the emulated display.
- No GPU reset. If the GPU hangs, reboot the host (`back.sh`, or `to-mac.sh` to try again). The hardware watchdog
  only covers a host that stops responding.
- The iGPU belongs to one VM at a time, and every switch reboots the host.
- In the WebGL raymarching demo, a region at the top renders white where the reference (an RX 6950 XT) shows a black
  sky. Everything else matches; it looks like a shader translation issue, not a VM one.

## Credits

[nullarc](https://github.com/luuumi-dev/nullarc) by luuumi-dev, built on the Linux `amdgpu` driver and Mesa RADV.
The scripts here are MIT-licensed; nullarc keeps its own licenses.
