# NonGKI_Kernel_Build_OP8

Automated kernel build for **OnePlus 8 (instantnoodle, 4.19.325-cip132-st16)** with **LineageOS 23.2 (Android 16)**.
Formatted after [JackA1ltman/NonGKI_Kernel_Build_2nd](https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd) (sample branch).
Chinese docs: [README_cn.md](README_cn.md)

## Integrations
| Component | Note |
|---|---|
| FinaSU | [LyraVoid/FinaSU](https://github.com/LyraVoid/FinaSU) (`master`, Linux 4.19 NonGKI built-in port) with embedded `preinit` runner (`KSU_REQUIRE_PREINIT=1`), official release manager signature, and `SUSFS Inline` backend (automatically switches to native `Tracepoint` when SUSFS is off or in LKM mode) |
| SUSFS v2.4.0 | Official gki v2.4.0 + JackA1ltman's proven 4.19 adaptations (with `PRIORITY_UID_FILTER` & `SUS_PATH_UID_FILTER`), plus optional external `SUSFS-LKM` |
| Hybrid Mount VFS | `fs/hybridmount` built-in 4.19 port (keyring magic `"hm1"`), **default ON** |
| NoMount VFS | `fs/nomount` built-in via upstream `kernel/setup.sh` (keyring magic `"NOMOUNT"`), off by default |
| ReKernel-X | v1.6 4.19 built-in port (`CONFIG_REKERNEL_X=y`) |
| DroidSpaces | cgroup prefix hiding + Non-GKI configs (incl. `USER_NS`) |
| Baseband Guard | partition write protection LSM |
| LZ4 1.10 + ZRAM | LZ4 1.10.0 + ARMv8 NEON (with 4.19 SCS `x18` fix) + 9 ZRAM algorithms + `ZRAM-Module` |

## Usage
1. Fork this repo, enable **Actions** with `Read and write permissions`.
2. Run the `Build Kernel` workflow on the **`FinaSU`** branch.
3. Download the `*.zip` artifact and flash it via recovery — this is an **AnyKernel3** package:
   - Reboot to **Recovery** (TWRP / Lineage Recovery / crDroid Recovery)
   - **Apply update** → **Apply from ADB**, then `adb sideload NonGKI_Kernel_<codename>_<build>.zip`
   - Reboot to **System**
   - The kernel image is the only thing replaced — `/data` is **not** wiped. Back up your stock `boot.img` first so you can roll back.
   - **Magisk is NOT compatible** with these builds.
4. Install **[FinaSU Manager](https://github.com/LyraVoid/FinaSU/releases)** and verify: `Built-In` (`SUSFS Inline` or `Tracepoint`), SUSFS **2.4.0**, allowlist & modules working.

## Patches (Patches/)
| File | Content | Applied by |
|---|---|---|
| `FinaSU/apply_finasu_419.sh` | Linux 4.19 compatibility adapter for `LyraVoid/FinaSU` (`compat_419.{h,c}`, SELinux `flex_array`/`policydb`, `selinux_hide`, `patch_memory` `pud_sect`/`pmd_sect`, `fsnotify`, `seccomp`, `file_wrapper`, `path_hide`, `preinit/runner` UAPI, `ld.lld` link fallback, `CMD_SUSFS_SET_SUS_PATH_UID_FILTER`) | custom workflow step |
| `FinaSU/finasu_susfs_inline_hooks_419.patch` | FinaSU SUSFS Inline 12 kernel entry points (incl. `ksu_setup_preinit_file` / `ksu_preinit_handle_post_execveat` with failure retry and 1-arg `ksu_handle_sys_read`; verified by `check_susfs_inline.sh`) | custom workflow step (`SUSFS_ENABLE=true`) |
| `Patch/susfs_patch_to_4.19.patch` | SUSFS v2.4.0 kernel-side code | patch-susfs action |
| `Patch/hybridmount_patch_to_4.19.patch` | Hybrid Mount VFS subsystem (`fs/hybridmount`, keyring magic `"hm1"`) | custom workflow step (gated by `VFS_HYBRIDMOUNT`) |
| *(NoMount)* | no in-repo patch — pulled from upstream `kernel/setup.sh` | custom workflow step (gated by `VFS_NOMOUNT`) |
| `RekernelX/rkx-4.19.patch` | ReKernel-X 4.19 built-in port (driver + binder + signal + genl) | patch-rekernel action |
| `Droidspaces/*` | `droidspaces.config` + 2 cocci scripts | patch-droidspaces action |
| `ZRAM/*` | LZ4 1.10.0 ARMv8 NEON & ZRAM extra algorithms scripts | custom workflow step |

> Patches are generated against the then-current lineage-23.2 tip; the workflow uses the
> **latest** kernel source (no pinned checkout), so `patch -p1` applies them with normal offsets.
> Regenerate after upstream changes:
> ```bash
> git diff <new-base> -- <susfs-files> > Patches/Patch/susfs_patch_to_4.19.patch
> ```
>
> The FinaSU SUSFS Inline hooks match all 12 entry points required by `LyraVoid/FinaSU`'s
> `kernel/tools/check_susfs_inline.sh` (gated by `CONFIG_KSU_HOOK_SUSFS_INLINE`, with `kernel/reboot.c`
> gated by `CONFIG_KSU_SUSFS`). When SUSFS is disabled or `susfs_lkm=true` is selected, the build switches
> to FinaSU's native `CONFIG_KSU_HOOK_TRACEPOINT=y` backend with no manual syscall hooks.
>
> Hybrid Mount VFS is synced to upstream `Hybrid-Mount/meta-hybrid_mount` **`dev`** (2026-11-05) kernel-side
> `module/vfs/src/hybridmount.{c,h}`: `inode_users` / `refs` lifetime rework (prevents UAF when the hijacked
> inode is reclaimed), the `backing_path` borrowed snapshot, `export_operations` support and per-UID child
> lookup. 4.19 compatibility is now **provided upstream** (`#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 2, 0)`
> rebuilds the qstr with `QSTR_INIT`), so the local `hm_snapshot_qstr()` shim is gone; only the in-tree
> Makefile (`-std=gnu11`, `-Wno-declaration-after-statement`, `-Wno-error`) is kept.

## VFS backends (pick at most ONE)

Three path-redirection backends are supported. They all hijack **the same VFS layer**
(`inode_operations` / `file_operations` / `dentry_operations`) and each speaks its own
**incompatible keyring protocol**, so **exactly one may be enabled at a time**. Enabling
two makes the drivers fight over the same hooks: the userspace metamodule cannot handshake
(it reports "kernel not supported"), and it can crash outright. Upstream Hybrid Mount's own
Kconfig states it is *"not compatible with NoMount's metamodule or its tooling"*.

A validation step runs at the start of the build and **fails immediately** if more than one
backend is enabled.

| Switch | Backend | Default | Kernel side |
|---|---|---|---|
| `VFS_HYBRIDMOUNT` | Hybrid Mount VFS | `true` | `fs/hybridmount` (in-tree 4.19 port) |
| `VFS_NOMOUNT` | NoMount VFS | `false` | `fs/nomount` (upstream `setup.sh` integration) |

Set them in the workflow's `env:` block (`build-oneplus-8-los23-a16.yml`) or via the
`workflow_dispatch` inputs where the workflow exposes them.

> Both must be built-in (`=y`), never `=m`: 4.19 has no matching prebuilt `.ko`
> (upstream only ships 5.10/5.15/6.1/6.6/6.12 modules).
>
> Hybrid Mount and NoMount are **same-root, different vendors**: `fs/hybridmount` was forked
> from NoMount but renamed its symbols and changed its wire magic (`"HYBRIDMO"` vs `"NOMOUNT"`),
> so metamodules and tooling are **not** interchangeable. Pick the one your userspace
> manager supports.
>
> The AK3 title line is assembled at build time from the backend actually enabled, so the
> title never claims a backend the kernel does not contain.
>

## Release tags (build-release.yml)

`Build and Release Kernel` builds the kernel and publishes a GitHub **Release** whose tag
identifies exactly which commit was compiled.

| Aspect | Behavior |
|---|---|
| Tag format | `<branch>-v<version>-<unix-ts>`, e.g. `master-v35203-1791179734` |
| Collision | if that exact tag already exists, a `-2`, `-3`, … suffix is appended |
| Tag target | the **actual build commit**, passed up from the kernel job via `build_sha` outputs (not the release job's `HEAD`) |
| Push | `git push origin refs/tags/$NEW_TAG` — **only the current tag** |

Two things here are deliberate and easy to get wrong:

> **Branch prefix.** Without it, a same-day run on a different branch (or the same branch)
> produces a colliding tag and the release fails. The branch name makes tags unique per
> branch and self-describing.

> **Push only the current tag.** Using `git push --tags` also pushes every *other* tag in the
> local history. Since these tags can point at commits that modify `.github/workflows/`,
> GitHub rejects the push with `refusing to allow a GitHub App to create or update workflow
> ... without workflows permission`. Pushing just `refs/tags/$NEW_TAG` never carries that
> history, so no extra permission is needed.
>
> ⚠️ Do **not** try to "fix" that rejection by adding `workflows: write` to the workflow's
> `permissions:` block — `workflows` is **not a valid permission scope**, and including it
> makes GitHub mark the **entire workflow file** as `Invalid workflow file`, breaking every
> workflow on the branch. Valid scopes are only: `actions`, `attestations`, `checks`,
> `contents`, `deployments`, `discussions`, `id-token`, `issues`, `packages`, `pages`,
> `pull-requests`, `repository-projects`, `security-events`, `statuses`.

## Key settings (build-oneplus-8-los23-a16.yml)
- `KERNEL_SOURCE/Branch`: LineageOS official repo, `lineage-23.2`
- `MERGE_CONFIG_FILES: vendor/oplus.config` — **required** (schgm-flash.c needs CONFIG_OPLUS_SM8250_CHARGER)
- `VFS_HYBRIDMOUNT / VFS_NOMOUNT` — mutually exclusive, see the section above
- `KERNELSU_AUTO_FORK: finasu` (`KERNELSU_METHOD: manual`) — clones `LyraVoid/FinaSU` `master` with `--filter=blob:none` so full commit history is preserved for `KSU_VERSION = 30000 + count`
- `EXTRA_CMDS`: sets `KSU_REQUIRE_PREINIT=1` plus the official FinaSU Manager release v2 signing certificate (`KSU_EXPECTED_SIZE2=0x02cc`, `KSU_EXPECTED_HASH2=2d89b50a...`, `KSU_SECOND_SIGNATURE_RELEASE=1`)
- dtb: custom step concatenates `kona.dtb + kona-v2.dtb + kona-v2.1.dtb` → `dtb.img`; dtbo not packed (stock partition used)

## Deviations from Jack's original (intentional)
- FinaSU Linux 4.19 compatibility and SUSFS Inline hooks live under `Patches/FinaSU/` (`apply_finasu_419.sh` + `finasu_susfs_inline_hooks_419.patch`, checked by upstream `check_susfs_inline.sh`). When SUSFS is disabled or `susfs_lkm=true` is selected, FinaSU uses its native `Tracepoint` backend instead of `syscall_hook_patches.sh`
- `build-process/action.yml` automatically runs `make headers_install` (so `preinit/runner.elf` builds and embeds) and `make security/selinux/` (so `flask.h` is generated before compiling `drivers/kernelsu/`)
- Only the 4.19 susfs patch is kept (fixed device kernel version)
- ReKernel-X 4.19 in-tree port via patch (replaces Re:Kernel v8.5)
- FinaSU's `path_hide` requires Linux 5.6+ `openat2`/`struct open_how` and cleanly reports `supported=0` on 4.19 (path hiding is handled by SUSFS v2.4.0)

## Patch Record Archive (Patches/Archive/)

Complete patch records from local development:
- `0000-full-all-changes.patch` — full combined patch set
- `0001-resukisu-susfs.patch` — ReSukiSU (now BakaSU) + SUSFS v2.2.0 complete integration (namei/namespace/proc etc.)
- `0001-rekernel.patch` / `0001-droidspaces-cgroup-prefix.patch` / `0001-baseband-guard.patch` / `0001-defconfig.patch`
- `README.md` — development log (version history / known issues / build notes)

> Note: the workflows actually use the patches under `Patches/FinaSU/`, `Patches/Patch/`, `Patches/RekernelX/`, `Patches/Droidspaces/`, `Patches/ZRAM/`, and `Patches/SUSFS-LKM/`;
> `Archive/` is for record only and is not used in builds.

## Credits
[JackA1ltman/NonGKI_Kernel_Build_2nd](https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd) · [FinaSU](https://github.com/LyraVoid/FinaSU) · [BakaSU](https://github.com/Baka-SU/BakaSU) · [SuSFS](https://gitlab.com/simonpunk/susfs4ksu) · [Re:Kernel](https://github.com/myflavor/ReKernel-X) · [Droidspaces](https://github.com/ravindu644/Droidspaces-OSS) · [Baseband-guard](https://github.com/vc-teahouse/Baseband-guard)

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
