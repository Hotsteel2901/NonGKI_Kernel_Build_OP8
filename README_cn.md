# NonGKI_Kernel_Build_OP8 — Pure

基于 [JackA1ltman/NonGKI_Kernel_Build_2nd](https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd) 的构建模板，
为 **OnePlus 8 (instantnoodle, sm8250, 4.19.325-cip)** 的 **LineageOS 23.2 (Android 16)** 内核提供自动化编译。

**本分支（Pure）只产出"纯净内核"：不集成任何 root 实现**（无 KernelSU / BakaSU / SUSFS /
Magisk / Apatch 预置），用于你自己用 Apatch、Magisk 等工具事后修补。

> 需要开箱即用的 root？请用 `master`（BakaSU + SUSFS）、`KSU`（backslashxx 手写桥接）、
> `ReSuki_Luk` / `crdroid_Resuki`（对应 ROM 变体）。

## 集成内容

| 组件 | 说明 |
|---|---|
| Re:Kernel-X | v1.6 的 4.19 移植（内置驱动 `drivers/rekernel_x`），`CONFIG_REKERNEL_X=y` |
| DroidSpaces | Non-GKI 配置（PID/IPC/NET/USER ns、cgroup、veth/bridge/NAT 等）+ cgroup 前缀隐藏 |
| Baseband Guard | 分区写保护 LSM（上游 `setup.sh` 动态集成，`CONFIG_BBG=y`） |
| Hybrid Mount VFS | `fs/hybridmount`，4.19 built-in（keyring `"hm1"`），**默认开启** |
| NoMount VFS | `fs/nomount`，走上游 `kernel/setup.sh`（keyring `"NOMOUNT"`），默认关闭 |

VFS 两个后端**互斥**：它们劫持同一层 VFS 且 keyring 协议不兼容，同时开启会让元模块
握手失败甚至崩溃。构建开头有校验，开启多个直接 fail。

## 产物：HotSPatch2（不是 AnyKernel3）

Pure 分支的构建产物是 **HotSPatch2** 压缩包，用于在电脑上把新内核替换进你自己的
`boot.img`，而不是 recovery 刷机包。

解压后的结构：

```
kernel          编译好的内核（Image.gz-dtb / Image.gz / Image）
boot_patch.py   替换逻辑（纯 Python 标准库，无第三方依赖）
patch.sh        Linux / macOS 启动脚本
patch.bat       Windows 启动脚本
README.txt      包内使用说明
LICENSE         HHG 自由软件协议 v1.0（签署人: HHG）
```

使用步骤：

1. 解压到一个文件夹；
2. 把原机 `boot.img` 放进同一文件夹（建议就命名为 `boot.img`；目录里只有一个 `.img` 时也会自动识别）；
3. 执行 `./patch.sh`（Windows 双击 `patch.bat`）；
4. 生成 `boot-patched.img`；
5. 刷入：

```bash
adb reboot bootloader
fastboot flash boot boot-patched.img
fastboot reboot
```

细节与限制：

- 通用支持 Android boot header **v0 / v1 / v2 / v3 / v4**（Non-GKI 与 GKI 通用），自动识别 OS 版本与安全补丁日期，可选 `--dtb` 替换；
- 自动识别同目录官方 **Magisk / APatch APK**，交互菜单或 CLI 选择修补方式，严格执行 APK 内官方 `boot_patch.sh`（宿主不兼容时支持 ADB 机端官方修补或安全回退）；
- 内置自动时间戳备份（`backup/`）、错误内核拦截、原子写入与写入后自检；协议为 **HHG 自由软件协议 v1.0**（签署人: HHG）；
- 只替换 kernel 段，ramdisk / second / recovery_dtbo / dtb / cmdline / 地址字段原样保留，
  按原 `page_size` 重新对齐并重算 header 的 SHA1 id；
- 原镜像若带 AVB footer 会被剥离（改 kernel 后原签名必然失效）；
- 不会覆盖原始 `boot.img`（输出固定为 `boot-patched.img`）；
- 刷入前请确认 bootloader 已解锁，并保留原始 `boot.img` 以便 `fastboot flash boot boot.img` 回滚。

## 使用方法（编译）

1. Fork 本仓库，切到 `Pure` 分支；
2. **Settings → Actions → General → Workflow permissions** 选 `Read and write permissions`；
3. **Actions → Build Kernel → Run workflow**，按需勾选 VFS 后端（HybridMount / NoMount，二选一）；
4. 构建完成后在 **Artifacts** 下载 `*-HotSPatch2.zip`。

本地构建（非 Actions）需要 x86_64、内存 ≥ 8G；手机本体构建严禁 `-j8`。

## 关键配置（`build-oneplus-8-los23-a16.yml`）

| 变量 | 值 | 说明 |
|---|---|---|
| `KERNEL_SOURCE` / `KERNEL_BRANCH` | LineageOS `android_kernel_oneplus_sm8250` / `lineage-23.2` | 始终跟随最新 tip，不 pin |
| `DEFCONFIG_NAME` | `vendor/kona-perf_defconfig` | 另合并 `vendor/oplus.config`（`schgm-flash.c` 需要） |
| `PACK_METHOD` | `HotSPatch2` | 由 `pack-process` 组装工具包 |
| `KERNELSU_ENABLE` | `false` | 关掉 build-ready 里的 KSU 安装与 defconfig 写入 |
| `VFS_HYBRIDMOUNT` / `VFS_NOMOUNT` | `true` / `false` | 互斥，实际值来自 workflow 输入 |
| `BASEBAND_GUARD_ENABLE` | `true` | BBG LSM |
| `REKERNEL_ENABLE` / `DROIDSPACES_ENABLE` | `true` | 均可用开关关闭 |

## Release tag 机制（`build-release.yml`）

tag 格式 `<分支名>-v<版本>-<unix 时间戳>`，指向**本次实际编译的 commit**（由内核 job 的
`build_sha` outputs 逐层透传），只推当前这一个 tag。

> 不要为了绕过 GitHub 的 workflow 权限拒绝而在 `permissions:` 里写 `workflows: write`——
> 它不是合法作用域，写了会让整个工作流文件变成 `Invalid workflow file`。

## 与 root 分支的关系

| 分支 | root 实现 | 产物 |
|---|---|---|
| `master` | BakaSU（官方 inline hooks）+ SUSFS v2.4.0 | AnyKernel3 |
| `KSU` | backslashxx/KernelSU + **手写 SUSFS 桥接** | AnyKernel3 |
| `ReSuki_Luk` | BakaSU + NoMount（luk 树适配） | AnyKernel3 |
| `crdroid_Resuki` | BakaSU（crdroid 树，分 stage 构建） | AnyKernel3 |
| **`Pure`** | **无** | **HotSPatch2** |

## 已知限制

- 构建需要 x86_64 环境（GitHub Actions 默认 runner 即可）；
- dtb 由 `kona.dtb + kona-v2.dtb + kona-v2.1.dtb` 拼接为 `dtb.img`（与官方 DTB_SZ 一致），dtbo 不打包；
- Pure 不含 SUSFS，因此没有路径/挂载隐藏能力；需要隐藏请用 root 分支；
- 内核与 ROM 版本必须匹配（LineageOS 23.2 / Android 16）。

## 鸣谢

- [JackA1ltman/NonGKI_Kernel_Build_2nd](https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd) — 构建模板与 4.19 移植方法
- [Re:Kernel](https://github.com/myflavor/ReKernel-X) / [Droidspaces](https://github.com/ravindu644/Droidspaces-OSS) / [Baseband-guard](https://github.com/vc-teahouse/Baseband-guard)
- [Hybrid Mount](https://github.com/Hybrid-Mount/meta-hybrid_mount) / [NoMount](https://github.com/maxsteeel/nomount)

DroidSpaces v7.6.0 使用 Non-GKI 配置。需要在容器内使用 UFW 或 Fail2Ban 时，可将 Actions 仓库变量 `DROIDSPACES_FIREWALL` 设为 `true`，额外合并 `Patches/Droidspaces/firewall.config`。默认关闭。

## LZ4 1.10.0 + ARMv8 NEON 与 ZRAM 扩展算法

参考 [Numbersf/Action-Build](https://github.com/Numbersf/Action-Build) 的上游来源与实现，面向 OnePlus 8（Linux 4.19 NonGKI 内置 `CONFIG_ZRAM=y`）提供可选集成：

- **`lz4_update`**（默认 `true`）：通过 `Patches/ZRAM/apply_lz4_419.sh` 将 `lib/lz4/` 升级至 `Numbersf/lz4_oplus`（LZ4 1.10.0 + ARMv8 NEON），已修复 4.19 `lz4armv8.S` 的 `SYM_FUNC_*` 兼容宏与 Shadow Call Stack `x18` 寄存器踩踏问题（改用 `w6`/`x6`），同时覆盖 `crypto/lz4{,hc}.c` 与 `fs/incfs/data_mgmt.c`。
- **`zram_config`**（默认 `'1/lz4kd/8589934592'`，填 `0` 关闭）：通过 `Patches/ZRAM/apply_zram_algos_419.sh` 集成 `SukiSU-Nova/SukiSU_patch` 的 `lz4k` / `lz4kd` / `lz4k_oplus`，并启用全部 9 种 Linux 4.19 支持的算法：`lz4`、`lz4hc`、`lz4k`、`lz4kd`、`lz4k_oplus`、`zstd`、`842`、`deflate`、`lzo`（4.19 不含 `lzo-rle` 与 `zstdn`）。自动兼容 `luk` / `TropsPK` 的 `CONFIG_HYBRIDSWAP=y`（跳过互斥的 `CONFIG_ZRAM_WRITEBACK=y`）。
- **ZRAM 辅助模块（`zram-module/`）**：随构建产物打包 `ZRAM-Module-*.zip`（并在 Release 中自动上传），适配内置 `CONFIG_ZRAM=y`（不执行 `rmmod`/`insmod`），切换前先校验 `/sys/block/zram0/comp_algorithm` 防止失活，支持在管理器点击 Action 热重载；日志见 `/data/adb/zram_module.log`。

## Kali NetHunter 全量可选集成

全部 8 个分支现均提供可选工作流输入 **`nethunter`**（默认 `false`），开启后在完整保留各分支原有集成（BakaSU / FinaSU / KernelSU / SukiSU-Nova / Pure + SUSFS + HybridMount / NoMount + ReKernel-X + DroidSpaces + Baseband Guard + LZ4 1.10.0 NEON + ZRAM）的同时全量接入 Kali NetHunter：

- **默认关闭（`nethunter=false`）**：与原有构建完全一致，直接拉取各分支官方 LineageOS / crDroid / Luk / TropsPK 内核源编译。
- **开启（`nethunter=true`）**：
  - 内核侧（`Patches/NetHunter/`）：集成 QCA6390 内置 Wi-Fi 监控模式与原始帧注入（含 `VDEV START` 信道调谐）、外置无线（现代 `mac80211` `rtw88` 8812AU/8814AU/8821AU/8821CU/8822BU/8822CU/8723DU、`ath9k_htc`、`ath6kl_usb`、`carl9170`、`mt7601u`/`mt76x0u`/`mt76x2u`、`rt2800usb`、`rtl8187`、`rtl8xxxu`、`zd1211rw`）、蓝牙武器库（`btusb` 含 UB500 / `rfcomm` / `bnep` / `hidp` / `vhci`）、USB ConfigFS HID-4 / RNDIS / CD-ROM、CARsenal SocketCAN + 内建 `hlcan`、SDR（HackRF / Airspy / RTL28XXU）、NFS/CIFS/NTFS 与只读 EROFS `/vendor` 固件搜索路径扩展；补丁前后对 9 个 SUSFS/KSU 钩子核心文件执行 SHA-256 防篡改校验，编译后执行 `vmlinux` 14 组符号验证。
  - 用户态模块（`nethunter-module/`）：自动打包并随 Release 上传 **`NetHunter-Module-*.zip`**（含 `busybox_nh-1.38.0`、`hid-keyboard`、`screenres`、181 个官方外置硬件固件、Metamodule 安全安装、全局 Mount NS `bootkali-wrapper`、SELinux 放行规则及 `nh-wlan-mon` / `nh-usb-gadget` / `nh-bt-arsenal` / `nh-ksu-check`），兼容全部 Root 方案（BakaSU / FinaSU / SukiSU Nova / KernelSU / APatch / Magisk）。
