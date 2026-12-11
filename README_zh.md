# 在 Proxmox 的 macOS 虚拟机里用 Radeon 780M 跑 nullarc

[English](README.md) · **中文**

把 780M 核显直通给 Proxmox VE 上的 macOS 虚拟机，用 [nullarc](https://github.com/luuumi-dev/nullarc)（让 macOS
在 780M 上跑 Metal 的驱动）给应用加速。这里有完整步骤，以及让过程可重复、不伤宿主机的脚本。

测试机器：铭凡 N5 Air（Ryzen 7 255，Radeon 780M，显存划区 2 GiB），Proxmox VE 9，macOS Tahoe 26.7。

## 能做到什么

| | |
|---|---|
| Metal 计算 | 约 3.0 TFLOP/s（5 次 × 400 万线程 × 512 次乘加），没有 GPU 错误 |
| Safari 里的 WebGL | 光线步进演示 1280×720：300 帧约 0.31 秒（约 960 帧/秒） |
| 桌面 | 仍在虚拟显卡上，由 CPU 合成；只有应用用 780M |

在 [luuumi-dev/nullarc#58](https://github.com/luuumi-dev/nullarc/pull/58) 合并之前，PhxBringup 和 mesboot
要用那个分支编译。用 v0.4.0-alpha 发行版的话，虚拟机里第一次提交 Metal 任务就会把 GPU 卡死。

## 为什么虚拟机里要多做几步

1. **页表位置。** nullarc 把应用（VMID 8 起）的 GPU 页表放在系统内存里。核显直通后，GPU 的页表遍历器对这些页表报
   `MAPPING_ERROR | WALKER_ERROR`（错误状态 `0x008009bc`，VMID 8），可每一级页表其实都是对的；数据页放在系统内存里
   则没问题。把页表改放进显存划区（Linux `amdgpu` 也是这么放的）就好了。这就是上面那个 PR，过程见
   [nullarc#40](https://github.com/luuumi-dev/nullarc/issues/40)。
2. **物理地址。** PSP 写 TMR 用的是系统物理地址，不经过 IOMMU。v0.4.0-alpha 的 `bringup5.sh` 写死了作者机器的地址，
   在别的机器上可能直接把宿主机带死。上游已在 `2d6597f` 修掉；这里的 `igpu-up.sh` 所有地址都从 PhxBringup 公布的值
   计算，布局不对就不启动。
3. **没有复位。** 780M 没有 FLR（功能级复位）。macOS 必须拿到宿主机开机后没人用过的核显（不能是 Windows 或 Linux
   用过的），GPU 一旦卡死只能重启宿主机。下面的脚本会替你做这些重启。

## 需要准备

- 开了 IOMMU 的 Proxmox VE；Phoenix 或 Hawk Point 处理器（780M，PCI `1002:1900` 或 `1002:15bf`）。
- 核显和它的 HDMI 音频从开机起就交给 `vfio-pci`，宿主机不去初始化它：

  ```sh
  cat > /etc/modprobe.d/vfio-igpu.conf <<'EOF'
  options vfio-pci ids=1002:1900,1002:1640
  softdep amdgpu pre: vfio-pci
  softdep snd_hda_intel pre: vfio-pci
  EOF
  update-initramfs -u -k all && reboot
  ```

  （已经有别的直通设备的话，把这两个 ID 加进原来那行 `ids=`。）
- 给核显建一个 PCI 资源映射（Datacenter → Resource Mappings → PCI），脚本里叫 `igpu-780m`。
- 从 ACPI 的 VFCT 表取出核显 VBIOS：`python3 scripts/host/extract-vbios.py`，把 `vbios_1002_1900.bin` 拷到
  `/usr/share/kvm/`。
- 一台用 OpenCore 启动的 macOS Tahoe 26.x 虚拟机（q35、OVMF），桌面继续用 `vga: std`。AMD 宿主机上 macOS 还需要
  `args: -cpu Skylake-Client-v4,vendor=GenuineIntel`，宿主机设 `options kvm ignore_msrs=Y`。

## 安装

1. **在虚拟机里装 nullarc，只给应用用。** 按 nullarc 的
   [docs/INSTALL.md](https://github.com/luuumi-dev/nullarc/blob/main/docs/INSTALL.md) 来（EFI 里放 PhxBringup、加
   启动参数），但安装器**不要**加 `--windowserver`：

   ```sh
   sudo ./install.sh
   ```

2. **关掉开机自动拉起**，让 GPU 只由会先检查地址的 `igpu-up.sh` 启动：

   ```sh
   sudo touch /Users/Shared/gpu/phxboot-off
   ```

3. **用 PR 分支编译 PhxBringup 和 mesboot**（需要 Command Line Tools 和
   [MacKernelSDK](https://github.com/acidanthera/MacKernelSDK)）：

   ```sh
   git clone -b fix/vm-pagetables-in-carveout https://github.com/ChangXiang-SCU/nullarc.git nullarc-pr
   cd nullarc-pr/src/phxbringup && sh build.sh ~/src/MacKernelSDK
   sudo diskutil mount disk1s1                     # 换成你的 EFI 分区
   sudo rm -rf /Volumes/EFI/EFI/OC/Kexts/PhxBringup.kext
   sudo cp -R build/PhxBringup.kext /Volumes/EFI/EFI/OC/Kexts/
   cd ../../tools/phxctl
   clang -O2 -Wall -o mesboot mesboot.c -framework IOKit -framework CoreFoundation
   sudo cp mesboot /Users/Shared/gpu/phxctl/mesboot
   ```

   发行版原来的 `PhxBringup.kext` 和 `mesboot` 先留一份，方便退回。测过的组合是：PhxBringup 和 mesboot 用这个分支，
   PhxAccel、Metal 插件、Mesa 和固件用 v0.4.0-alpha 发行版。

4. **放脚本。** `scripts/host/` 放到 Proxmox 宿主机（比如 `/root/igpu-mac/`），改好 `igpu.conf`（虚拟机编号、映射名、
   VBIOS 文件名）；`scripts/mac/` 放到虚拟机的 `/Users/Shared/gpu/`。

## 使用

在宿主机上把核显交给 macOS（宿主机会重启），然后开虚拟机：

```sh
cd /root/igpu-mac
nohup bash to-mac.sh > to-mac.log 2>&1 &
# 重启之后：
bash after-boot.sh
```

在 macOS 里：

```sh
sudo bash /Users/Shared/gpu/igpu-up.sh
# 等约 60 秒：拉起后 PhxAccel 会把 Metal 设备藏一分钟
osascript -l JavaScript /Users/Shared/gpu/metal-test.js
```

`ioreg -l | grep phx-ptvram` 应该显示 `= 1`（页表在显存划区里）。PhxBringup 在虚拟机里会自动这么选；启动参数
`phxptvram=1` 或 `phxptvram=0` 可以强制指定。

把核显还给另一台虚拟机（宿主机会再重启一次）：

```sh
nohup bash back.sh > back.log 2>&1 &
```

## 文件

| 文件 | 放哪 | 作用 |
|---|---|---|
| `scripts/host/igpu.conf` | 宿主机 | 虚拟机编号、映射名、VBIOS 文件、看门狗开关 |
| `scripts/host/extract-vbios.py` | 宿主机 | 导出 ACPI VFCT 表里的 VBIOS |
| `scripts/host/to-mac.sh` | 宿主机 | 关虚拟机，核显挂给 macOS，关掉其他核显使用者的自启，重启 |
| `scripts/host/after-boot.sh` | 宿主机 | 打开 AMD 芯片组硬件看门狗（SP5100 TCO），启动 macOS |
| `scripts/host/wdpet.py` | 宿主机 | 定时喂看门狗；停掉它会正常解除看门狗 |
| `scripts/host/back.sh` | 宿主机 | 摘掉核显，恢复自启，解除看门狗，重启 |
| `scripts/mac/igpu-up.sh` | macOS | 检查布局和页表模式，拉起 GPU，给应用开 Metal |
| `scripts/mac/metal-test.js` | macOS | 快速测 Metal 计算 |

## 已知限制

- 只给应用加速：桌面仍在虚拟显卡上由 CPU 合成。
- 没有 GPU 复位。GPU 卡死就重启宿主机（跑 `back.sh`，或者 `to-mac.sh` 重来）。硬件看门狗只管宿主机整机没响应的情况。
- 核显同一时间只能给一台虚拟机，每次切换都要重启宿主机。
- WebGL 光线步进演示顶部有一块白色区域，参考（RX 6950 XT）那里是黑色天空。其余画面一致，看起来是着色器翻译的问题，
  与虚拟机无关。

## 致谢

[nullarc](https://github.com/luuumi-dev/nullarc) 由 luuumi-dev 开发，基于 Linux `amdgpu` 驱动和 Mesa RADV。这里的脚本
用 MIT 许可；nullarc 沿用它自己的许可。
