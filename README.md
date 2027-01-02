# NonGKI_Kernel_Build_OP8 — Pure

Automated kernel build for **OnePlus 8 (instantnoodle, sm8250, 4.19.325-cip)** with
**LineageOS 24.0 (Android 17)**, formatted after
[JackA1ltman/NonGKI_Kernel_Build_2nd](https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd).
Chinese docs: [README_cn.md](README_cn.md)

**This branch (`Pure`) ships a clean kernel with no root implementation** — no KernelSU /
BakaSU / SUSFS / Magisk / Apatch baked in. Patch it afterwards with Apatch, Magisk, or
whatever you prefer.

> Want root out of the box? Use `master` (BakaSU + SUSFS), `KSU` (backslashxx with a
> hand-written SUSFS bridge), or `ReSuki_Luk` / `crdroid_Resuki` for those ROM trees.

## Integrations

| Component | Note |
|---|---|
| Re:Kernel-X | v1.6 4.19 port (in-tree `drivers/rekernel_x`), `CONFIG_REKERNEL_X=y` |
| DroidSpaces | non-GKI config (PID/IPC/NET/USER ns, cgroup, veth/bridge/NAT) + cgroup prefix hide |
| Baseband Guard | partition write-protection LSM (upstream `setup.sh`, `CONFIG_BBG=y`) |
| Hybrid Mount VFS | `fs/hybridmount`, built-in 4.19 (keyring `"hm1"`), **on by default** |
| NoMount VFS | `fs/nomount` via upstream `kernel/setup.sh` (keyring `"NOMOUNT"`), off by default |

The two VFS backends are **mutually exclusive**: they hijack the same VFS layer with
incompatible keyring protocols. The build validates this up front and fails if both are on.

## Artifact: HotSPatch2 (not AnyKernel3)

`Pure` produces a **HotSPatch2** archive that replaces the kernel inside *your* `boot.img`
on a PC — it is not a recovery flashable zip.

Layout after extraction:

```
kernel          compiled kernel (Image.gz-dtb / Image.gz / Image)
boot_patch.py   replacement logic (stdlib only, no third-party deps)
patch.sh        Linux / macOS launcher
patch.bat       Windows launcher
README.txt      in-package instructions
```

Usage:

1. Extract the archive to a folder;
2. Put your stock `boot.img` in the same folder (name it `boot.img`, or leave a single
   `.img` in the folder — it is auto-detected);
3. Run `./patch.sh` (double-click `patch.bat` on Windows);
4. A `boot-patched.img` is produced;
5. Flash it:

```bash
adb reboot bootloader
fastboot flash boot boot-patched.img
fastboot reboot
```

Details and limits:

- Supports Android boot header **v0 / v1 / v2** (OP8 is v2). v3 / v4 (GKI) fails with a
  clear error instead of producing a broken image;
- Only the kernel segment is replaced: ramdisk / second / recovery_dtbo / dtb / cmdline /
  address fields are preserved, everything is re-aligned to the original `page_size` and the
  header SHA1 id is recomputed;
- An existing AVB footer is stripped (the old signature cannot survive a kernel change);
- The original `boot.img` is never overwritten (`boot-patched.img` is always the output);
- Unlock the bootloader first and keep the original image for
  `fastboot flash boot boot.img` rollback.

## Building

1. Fork this repo and check out `Pure`;
2. **Settings → Actions → General → Workflow permissions** → `Read and write permissions`;
3. **Actions → Build Kernel → Run workflow**, pick one VFS backend (HybridMount / NoMount);
4. Download `*-HotSPatch2.zip` from the run artifacts.

Local builds need x86_64 and ≥ 8 GB RAM; never `-j8` when building on the phone itself.

## Key knobs (`build-oneplus-8-los23-a16.yml`)

| Variable | Value | Note |
|---|---|---|
| `KERNEL_SOURCE` / `KERNEL_BRANCH` | LineageOS `android_kernel_oneplus_sm8250` / `lineage-24.0` | always tracks the latest tip |
| `DEFCONFIG_NAME` | `vendor/kona-perf_defconfig` | merged with `vendor/oplus.config` (`schgm-flash.c` needs it) |
| `PACK_METHOD` | `HotSPatch2` | assembled by `pack-process` |
| `KERNELSU_ENABLE` | `false` | disables the KSU install and defconfig writes in `build-ready` |
| `VFS_HYBRIDMOUNT` / `VFS_NOMOUNT` | `true` / `false` | exclusive, driven by workflow inputs |
| `BASEBAND_GUARD_ENABLE` | `true` | BBG LSM |
| `REKERNEL_ENABLE` / `DROIDSPACES_ENABLE` | `true` | both switchable |

## Release tags (`build-release.yml`)

Tags are `<branch>-v<version>-<unix-ts>` and point at the commit that was actually built
(forwarded through the kernel job's `build_sha` output); only that one tag is pushed.

> Do not add `workflows: write` to `permissions:` to dodge GitHub's workflow permission
> error — it is not a valid scope and turns the whole workflow file into
> `Invalid workflow file`.

## Branch map

| Branch | Root | Artifact |
|---|---|---|
| `master` | BakaSU (official inline hooks) + SUSFS v2.4.0 | AnyKernel3 |
| `KSU` | backslashxx/KernelSU + **hand-written SUSFS bridge** | AnyKernel3 |
| `ReSuki_Luk` | BakaSU + NoMount (luk tree) | AnyKernel3 |
| `crdroid_Resuki` | BakaSU (crdroid tree, staged builds) | AnyKernel3 |
| **`Pure`** | **none** | **HotSPatch2** |

## Known limits

- Build host must be x86_64 (GitHub-hosted runners are fine);
- `dtb.img` is `kona.dtb + kona-v2.dtb + kona-v2.1.dtb` (matches the official DTB_SZ); dtbo is not packaged;
- No SUSFS on `Pure`, so no path/mount hiding — use a root branch if you need that;
- Kernel and ROM versions must match (LineageOS 24.0 / Android 16).

## Credits

- [JackA1ltman/NonGKI_Kernel_Build_2nd](https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd) — build template and 4.19 porting method
- [Re:Kernel](https://github.com/myflavor/ReKernel-X) / [Droidspaces](https://github.com/ravindu644/Droidspaces-OSS) / [Baseband-guard](https://github.com/vc-teahouse/Baseband-guard)
- [Hybrid Mount](https://github.com/Hybrid-Mount/meta-hybrid_mount) / [NoMount](https://github.com/maxsteeel/nomount)

DroidSpaces v7.6.0 uses the non-GKI configuration. For UFW or Fail2Ban inside containers, set the Actions repository variable `DROIDSPACES_FIREWALL` to `true` to merge `Patches/Droidspaces/firewall.config`. This option is off by default.

## LZ4 1.10.0 + ARMv8 NEON & Extra ZRAM Algorithms

Adapted from [Numbersf/Action-Build](https://github.com/Numbersf/Action-Build) for OnePlus 8 (Linux 4.19 NonGKI with built-in `CONFIG_ZRAM=y`):

- **`lz4_update`** (default `true`): runs `Patches/ZRAM/apply_lz4_419.sh` to upgrade `lib/lz4/` from `Numbersf/lz4_oplus` (LZ4 1.10.0 + ARMv8 NEON), fixing Linux 4.19 `SYM_FUNC_*` linkage macros and unconditional `w6`/`x6` usage in `lz4armv8.S` to preserve Shadow Call Stack register `x18`, plus NEON branches in `crypto/lz4{,hc}.c` and `fs/incfs/data_mgmt.c`.
- **`zram_config`** (default `'1/lz4kd/8589934592'`, set `0` to disable): runs `Patches/ZRAM/apply_zram_algos_419.sh` to add `lz4k`, `lz4kd`, and `lz4k_oplus` from `SukiSU-Nova/SukiSU_patch` alongside `lz4`, `lz4hc`, `zstd`, `842`, `deflate`, and `lzo` (Linux 4.19 does not have `lzo-rle` or `zstdn`). Automatically skips `CONFIG_ZRAM_WRITEBACK=y` when `CONFIG_HYBRIDSWAP=y` is enabled (`luk` / `TropsPK`).
- **ZRAM Auxiliary Module (`zram-module/`)**: packaged as `ZRAM-Module-*.zip` (and attached to Releases). Safe for built-in `CONFIG_ZRAM=y` (no `rmmod`/`insmod`), validates target algorithm before `swapoff`, supports manager Action hot-reload, and logs to `/data/adb/zram_module.log`.

## Optional Kali NetHunter Integration

All 8 branches expose an optional workflow input **`nethunter`** (default `false`), preserving 100% of existing branch integrations (BakaSU / FinaSU / KernelSU / SukiSU-Nova / Pure + SUSFS + HybridMount / NoMount + ReKernel-X + DroidSpaces + Baseband Guard + LZ4 1.10.0 NEON + ZRAM):

- **Default (`nethunter=false`)**: Identical to stock workflow behavior — builds directly from each branch's official LineageOS / crDroid / Luk / TropsPK kernel source with zero NetHunter patches.
- **Enabled (`nethunter=true`)**:
  - **Kernel stack (`Patches/NetHunter/`)**: Integrates QCA6390 internal Wi-Fi monitor mode + raw frame injection (`VDEV START` channel fix), external USB Wi-Fi (`rtw88` 8812AU/8814AU/8821AU/8821CU/8822BU/8822CU/8723DU, `ath9k_htc`, `ath6kl_usb`, `carl9170`, `mt7601u`/`mt76x0u`/`mt76x2u`, `rt2800usb`, `rtl8187`, `rtl8xxxu`, `zd1211rw`), Bluetooth Arsenal (`btusb` + UB500 / `rfcomm` / `bnep` / `hidp` / `vhci`), USB ConfigFS HID-4 / RNDIS / CD-ROM, CARsenal SocketCAN + built-in `hlcan`, SDR (HackRF / Airspy / RTL28XXU), NFS/CIFS/NTFS, and EROFS `/vendor` `firmware_loader` `fw_path[]` expansion. Enforces pre/post SHA-256 zero-touch guards on all 9 SUSFS/KSU hook files and 14-group `vmlinux` symbol verification.
  - **Auxiliary module (`nethunter-module/`)**: Automatically packages and uploads **`NetHunter-Module-*.zip`** (with `busybox_nh-1.38.0`, `hid-keyboard`, `screenres`, 181 official Kali external Wi-Fi/BT/SDR firmware files, Metamodule-safe install, Global-Mount-NS `bootkali-wrapper`, SELinux rules, and `nh-wlan-mon` / `nh-usb-gadget` / `nh-bt-arsenal` / `nh-ksu-check`), compatible with BakaSU / FinaSU / SukiSU Nova / KernelSU / APatch / Magisk.
