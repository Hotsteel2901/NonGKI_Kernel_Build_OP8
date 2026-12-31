# NonGKI_Kernel_Build_OP8

Automated kernel build for **OnePlus 8 (instantnoodle, 4.19.325-cip132-st16)** with **LineageOS 23.2 (Android 16)**.
Formatted after [JackA1ltman/NonGKI_Kernel_Build_2nd](https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd) (sample branch).
Chinese docs: [README_cn.md](README_cn.md)

## Branches

| Branch | Kernel source | Root | Package | Target |
|---|---|---|---|---|
| `master` | [LineageOS/android_kernel_oneplus_sm8250](https://github.com/LineageOS/android_kernel_oneplus_sm8250) @ `lineage-23.2` | BakaSU + SuSFS v2.4.0 (in-tree) | AnyKernel3 | LineageOS 23.2 / AOSP-based Android 16 |
| `KSU` | same as `master` | backslashxx's KernelSU (`4e6e9ff`) + hand-written SuSFS bridge | AnyKernel3 | same as `master` |
| `Pure` | same as `master` | **none** | **HotSPatch1** (PC-side boot.img patcher, not AK3) | same as `master`, patch with Magisk / APatch afterwards |
| `ReSuki_Luk` | [luk1337/android_kernel_oneplus_sm8250](https://github.com/luk1337/android_kernel_oneplus_sm8250) @ `luk` | BakaSU | AnyKernel3 | Custom ROMs **and** OOS |
| `crdroid_Resuki` | [crdroidandroid/android_kernel_oneplus_sm8250](https://github.com/crdroidandroid/android_kernel_oneplus_sm8250) @ `16.0` | BakaSU | AnyKernel3 | crDroid 16 (stage1/2/3) |
| `TropsPK` | [TropsPk/Tropsi_X_Kernel_SM8250](https://github.com/TropsPk/Tropsi_X_Kernel_SM8250) @ `Staging` | BakaSU + SuSFS v2.4.0 (in-tree) | AnyKernel3 | Custom ROMs **and** OOS / ColorOS |

## Integrations
| Component | Note |
|---|---|
| BakaSU | KernelSU fork (formerly ReSukiSU), CONFIG_KSU_SUSFS (inline hook) mode |
| SUSFS v2.4.0 | Official gki v2.4.0 + JackA1ltman's proven 4.19 adaptations (i_state flags / p->state=0 / legacy fsnotify API) |
| Hybrid Mount VFS | `fs/hybridmount` built-in 4.19 port (keyring magic `"hm1"`), **default ON** |
| NoMount VFS | `fs/nomount` built-in via upstream `kernel/setup.sh` (keyring magic `"NOMOUNT"`), off by default |
| ReKernel-X | v1.6 4.19 移植 (内置驱动), CONFIG_REKERNEL_X=y。**`TropsPK` 分支不集成**：该内核自带 OPLUS HANS，NoActive 会自动 hook，rkx 与之间功能重叠 |
| DroidSpaces | cgroup prefix hiding + Non-GKI configs (incl. USER_NS) |
| Baseband Guard | partition write protection LSM |

## Usage
1. Fork this repo, enable **Actions** with `Read and write permissions`.
2. Run the `Build Kernel` workflow (or push to trigger).
3. Download the `*.zip` artifact and flash it via recovery — this is an **AnyKernel3** package:
   - Reboot to **Recovery** (TWRP / Lineage Recovery / crDroid Recovery)
   - **Apply update** → **Apply from ADB**, then `adb sideload NonGKI_Kernel_<codename>_<build>.zip`
   - Reboot to **System**
   - The kernel image is the only thing replaced — `/data` is **not** wiped. Back up your stock `boot.img` first so you can roll back.
   - **Magisk is NOT compatible** with these builds.
4. Install **[BakaSU Manager](https://github.com/Baka-SU/BakaSU/releases)** and verify in it: SUSFS version **2.4.0**, allowlist & modules working.

> The upstream ReSukiSU project has been renamed/migrated to **[BakaSU](https://github.com/Baka-SU/BakaSU)** (the old
> `ReSukiSU/ReSukiSU` org is archived; GitHub keeps permanent redirects, so old URLs still resolve). This repo now
> points at the new address directly.

## Patches (Patches/)
| File | Content | Applied by |
|---|---|---|
| `Patch/susfs_patch_to_4.19.patch` | SUSFS v2.4.0 kernel-side code | patch-susfs action |
| `Patch/resukisu_inline_hooks.patch` | BakaSU SUSFS inline hooks: exec / open / read_write / stat / input / reboot / setresuid (+ SUS_KSTAT / SPOOF_UNAME bits) | custom workflow step |
| `Patch/hybridmount_patch_to_4.19.patch` | Hybrid Mount VFS subsystem (`fs/hybridmount`, keyring magic `"hm1"`) | custom workflow step (gated by `VFS_HYBRIDMOUNT`) |
| *(NoMount)* | no in-repo patch — pulled from upstream `kernel/setup.sh` | custom workflow step (gated by `VFS_NOMOUNT`) |
| `RekernelX/rkx-4.19.patch` | ReKernel-X 4.19 移植 (driver + binder + signal + genl) | patch-rekernel action（`TropsPK` 分支关闭） |
| `Droidspaces/*` | droidspaces.config + 2 cocci scripts | patch-droidspaces action |

> Patches are generated against the then-current lineage-23.2 tip (now `66e230426430`); the workflow uses the
> **latest** kernel source (no pinned checkout), so `patch -p1` applies them with normal offsets.
> Regenerate after upstream changes:
> ```bash
> git diff <new-base> -- <susfs-files> > Patches/Patch/susfs_patch_to_4.19.patch
> ```
>
> The inline hooks match Jack's official `susfs_inline_hook_patches.sh` (official SUSFS v2.3.00+ inline hooks):
> all 7 hooks pass BakaSU's compile-time `inline_hook_check.mk` (static_key gated).
> On 4.19 `__do_execve_file()` returns early (before `out_free:`) on the success path, so
> `ksu_handle_post_execveat_sucompat` sits on the exec-success path (the su fd must be installed after the
> exec into ksud - semantically the same spot as in the official 5.10 `do_execveat_common` layout).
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
- BakaSU stays **latest** (setup.sh git pull each run)
- dtb: custom step concatenates `kona.dtb + kona-v2.dtb + kona-v2.1.dtb` → `dtb.img`; dtbo not packed (stock partition used)

## Deviations from Jack's original (intentional)
- `patch-no-kprobe` not used: its `susfs_inline_hook_patches.sh` is Jack's official inline-hook implementation (SUSFS v2.3.00+, compatible with BakaSU inline); the repo ships the equivalent content as `resukisu_inline_hooks.patch` (patch-based flow, reviewable, fixed apply order). Its selinuxfs static-symbol removal is skipped anyway (CONFIG_KALLSYMS_ALL=y)
- Only the 4.19 susfs patch is kept (fixed device kernel version)
- ReKernel-X 4.19 in-tree port via patch (replaces Re:Kernel v8.5)
- HOOK_METHOD kept but inert: BakaSU inline hooks come from resukisu_inline_hooks.patch

## Patch Record Archive (Patches/Archive/)

Complete patch records from local development:
- `0000-full-all-changes.patch` — full combined patch set
- `0001-resukisu-susfs.patch` — ReSukiSU (now BakaSU) + SUSFS v2.2.0 complete integration (namei/namespace/proc etc.)
- `0001-rekernel.patch` / `0001-droidspaces-cgroup-prefix.patch` / `0001-baseband-guard.patch` / `0001-defconfig.patch`
- `README-record.md` — development log (version history / known issues / build notes)

> Note: the workflows actually use the patches under `Patches/Patch/` and `Patches/Rekernel/`;
> `Archive/` is for record only and is not used in builds.

> **`TropsPK` branch only**: this kernel tree derives from the OOS stock kernel, so `fs/super.c`, `fs/namespace.c`,
> `fs/notify/fdinfo.c`, `fs/proc/task_mmu.c` and `drivers/input/input.c` differ from the lineage tree.
> Three context-adapted patches are provided — `susfs_patch_to_4.19_trop.patch`, `resukisu_inline_hooks_trop.patch`,
> `hybridmount_patch_to_4.19_trop.patch`. The workflow prefers `*_trop.patch` when present; other branches are unaffected.


## Credits
[JackA1ltman/NonGKI_Kernel_Build_2nd](https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd) · [BakaSU](https://github.com/Baka-SU/BakaSU) · [SuSFS](https://gitlab.com/simonpunk/susfs4ksu) · [Re:Kernel](https://github.com/myflavor/ReKernel-X) · [Droidspaces](https://github.com/ravindu644/Droidspaces-OSS) · [Baseband-guard](https://github.com/vc-teahouse/Baseband-guard)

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
