#!/usr/bin/env bash
# ==============================================================================
# apply_nethunter_419.sh
# Full Kali NetHunter adaptation for OnePlus 8 (SM8250 / Linux 4.19 NonGKI).
# Compatible across LineageOS 23.2/24.0, crDroid 16.0, Luk, TropsPK (4.19.157),
# and pinned KSU trees — while preserving 100% of existing SUSFS, BakaSU/FinaSU/
# SukiSU-Nova/backslashxx-KSU, HybridMount/NoMount, ReKernel-X, DroidSpaces,
# Baseband Guard, LZ4 1.10.0 NEON, and ZRAM integrations.
#
# Key guarantees:
#   - NEVER touches hook-critical files (fs/stat.c, fs/exec.c, fs/open.c,
#     fs/read_write.c, fs/namei.c, fs/namespace.c, kernel/sys.c, kernel/reboot.c,
#     drivers/input/input.c) — enforced by pre/post SHA-256 integrity guard.
#   - Handles Clang 19 + CONFIG_CC_WERROR=y (LOS/crDroid/luk) + CONFIG_CFI_CLANG=y
#     (fixes readpage_async_filler prototype to match filler_t void* instead of casting).
#   - Supports both LOS/crDroid and Luk/TropsPK OPLUS_FEATURE_WIFI_DCS_SWITCH
#     variants of wlan_hdd_state_ctrl_param_write().
#   - Idempotent: safe to re-run without duplicating hunks.
#
# Usage (run inside kernel root directory device_kernel/):
#   bash apply_nethunter_419.sh [kali_nh_builder_dir] [hlcan_dir]
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KALI_NH_REPO="${1:-}"
HLCAN_REPO="${2:-}"
TMP_CLONE=""

cleanup() {
  if [ -n "$TMP_CLONE" ] && [ -d "$TMP_CLONE" ]; then
    rm -rf "$TMP_CLONE"
  fi
}
trap cleanup EXIT

if [ ! -f "Makefile" ] || [ ! -d "drivers/staging/qcacld-3.0" ]; then
  echo "[-] ERROR: must be run from OnePlus SM8250 Linux 4.19 kernel root (drivers/staging/qcacld-3.0 missing)" >&2
  exit 1
fi

# ------------------------------------------------------------------------------
# Guard: snapshot SHA-256 of hook-critical files so NetHunter can NEVER silently
# overwrite SUSFS / KernelSU / HybridMount / NoMount hooks.
# ------------------------------------------------------------------------------
GUARD_FILES=(
  fs/stat.c
  fs/exec.c
  fs/open.c
  fs/read_write.c
  fs/namei.c
  fs/namespace.c
  kernel/sys.c
  kernel/reboot.c
  drivers/input/input.c
)
GUARD_BEFORE="$(mktemp)"
GUARD_AFTER="$(mktemp)"
trap 'rm -f "$GUARD_BEFORE" "$GUARD_AFTER"; cleanup' EXIT
sha256sum "${GUARD_FILES[@]}" > "$GUARD_BEFORE"

# Fetch upstream Kali NetHunter 4.19 patches (include 4.14 & 4.04 because
# patches/4.19/{add-ub500-to-btusb,fix-ath9k-naming-conflict}.patch are symlinks into them!)
if [ -z "$KALI_NH_REPO" ]; then
  TMP_CLONE="$(mktemp -d)"
  echo "[i] Sparse-cloning Kali NetHunter kernel builder patches (4.19 + 4.14 + 4.04 symlink targets)..."
  git clone --depth=1 --filter=blob:none --sparse \
    https://gitlab.com/kalilinux/nethunter/build-scripts/kali-nethunter-kernel-builder.git \
    "$TMP_CLONE/kali-nh-builder"
  git -C "$TMP_CLONE/kali-nh-builder" sparse-checkout set patches/4.19 patches/4.14 patches/4.04
  KALI_NH_REPO="$TMP_CLONE/kali-nh-builder"
fi

if [ -z "$HLCAN_REPO" ]; then
  [ -n "$TMP_CLONE" ] || TMP_CLONE="$(mktemp -d)"
  echo "[i] Cloning V0lk3n/usb-can-2-module (HLCAN)..."
  git clone --depth=1 https://github.com/V0lk3n/usb-can-2-module.git "$TMP_CLONE/hlcan-module"
  HLCAN_REPO="$TMP_CLONE/hlcan-module"
fi

KNH_419="${KALI_NH_REPO}/patches/4.19"
for req_patch in \
  add-wifi-injection-4.19.patch \
  add-ub500-to-btusb.patch \
  fix-ath9k-naming-conflict.patch \
  add-rtw88-drivers-4.19.patch; do
  if [ ! -f "${KNH_419}/${req_patch}" ]; then
    echo "[-] ERROR: required Kali patch missing or dangling symlink: ${KNH_419}/${req_patch}" >&2
    exit 1
  fi
done
if [ ! -f "$HLCAN_REPO/hlcan.c" ]; then
  echo "[-] ERROR: hlcan.c missing in $HLCAN_REPO" >&2
  exit 1
fi
if [ ! -f "$SCRIPT_DIR/qcacld3_frame_inject.patch" ]; then
  echo "[-] ERROR: qcacld3_frame_inject.patch missing in $SCRIPT_DIR" >&2
  exit 1
fi

echo "=== apply_nethunter_419: integrating full Kali NetHunter 4.19 stack ==="

apply_patch_idempotent() {
  local label="$1"
  local patch_file="$2"
  local marker_file="$3"
  local marker_regex="$4"

  if [ -n "$marker_file" ] && [ -f "$marker_file" ] && grep -qE "$marker_regex" "$marker_file"; then
    echo "  [skip] $label (already applied)"
    return 0
  fi
  echo "  [+] Applying $label..."
  patch -p1 --batch --no-backup-if-mismatch < "$patch_file"
  if [ -n "$(find . -maxdepth 6 -name '*.rej' 2>/dev/null)" ]; then
    echo "[-] ERROR: $label left rejected hunks!" >&2
    find . -maxdepth 6 -name '*.rej' -exec head -n 40 {} + >&2
    exit 1
  fi
}

# [1/7] Core Kali 4.19 wireless injection, BTUSB UB500, ATH9K naming conflict
echo "[1/7] Applying Kali NetHunter 4.19 core wireless & Bluetooth patches"
apply_patch_idempotent \
  "add-wifi-injection-4.19.patch" \
  "$KNH_419/add-wifi-injection-4.19.patch" \
  "net/mac80211/tx.c" \
  "Don't overwrite QoS header in monitor mode"

apply_patch_idempotent \
  "add-ub500-to-btusb.patch" \
  "$KNH_419/add-ub500-to-btusb.patch" \
  "drivers/bluetooth/btusb.c" \
  "0x2357"

apply_patch_idempotent \
  "fix-ath9k-naming-conflict.patch" \
  "$KNH_419/fix-ath9k-naming-conflict.patch" \
  "drivers/net/wireless/ath/ath9k/htc_hst.h" \
  "htc_connect_service_hst"

# [2/7] Modern mac80211 RTW88 driver backport (8812AU/8814AU/8821AU/8821CU/8822BU/8822CU/8723DU)
echo "[2/7] Integrating modern mac80211 RTW88 driver backport"
if [ ! -f "drivers/net/wireless/realtek/rtw88/main.c" ]; then
  RTW_FILTERED="$(mktemp)"
  python3 - "$KNH_419/add-rtw88-drivers-4.19.patch" "$RTW_FILTERED" <<'PY'
import sys
from pathlib import Path

src = Path(sys.argv[1]).read_text(errors="surrogateescape")
chunks = src.split("diff --git ")
out = [chunks[0]]
for c in chunks[1:]:
    first = c.splitlines()[0]
    # Realtek Kconfig & Makefile are wired idempotently below without requiring rtl8812au context
    if "drivers/net/wireless/realtek/Kconfig" in first or "drivers/net/wireless/realtek/Makefile" in first:
        continue
    out.append("diff --git " + c)
Path(sys.argv[2]).write_text("".join(out), errors="surrogateescape")
PY
  patch -p1 --batch --no-backup-if-mismatch < "$RTW_FILTERED"
  rm -f "$RTW_FILTERED"
  if [ -n "$(find . -maxdepth 6 -name '*.rej' 2>/dev/null)" ]; then
    echo "[-] ERROR: rtw88 patch left rejected hunks!" >&2
    find . -maxdepth 6 -name '*.rej' -exec head -n 40 {} + >&2
    exit 1
  fi
  echo "  [+] Extracted RTW88 sources + mac80211/sdio_ids/mmc quirks updates"
else
  echo "  [skip] drivers/net/wireless/realtek/rtw88 already present"
fi

# Wire drivers/net/wireless/realtek/{Kconfig,Makefile} idempotently
python3 - <<'PY'
from pathlib import Path

kpath = Path("drivers/net/wireless/realtek/Kconfig")
ktext = kpath.read_text()
if 'source "drivers/net/wireless/realtek/rtw88/Kconfig"' not in ktext:
    idx = ktext.rfind("endif")
    if idx == -1:
        raise SystemExit("[-] ERROR: endif not found in drivers/net/wireless/realtek/Kconfig")
    ktext = ktext[:idx] + 'source "drivers/net/wireless/realtek/rtw88/Kconfig"\n\n' + ktext[idx:]
    kpath.write_text(ktext)
    print("  [+] Wired drivers/net/wireless/realtek/Kconfig")

mpath = Path("drivers/net/wireless/realtek/Makefile")
mtext = mpath.read_text()
if "CONFIG_RTW88" not in mtext:
    mtext = mtext.rstrip() + "\nobj-$(CONFIG_RTW88)\t\t+= rtw88/\n"
    mpath.write_text(mtext)
    print("  [+] Wired drivers/net/wireless/realtek/Makefile")
PY

# [3/7] CARsenal HLCAN USB-CAN driver (built-in =y, zero stray .ko)
echo "[3/7] Integrating CARsenal HLCAN USB-CAN driver (built-in)"
mkdir -p drivers/net/can/usb-can-2-module
cp -f "$HLCAN_REPO"/{Kconfig,Makefile,hlcan.c,hlcan.h,hlcan_mod.c} drivers/net/can/usb-can-2-module/
[ -f "$HLCAN_REPO/LICENSE" ] && cp -f "$HLCAN_REPO/LICENSE" drivers/net/can/usb-can-2-module/
# Convert obj-m -> obj-$(CONFIG_hlcan) so CONFIG_hlcan=y links directly into Image (PACK_KMODULES=false safe)
sed -i 's/^obj-m[[:space:]]*+=[[:space:]]*hlcan\.o/obj-$(CONFIG_hlcan) += hlcan.o/' drivers/net/can/usb-can-2-module/Makefile
# Keep global_lock file-local so built-in hlcan never collides in vmlinux global namespace
sed -i 's/^spinlock_t[[:space:]]*global_lock;/static spinlock_t global_lock;/' drivers/net/can/usb-can-2-module/hlcan.c
if ! grep -q '\-Wno-error' drivers/net/can/usb-can-2-module/Makefile; then
  printf '\nccflags-y += -Wno-error\n' >> drivers/net/can/usb-can-2-module/Makefile
fi
python3 - <<'PY'
from pathlib import Path

kpath = Path("drivers/net/can/Kconfig")
ktext = kpath.read_text()
if 'source "drivers/net/can/usb-can-2-module/Kconfig"' not in ktext:
    idx = ktext.rfind("endif")
    if idx == -1:
        raise SystemExit("[-] ERROR: endif not found in drivers/net/can/Kconfig")
    ktext = ktext[:idx] + 'source "drivers/net/can/usb-can-2-module/Kconfig"\n\n' + ktext[idx:]
    kpath.write_text(ktext)
    print("  [+] Wired drivers/net/can/Kconfig")

mpath = Path("drivers/net/can/Makefile")
mtext = mpath.read_text()
if "usb-can-2-module/" not in mtext:
    mtext = mtext.rstrip() + "\nobj-$(CONFIG_hlcan)\t\t+= usb-can-2-module/\n"
    mpath.write_text(mtext)
    print("  [+] Wired drivers/net/can/Makefile")
PY

# [4/7] QCA6390 internal Wi-Fi monitor mode + raw frame injection + VDEV START channel fix
echo "[4/7] Integrating QCA6390 qcacld-3.0 internal monitor mode & raw frame injection"
if [ ! -f "drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_frame_inject.c" ]; then
  patch -p1 --batch --no-backup-if-mismatch < "$SCRIPT_DIR/qcacld3_frame_inject.patch"
  if [ -n "$(find . -maxdepth 6 -name '*.rej' 2>/dev/null)" ]; then
    echo "[-] ERROR: qcacld3_frame_inject.patch left rejected hunks!" >&2
    find . -maxdepth 6 -name '*.rej' -exec head -n 40 {} + >&2
    exit 1
  fi
  echo "  [+] Applied qcacld3_frame_inject.patch (0 rejects)"
else
  echo "  [skip] qcacld-3.0 frame injection sources already present"
fi

# Create 5 header symlinks in drivers/staging/qcacld-3.0/inc/
mkdir -p drivers/staging/qcacld-3.0/inc
ln -sfn ../core/hdd/inc/wlan_hdd_frame_inject.h drivers/staging/qcacld-3.0/inc/wlan_hdd_frame_inject.h
ln -sfn ../core/hdd/inc/wlan_hdd_frame_inject_debug.h drivers/staging/qcacld-3.0/inc/wlan_hdd_frame_inject_debug.h
ln -sfn ../core/hdd/inc/wlan_hdd_frame_validate.h drivers/staging/qcacld-3.0/inc/wlan_hdd_frame_validate.h
ln -sfn ../core/hdd/inc/wlan_hdd_inject_security.h drivers/staging/qcacld-3.0/inc/wlan_hdd_inject_security.h
ln -sfn ../core/wma/inc/wma_frame_inject.h drivers/staging/qcacld-3.0/inc/wma_frame_inject.h

# Idempotently guard wlan_hdd_state_ctrl_param_write() (handles both LOS/crDroid and Luk/TropsPK OPLUS_DCS variants)
# and ensure QCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_* exists in qca_vendor.h (handles LOS 23.2 & 24.0)
python3 - <<'PY'
from pathlib import Path
import re

main_c = Path("drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_main.c")
text = main_c.read_text()
if "Ignoring framework wifi OFF while monitor mode is active" not in text:
    func_anchor = "static ssize_t wlan_hdd_state_ctrl_param_write("
    pos = text.find(func_anchor)
    if pos == -1:
        raise SystemExit("[-] ERROR: wlan_hdd_state_ctrl_param_write not found in wlan_hdd_main.c")
    head, tail = text[:pos], text[pos:]

    # 1) Add monitor_active detection right after `bool turning_on = false;`
    decl_old = "\tbool turning_on = false;\n"
    decl_new = (
        "\tbool turning_on = false;\n"
        "\tbool monitor_active = false;\n"
        "\tbool monitor_mode_global = false;\n\n"
        "\tmonitor_mode_global = (hdd_get_conparam() == QDF_GLOBAL_MONITOR_MODE);\n"
        "\tif (monitor_mode_global)\n"
        "\t\tmonitor_active = true;\n\n"
        "\tif (hdd_ctx) {\n"
        "\t\tstruct hdd_adapter *mon_adapter;\n\n"
        "\t\tmon_adapter = hdd_get_adapter(hdd_ctx, QDF_MONITOR_MODE);\n"
        "\t\tif (mon_adapter &&\n"
        "\t\t    test_bit(DEVICE_IFACE_OPENED, &mon_adapter->event_flags))\n"
        "\t\t\tmonitor_active = true;\n"
        "\t}\n"
    )
    if decl_old not in tail[:1000]:
        raise SystemExit("[-] ERROR: bool turning_on = false anchor not found in wlan_hdd_state_ctrl_param_write")
    tail = tail.replace(decl_old, decl_new, 1)

    # 2) Guard framework OFF while monitor mode is active
    off_old = '\tif (strncmp(buf, wlan_off_str, strlen(wlan_off_str)) == 0) {\n'
    off_new = (
        off_old +
        '\t\tif (monitor_active &&\n'
        '\t\t    !uid_eq(current_euid(), GLOBAL_ROOT_UID)) {\n'
        '\t\t\thdd_warn_rl("Ignoring framework wifi OFF while monitor mode is active (%s)",\n'
        '\t\t\t\t    current->comm);\n'
        '\t\t\tgoto exit;\n'
        '\t\t}\n'
    )
    if off_old not in tail[:2500]:
        raise SystemExit("[-] ERROR: wlan_off_str check not found in wlan_hdd_state_ctrl_param_write")
    tail = tail.replace(off_old, off_new, 1)

    # 3) Guard framework ON while monitor mode is active
    on_old = '\tif (strncmp(buf, wlan_on_str, strlen(wlan_on_str)) == 0) {\n'
    on_new = (
        on_old +
        '\t\tif (monitor_active &&\n'
        '\t\t    !uid_eq(current_euid(), GLOBAL_ROOT_UID)) {\n'
        '\t\t\thdd_warn_rl("Ignoring framework wifi ON while monitor mode is active (%s)",\n'
        '\t\t\t\t    current->comm);\n'
        '\t\t\tgoto exit;\n'
        '\t\t}\n'
    )
    if on_old not in tail[:3500]:
        raise SystemExit("[-] ERROR: wlan_on_str check not found in wlan_hdd_state_ctrl_param_write")
    tail = tail.replace(on_old, on_new, 1)

    main_c.write_text(head + tail)
    print("  [+] Patched wlan_hdd_state_ctrl_param_write() monitor guard")
else:
    print("  [skip] wlan_hdd_state_ctrl_param_write() monitor guard already present")

# Ensure QCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_* exists in qca_vendor.h (only needed if absent, e.g. LOS 24.0)
qv = Path("drivers/staging/qca-wifi-host-cmn/os_if/linux/qca_vendor.h")
if qv.exists():
    qtext = qv.read_text()
    if "QCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_PROBE_COUNT_WLAN" not in qtext:
        anchor = "\t/* keep last */\n\tQCA_WLAN_VENDOR_ATTR_CONFIG_AFTER_LAST,"
        if anchor not in qtext:
            raise SystemExit("[-] ERROR: QCA_WLAN_VENDOR_ATTR_CONFIG_AFTER_LAST anchor not found in qca_vendor.h")
        ant_div = (
            "\tQCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_PROBE_COUNT_WLAN = 124,\n"
            "\tQCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_PROBE_COUNT_BT = 125,\n"
            "\tQCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_PROBE_WLAN_RSSI_THRESHOLD = 126,\n"
            "\tQCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_PROBE_BT_RSSI_THRESHOLD = 127,\n"
            "\tQCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_SWITCH_WLAN_RSSI_DIFF = 128,\n"
            "\tQCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_SWITCH_BT_RSSI_DIFF = 129,\n\n"
        )
        qv.write_text(qtext.replace(anchor, ant_div + anchor, 1))
        print("  [+] Added QCA_WLAN_VENDOR_ATTR_CONFIG_ANT_DIV_* to qca_vendor.h")

# ------------------------------------------------------------------------------
# Critical runtime stability hardening for qcacld-3.0 frame injection stack:
#   1. wlan_hdd_cfg80211_get_channel(): guard !wiphy || !wdev || !wdev->netdev
#      BEFORE WLAN_HDD_GET_PRIV_PTR(wdev->netdev) (fixes boot-time NULL-page
#      deref panic when nl80211 queries p2p-dev-wlan0 / NAN), add SSR
#      osif_psoc_sync_op_start protection, check adapter->magic, restrict to
#      monitor mode so STA/SAP/P2P/NAN stay 100% stock, and validate chandef.
#   2. wlan_hdd_frame_inject.c: guard !wiphy || !wdev || !wdev->netdev BEFORE
#      WLAN_HDD_GET_PRIV_PTR(wdev->netdev) in all 3 cfg80211 vendor handlers.
#   3. wlan_hdd_wext.c: fix hdd_wext_giwfreq() prototype to match iw_handler
#      (union iwreq_data *wrqu, CFI-safe), guard !dev BEFORE WLAN_HDD_GET_PRIV_PTR,
#      check adapter->magic, and restrict to monitor mode.
#   4. wlan_hdd_rx_monitor.c: guard !dev BEFORE WLAN_HDD_GET_PRIV_PTR in
#      hdd_enable_monitor_mode() and hdd_disable_monitor_mode().
#   5. wlan_hdd_frame_inject_debug.c: guard !adapter->dev before adapter->dev->name.
#   6. wma_mgmt.c: do NOT hijack desc_id == 0 (normal STA mgmt_txrx pool starts at 0).
#   7. wma_frame_inject.c: set ctx->is_initialized = false BEFORE stopping
#      reaper_work / delayed_work / queue_work to eliminate Wi-Fi OFF/SSR race.
# ------------------------------------------------------------------------------

# 4a. wlan_hdd_cfg80211.c: SSR-safe, NULL-safe, monitor-scoped get_channel
cfg_c = Path("drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_cfg80211.c")
cfg_text = cfg_c.read_text()
if "static int __wlan_hdd_cfg80211_get_channel(" not in cfg_text:
    old_get_chan = (
        "static int wlan_hdd_cfg80211_get_channel(struct wiphy *wiphy,\n"
        "\t\t\t\t\t struct wireless_dev *wdev,\n"
        "\t\t\t\t\t struct cfg80211_chan_def *chandef)\n"
        "{\n"
        "\tstruct hdd_adapter *adapter = WLAN_HDD_GET_PRIV_PTR(wdev->netdev);\n"
        "\tstruct hdd_station_ctx *sta_ctx;\n"
        "\tstruct hdd_mon_set_ch_info *ch_info;\n"
        "\tstruct ieee80211_channel *chan;\n"
        "\tuint32_t freq;\n"
        "\n"
        "\tif (!adapter)\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\t/* Primary source: adapter->mon_chan_freq (set by both boot-time\n"
        "\t * monitor mode and cfg80211 set_monitor_channel).\n"
        "\t */\n"
        "\tfreq = adapter->mon_chan_freq;\n"
        "\n"
        "\t/* Fallback: station context ch_info (set by hdd_mon_select_cbmode\n"
        "\t * in the roam callback path).\n"
        "\t */\n"
        "\tif (!freq) {\n"
        "\t\tsta_ctx = WLAN_HDD_GET_STATION_CTX_PTR(adapter);\n"
        "\t\tch_info = &sta_ctx->ch_info;\n"
        "\t\tfreq = ch_info->freq;\n"
        "\t}\n"
        "\n"
        "\tif (!freq)\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\tchan = ieee80211_get_channel(wiphy, freq);\n"
        "\tif (!chan)\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\tcfg80211_chandef_create(chandef, chan, NL80211_CHAN_NO_HT);\n"
        "\n"
        "\t/* Upgrade width if we know the bandwidth */\n"
        "\tswitch (adapter->mon_bandwidth) {\n"
        "\tcase CH_WIDTH_40MHZ:\n"
        "\t\tchandef->width = NL80211_CHAN_WIDTH_40;\n"
        "\t\tbreak;\n"
        "\tcase CH_WIDTH_80MHZ:\n"
        "\t\tchandef->width = NL80211_CHAN_WIDTH_80;\n"
        "\t\tbreak;\n"
        "\tcase CH_WIDTH_160MHZ:\n"
        "\t\tchandef->width = NL80211_CHAN_WIDTH_160;\n"
        "\t\tbreak;\n"
        "\tdefault:\n"
        "\t\tbreak;\n"
        "\t}\n"
        "\n"
        "\treturn 0;\n"
        "}"
    )
    new_get_chan = (
        "static int __wlan_hdd_cfg80211_get_channel(struct wiphy *wiphy,\n"
        "\t\t\t\t\t   struct wireless_dev *wdev,\n"
        "\t\t\t\t\t   struct cfg80211_chan_def *chandef)\n"
        "{\n"
        "\tstruct hdd_context *hdd_ctx;\n"
        "\tstruct hdd_adapter *adapter;\n"
        "\tstruct hdd_station_ctx *sta_ctx;\n"
        "\tstruct hdd_mon_set_ch_info *ch_info;\n"
        "\tstruct ieee80211_channel *chan;\n"
        "\tuint32_t freq;\n"
        "\n"
        "\tif (!wiphy || !wdev || !wdev->netdev || !chandef)\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\thdd_ctx = wiphy_priv(wiphy);\n"
        "\tif (wlan_hdd_validate_context(hdd_ctx))\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\tadapter = WLAN_HDD_GET_PRIV_PTR(wdev->netdev);\n"
        "\tif (!adapter || adapter->magic != WLAN_HDD_ADAPTER_MAGIC)\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\t/* Only report monitor-mode channel; keep STA/SAP/P2P/NAN 100% stock */\n"
        "\tif (adapter->device_mode != QDF_MONITOR_MODE &&\n"
        "\t    wdev->iftype != NL80211_IFTYPE_MONITOR)\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\tfreq = adapter->mon_chan_freq;\n"
        "\tif (!freq) {\n"
        "\t\tsta_ctx = WLAN_HDD_GET_STATION_CTX_PTR(adapter);\n"
        "\t\tif (sta_ctx) {\n"
        "\t\t\tch_info = &sta_ctx->ch_info;\n"
        "\t\t\tfreq = ch_info->freq;\n"
        "\t\t}\n"
        "\t}\n"
        "\n"
        "\tif (!freq)\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\tchan = ieee80211_get_channel(wiphy, freq);\n"
        "\tif (!chan)\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\tcfg80211_chandef_create(chandef, chan, NL80211_CHAN_NO_HT);\n"
        "\n"
        "\tswitch (adapter->mon_bandwidth) {\n"
        "\tcase CH_WIDTH_40MHZ:\n"
        "\t\tchandef->width = NL80211_CHAN_WIDTH_40;\n"
        "\t\tbreak;\n"
        "\tcase CH_WIDTH_80MHZ:\n"
        "\t\tchandef->width = NL80211_CHAN_WIDTH_80;\n"
        "\t\tbreak;\n"
        "\tcase CH_WIDTH_160MHZ:\n"
        "\t\tchandef->width = NL80211_CHAN_WIDTH_160;\n"
        "\t\tbreak;\n"
        "\tdefault:\n"
        "\t\tbreak;\n"
        "\t}\n"
        "\tif (!cfg80211_chandef_valid(chandef))\n"
        "\t\tcfg80211_chandef_create(chandef, chan, NL80211_CHAN_NO_HT);\n"
        "\n"
        "\treturn 0;\n"
        "}\n"
        "\n"
        "static int wlan_hdd_cfg80211_get_channel(struct wiphy *wiphy,\n"
        "\t\t\t\t\t struct wireless_dev *wdev,\n"
        "\t\t\t\t\t struct cfg80211_chan_def *chandef)\n"
        "{\n"
        "\tstruct osif_psoc_sync *psoc_sync;\n"
        "\tint errno;\n"
        "\n"
        "\tif (!wiphy || !wdev || !wdev->netdev || !chandef)\n"
        "\t\treturn -ENODATA;\n"
        "\n"
        "\terrno = osif_psoc_sync_op_start(wiphy_dev(wiphy), &psoc_sync);\n"
        "\tif (errno)\n"
        "\t\treturn errno;\n"
        "\n"
        "\terrno = __wlan_hdd_cfg80211_get_channel(wiphy, wdev, chandef);\n"
        "\n"
        "\tosif_psoc_sync_op_stop(psoc_sync);\n"
        "\n"
        "\treturn errno;\n"
        "}"
    )
    if old_get_chan not in cfg_text:
        raise SystemExit("[-] ERROR: wlan_hdd_cfg80211_get_channel() anchor not found in wlan_hdd_cfg80211.c")
    cfg_c.write_text(cfg_text.replace(old_get_chan, new_get_chan, 1))
    print("  [+] Hardened wlan_hdd_cfg80211_get_channel() (NULL wdev->netdev + SSR + monitor-only guard)")

# 4b. wlan_hdd_frame_inject.c: NULL wdev->netdev guard in all 3 vendor handlers
fi_c = Path("drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_frame_inject.c")
fi_text = fi_c.read_text()
old_fi_hdr = (
    "\tstruct hdd_context *hdd_ctx = wiphy_priv(wiphy);\n"
    "\tstruct hdd_adapter *adapter = WLAN_HDD_GET_PRIV_PTR(wdev->netdev);\n"
)
if old_fi_hdr in fi_text:
    # Replace each of the 3 netlink handlers cleanly
    for fn_name in (
        "hdd_frame_inject_netlink",
        "hdd_get_injection_stats_netlink",
        "hdd_reset_injection_stats_netlink",
    ):
        idx = fi_text.find(f"int {fn_name}(")
        if idx == -1:
            raise SystemExit(f"[-] ERROR: {fn_name} not found in wlan_hdd_frame_inject.c")
        next_idx = fi_text.find("\n\tif (!hdd_ctx || !adapter) {", idx)
        if next_idx == -1 or next_idx - idx > 1200:
            raise SystemExit(f"[-] ERROR: !hdd_ctx || !adapter check not found in {fn_name}")
        seg = fi_text[idx:next_idx + len("\n\tif (!hdd_ctx || !adapter) {")]
        seg_new = seg.replace(
            old_fi_hdr,
            "\tstruct hdd_context *hdd_ctx;\n"
            "\tstruct hdd_adapter *adapter;\n",
            1,
        ).replace(
            "\n\tif (!hdd_ctx || !adapter) {",
            "\n\tif (!wiphy || !wdev || !wdev->netdev) {\n"
            "\t\thdd_inject_err(\"Invalid wiphy or wireless_dev without netdev\");\n"
            "\t\treturn -EINVAL;\n"
            "\t}\n\n"
            "\thdd_ctx = wiphy_priv(wiphy);\n"
            "\tadapter = WLAN_HDD_GET_PRIV_PTR(wdev->netdev);\n"
            "\tif (!hdd_ctx || !adapter || adapter->magic != WLAN_HDD_ADAPTER_MAGIC) {",
            1,
        )
        fi_text = fi_text[:idx] + seg_new + fi_text[next_idx + len("\n\tif (!hdd_ctx || !adapter) {"):]
    fi_c.write_text(fi_text)
    print("  [+] Hardened 3 cfg80211 vendor handlers in wlan_hdd_frame_inject.c (NULL wdev->netdev guard)")

# 4c. wlan_hdd_wext.c: CFI-safe iw_handler signature + NULL dev & monitor-only guard
wext_c = Path("drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_wext.c")
wext_text = wext_c.read_text()
old_wext = (
    "static int hdd_wext_giwfreq(struct net_device *dev,\n"
    "\t\t\t    struct iw_request_info *info,\n"
    "\t\t\t    struct iw_freq *freq, char *extra)\n"
    "{\n"
    "\tstruct hdd_adapter *adapter = WLAN_HDD_GET_PRIV_PTR(dev);\n"
    "\tstruct hdd_station_ctx *sta_ctx;\n"
    "\tuint32_t chan_freq;\n"
    "\n"
    "\tif (!adapter)\n"
    "\t\treturn -EINVAL;\n"
    "\n"
    "\tchan_freq = adapter->mon_chan_freq;\n"
    "\n"
    "\tif (!chan_freq) {\n"
    "\t\tsta_ctx = WLAN_HDD_GET_STATION_CTX_PTR(adapter);\n"
    "\t\tif (sta_ctx)\n"
    "\t\t\tchan_freq = sta_ctx->ch_info.freq;\n"
    "\t}\n"
    "\n"
    "\tif (!chan_freq)\n"
    "\t\treturn -EINVAL;\n"
    "\n"
    "\tfreq->m = chan_freq;\n"
    "\tfreq->e = 6;\n"
    "\treturn 0;\n"
    "}\n"
    "\n"
    "/*\n"
    " * Standard wext handler table.  Only SIOCGIWFREQ is needed — tools like\n"
    " * aireplay-ng use it to determine the current channel.  Without this, the\n"
    " * driver's we_handler_def (num_standard=0) prevents cfg80211's wext compat\n"
    " * layer from ever being reached, causing \"channel -1\".\n"
    " */\n"
    "static const iw_handler we_standard[] = {\n"
    "\t[IW_IOCTL_IDX(SIOCGIWFREQ)] = (iw_handler)hdd_wext_giwfreq,\n"
    "};"
)
new_wext = (
    "static int hdd_wext_giwfreq(struct net_device *dev,\n"
    "\t\t\t    struct iw_request_info *info,\n"
    "\t\t\t    union iwreq_data *wrqu, char *extra)\n"
    "{\n"
    "\tstruct hdd_adapter *adapter;\n"
    "\tstruct hdd_station_ctx *sta_ctx;\n"
    "\tuint32_t chan_freq;\n"
    "\n"
    "\tif (!dev || !wrqu)\n"
    "\t\treturn -EINVAL;\n"
    "\n"
    "\tadapter = WLAN_HDD_GET_PRIV_PTR(dev);\n"
    "\tif (!adapter || adapter->magic != WLAN_HDD_ADAPTER_MAGIC)\n"
    "\t\treturn -EINVAL;\n"
    "\n"
    "\tif (adapter->device_mode != QDF_MONITOR_MODE &&\n"
    "\t    (!dev->ieee80211_ptr ||\n"
    "\t     dev->ieee80211_ptr->iftype != NL80211_IFTYPE_MONITOR))\n"
    "\t\treturn -EINVAL;\n"
    "\n"
    "\tchan_freq = adapter->mon_chan_freq;\n"
    "\n"
    "\tif (!chan_freq) {\n"
    "\t\tsta_ctx = WLAN_HDD_GET_STATION_CTX_PTR(adapter);\n"
    "\t\tif (sta_ctx)\n"
    "\t\t\tchan_freq = sta_ctx->ch_info.freq;\n"
    "\t}\n"
    "\n"
    "\tif (!chan_freq)\n"
    "\t\treturn -EINVAL;\n"
    "\n"
    "\twrqu->freq.m = chan_freq;\n"
    "\twrqu->freq.e = 6;\n"
    "\treturn 0;\n"
    "}\n"
    "\n"
    "/*\n"
    " * Standard wext handler table.  Only SIOCGIWFREQ is needed — tools like\n"
    " * aireplay-ng use it to determine the current channel.  Without this, the\n"
    " * driver's we_handler_def (num_standard=0) prevents cfg80211's wext compat\n"
    " * layer from ever being reached, causing \"channel -1\".\n"
    " */\n"
    "static const iw_handler we_standard[] = {\n"
    "\t[IW_IOCTL_IDX(SIOCGIWFREQ)] = hdd_wext_giwfreq,\n"
    "};"
)
if old_wext in wext_text:
    wext_c.write_text(wext_text.replace(old_wext, new_wext, 1))
    print("  [+] Hardened hdd_wext_giwfreq() in wlan_hdd_wext.c (CFI-safe + NULL dev + monitor-only guard)")

# 4d. wlan_hdd_rx_monitor.c: NULL dev guard before WLAN_HDD_GET_PRIV_PTR(dev)
rxm_c = Path("drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_rx_monitor.c")
rxm_text = rxm_c.read_text()
old_rxm = (
    "#ifdef FEATURE_FRAME_INJECTION_SUPPORT\n"
    "\tstruct hdd_adapter *adapter = WLAN_HDD_GET_PRIV_PTR(dev);\n"
    "#endif\n"
    "\n"
    "\thdd_enter_dev(dev);\n"
)
new_rxm = (
    "#ifdef FEATURE_FRAME_INJECTION_SUPPORT\n"
    "\tstruct hdd_adapter *adapter;\n"
    "#endif\n"
    "\n"
    "\tif (!dev || !soc)\n"
    "\t\treturn -EINVAL;\n"
    "\n"
    "#ifdef FEATURE_FRAME_INJECTION_SUPPORT\n"
    "\tadapter = WLAN_HDD_GET_PRIV_PTR(dev);\n"
    "#endif\n"
    "\n"
    "\thdd_enter_dev(dev);\n"
)
if old_rxm in rxm_text:
    rxm_c.write_text(rxm_text.replace(old_rxm, new_rxm))
    print("  [+] Hardened hdd_enable/disable_monitor_mode() in wlan_hdd_rx_monitor.c (NULL dev guard)")

# 4e. wlan_hdd_frame_inject_debug.c: NULL adapter->dev guard
fid_c = Path("drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_frame_inject_debug.c")
fid_text = fid_c.read_text()
fid_changed = False
if "if (!adapter || !g_injection_debugfs_root)" in fid_text:
    fid_text = fid_text.replace(
        "if (!adapter || !g_injection_debugfs_root)",
        "if (!adapter || !adapter->dev || !g_injection_debugfs_root)",
        1,
    )
    fid_changed = True
if 'hdd_info("Removed debugfs entries for %s", adapter->dev->name);' in fid_text:
    fid_text = fid_text.replace(
        'hdd_info("Removed debugfs entries for %s", adapter->dev->name);',
        'hdd_info("Removed debugfs entries for %s", adapter->dev ? adapter->dev->name : "unknown");',
        1,
    )
    fid_changed = True
if '"Frame Injection Statistics for %s:\\n", adapter->dev->name);' in fid_text:
    fid_text = fid_text.replace(
        '"Frame Injection Statistics for %s:\\n", adapter->dev->name);',
        '"Frame Injection Statistics for %s:\\n", adapter->dev ? adapter->dev->name : "unknown");',
        1,
    )
    fid_changed = True
if '"Frame Injection Configuration for %s:\\n", adapter->dev->name);' in fid_text:
    fid_text = fid_text.replace(
        '"Frame Injection Configuration for %s:\\n", adapter->dev->name);',
        '"Frame Injection Configuration for %s:\\n", adapter->dev ? adapter->dev->name : "unknown");',
        1,
    )
    fid_changed = True
if fid_changed:
    fid_c.write_text(fid_text)
    print("  [+] Hardened adapter->dev NULL checks in wlan_hdd_frame_inject_debug.c")

# 4f. wma_mgmt.c: never steal normal STA management TX desc_id == 0
wma_m = Path("drivers/staging/qcacld-3.0/core/wma/src/wma_mgmt.c")
wma_m_text = wma_m.read_text()
old_desc0 = "if (desc_id == 0 || WMA_IS_INJECTION_DESC_ID(desc_id)) {"
new_desc0 = "if (WMA_IS_INJECTION_DESC_ID(desc_id)) {"
if old_desc0 in wma_m_text:
    wma_m.write_text(wma_m_text.replace(old_desc0, new_desc0, 1))
    print("  [+] Fixed wma_mgmt.c: stopped swallowing normal Wi-Fi mgmt TX desc_id == 0")

# 4g. wma_frame_inject.c: eliminate reaper_work / delayed_work teardown race during Wi-Fi OFF/SSR
wma_fi = Path("drivers/staging/qcacld-3.0/core/wma/src/wma_frame_inject.c")
wma_fi_text = wma_fi.read_text()
old_deinit = (
    "\twma_debug(\"Deinitializing WMA injection queue\");\n"
    "\n"
    "\t/* Destroy hidden injection TX vdev if present */\n"
    "\twma_injection_destroy_tx_vdev(wma_handle);\n"
    "\n"
    "\t/* Cancel any pending work */\n"
    "\tqdf_cancel_work(&ctx->queue_work);\n"
    "\tqdf_flush_work(&ctx->queue_work);\n"
    "\t\n"
    "\t/* Cancel and destroy delayed work */\n"
    "\tqdf_delayed_work_stop_sync(&ctx->delayed_work);\n"
    "\tqdf_delayed_work_destroy(&ctx->delayed_work);\n"
    "\n"
    "\t/* Stop and destroy reaper timer */\n"
    "\tqdf_delayed_work_stop_sync(&ctx->reaper_work);\n"
    "\tqdf_delayed_work_destroy(&ctx->reaper_work);\n"
)
new_deinit = (
    "\twma_debug(\"Deinitializing WMA injection queue\");\n"
    "\n"
    "\t/* Mark uninitialized FIRST so reaper/delayed works cannot re-arm during teardown */\n"
    "\tctx->is_initialized = false;\n"
    "\n"
    "\t/* Destroy hidden injection TX vdev if present */\n"
    "\twma_injection_destroy_tx_vdev(wma_handle);\n"
    "\n"
    "\t/* Stop delayed/reaper works BEFORE canceling queue_work so they cannot re-schedule it */\n"
    "\tqdf_delayed_work_stop_sync(&ctx->reaper_work);\n"
    "\tqdf_delayed_work_destroy(&ctx->reaper_work);\n"
    "\n"
    "\tqdf_delayed_work_stop_sync(&ctx->delayed_work);\n"
    "\tqdf_delayed_work_destroy(&ctx->delayed_work);\n"
    "\n"
    "\t/* Cancel any pending work */\n"
    "\tqdf_cancel_work(&ctx->queue_work);\n"
    "\tqdf_flush_work(&ctx->queue_work);\n"
)
if old_deinit in wma_fi_text:
    wma_fi.write_text(wma_fi_text.replace(old_deinit, new_deinit, 1))
    print("  [+] Fixed wma_deinit_injection_queue() teardown race in wma_frame_inject.c")
PY

# [5/7] Append /data/local/nhsystem/firmware at the END of fw_path[] (preserve stock search order!)
echo "[5/7] Appending /data/local/nhsystem/firmware to drivers/base/firmware_loader/main.c fw_path[]"
python3 - <<'PY'
from pathlib import Path

fw_c = Path("drivers/base/firmware_loader/main.c")
text = fw_c.read_text()

# Clean up any legacy prepended entries if re-running on a previously patched tree
for legacy in (
    '\t"/data/local/nhsystem/firmware",\n',
    '\t"/vendor/firmware",\n',
    '\t"/system/etc/firmware",\n',
):
    text = text.replace(legacy, "")

if '"/data/local/nhsystem/firmware"' not in text:
    anchor = '\t"/lib/firmware"\n};'
    if anchor not in text:
        raise SystemExit('[-] ERROR: "/lib/firmware" end-of-fw_path[] anchor not found in drivers/base/firmware_loader/main.c')
    replacement = (
        '\t"/lib/firmware",\n'
        '\t"/data/local/nhsystem/firmware"\n'
        '};'
    )
    fw_c.write_text(text.replace(anchor, replacement, 1))
    print("  [+] Appended /data/local/nhsystem/firmware after /lib/firmware (stock search order preserved)")
else:
    fw_c.write_text(text)
    print("  [skip] firmware_loader fw_path[] already cleanly configured")
PY

# [6/7] Linux 4.19 + Clang 19 + CONFIG_CFI_CLANG + CONFIG_CC_WERROR compat fixes
echo "[6/7] Applying Linux 4.19 / Clang 19 / CFI / WERROR compatibility fixes"
python3 - <<'PY'
from pathlib import Path
import re

# 6a. ath6kl/txrx.c: fix CIP backport leak of Linux 6.2 timer_delete_sync()
p = Path("drivers/net/wireless/ath/ath6kl/txrx.c")
if p.exists():
    t = p.read_text()
    if "timer_delete_sync(" in t:
        p.write_text(t.replace("timer_delete_sync(", "del_timer_sync("))
        print("  [+] Fixed ath6kl/txrx.c timer_delete_sync -> del_timer_sync")

# 6b. ath6kl/main.c: fix -Werror,-Wparentheses-equality
p = Path("drivers/net/wireless/ath/ath6kl/main.c")
if p.exists():
    t = p.read_text()
    if "if ((vif->nw_type == INFRA_NETWORK))" in t:
        p.write_text(t.replace("if ((vif->nw_type == INFRA_NETWORK))", "if (vif->nw_type == INFRA_NETWORK)"))
        print("  [+] Fixed ath6kl/main.c parentheses-equality")

# 6c. peak_usb/pcan_usb_pro.c: fix Clang -Wvarargs (u8 -> int before ...)
p = Path("drivers/net/can/usb/peak_usb/pcan_usb_pro.c")
if p.exists():
    t = p.read_text()
    old = "static int pcan_msg_add_rec(struct pcan_usb_pro_msg *pm, u8 id, ...)"
    new = "static int pcan_msg_add_rec(struct pcan_usb_pro_msg *pm, int id, ...)"
    if old in t:
        p.write_text(t.replace(old, new, 1))
        print("  [+] Fixed pcan_usb_pro.c pcan_msg_add_rec(u8 -> int)")

# 6d. fs/nfs/read.c: fix readpage_async_filler prototype to match filler_t (void *, struct page *)
#     This is BOTH Clang 19 clean AND CONFIG_CFI_CLANG=y safe (unlike casting function pointers!).
p = Path("fs/nfs/read.c")
if p.exists():
    t = p.read_text()
    old = "readpage_async_filler(struct file *data, struct page *page)"
    new = "readpage_async_filler(void *data, struct page *page)"
    if old in t:
        p.write_text(t.replace(old, new, 1))
        print("  [+] Fixed fs/nfs/read.c readpage_async_filler(void *data) [CFI-safe]")

# 6e. fs/userfaultfd.c: fix LineageOS/crDroid 4.19 CIP backport typo mmap_locked -> mmap_lock
p = Path("fs/userfaultfd.c")
if p.exists():
    t = p.read_text()
    if "mm->mmap_locked" in t:
        p.write_text(t.replace("mm->mmap_locked", "mm->mmap_lock"))
        print("  [+] Fixed fs/userfaultfd.c mm->mmap_locked -> mm->mmap_lock")

# 6f. include/linux/sunrpc/clnt.h + net/sunrpc/clnt.c: add cl_softerr / RPC_CLNT_CREATE_SOFTERR if missing
#     (required by NFS v4/v3 CIP backports in LineageOS 4.19.325)
clnt_h = Path("include/linux/sunrpc/clnt.h")
clnt_c = Path("net/sunrpc/clnt.c")
if clnt_h.exists() and clnt_c.exists():
    ht = clnt_h.read_text()
    if "cl_softerr" not in ht:
        if "cl_softrtry : 1," in ht:
            ht = ht.replace(
                "cl_softrtry : 1,/* soft timeouts */\n",
                "cl_softrtry : 1,/* soft timeouts */\n\t\t\t\tcl_softerr  : 1,/* Timeouts return errors */\n",
                1,
            )
        if "RPC_CLNT_CREATE_SOFTERR" not in ht and "RPC_CLNT_CREATE_NO_RETRANS_TIMEOUT" in ht:
            ht = re.sub(
                r'(#define RPC_CLNT_CREATE_NO_RETRANS_TIMEOUT[^\n]*\n)',
                r'\1#define RPC_CLNT_CREATE_SOFTERR\t\t(1UL << 10)\n',
                ht,
                count=1,
            )
        clnt_h.write_text(ht)
        ct = clnt_c.read_text()
        ct = ct.replace(
            "\tif (args->flags & RPC_CLNT_CREATE_HARDRTRY)\n\t\tclnt->cl_softrtry = 0;\n",
            "\tif (args->flags & (RPC_CLNT_CREATE_HARDRTRY|RPC_CLNT_CREATE_SOFTERR)) {\n"
            "\t\tclnt->cl_softrtry = 0;\n"
            "\t\tif (args->flags & RPC_CLNT_CREATE_SOFTERR)\n"
            "\t\t\tclnt->cl_softerr = 1;\n"
            "\t}\n",
            1,
        )
        ct = ct.replace(
            "\tnew->cl_softrtry = clnt->cl_softrtry;\n",
            "\tnew->cl_softrtry = clnt->cl_softrtry;\n\tnew->cl_softerr = clnt->cl_softerr;\n",
            1,
        )
        clnt_c.write_text(ct)
        print("  [+] Added SUNRPC cl_softerr / RPC_CLNT_CREATE_SOFTERR")

# 6g. drivers/mmc/core/quirks.h: ensure SDIO_DEVICE_ID_MARVELL_8887_WLAN matches sdio_ids.h
p = Path("drivers/mmc/core/quirks.h")
sdio = Path("include/linux/mmc/sdio_ids.h")
if p.exists() and sdio.exists():
    if "SDIO_DEVICE_ID_MARVELL_8887_WLAN" in sdio.read_text():
        t = p.read_text()
        if "SDIO_DEVICE_ID_MARVELL_8887WLAN" in t:
            p.write_text(t.replace("SDIO_DEVICE_ID_MARVELL_8887WLAN", "SDIO_DEVICE_ID_MARVELL_8887_WLAN"))
            print("  [+] Synced SDIO_DEVICE_ID_MARVELL_8887_WLAN in drivers/mmc/core/quirks.h")

# 6h. include/linux/build_bug.h: backport static_assert() if absent (Linux 4.19.157 / TropsPK)
p = Path("include/linux/build_bug.h")
if p.exists():
    t = p.read_text()
    if "#define static_assert(" not in t:
        anchor = "#endif\t/* _LINUX_BUILD_BUG_H */"
        fallback_anchor = "#endif /* _LINUX_BUILD_BUG_H */"
        snippet = (
            "\n#ifndef static_assert\n"
            "#define static_assert(expr, ...) __static_assert(expr, ##__VA_ARGS__, #expr)\n"
            "#define __static_assert(expr, msg, ...) _Static_assert(expr, msg)\n"
            "#endif\n\n"
        )
        if anchor in t:
            p.write_text(t.replace(anchor, snippet + anchor, 1))
        elif fallback_anchor in t:
            p.write_text(t.replace(fallback_anchor, snippet + fallback_anchor, 1))
        else:
            p.write_text(t + snippet)
        print("  [+] Backported static_assert() macro into include/linux/build_bug.h (4.19.157 compat)")
PY

# Append -Wno-error to NetHunter driver Makefiles so Clang 19 + CONFIG_CC_WERROR=y
# (LineageOS / crDroid / Luk) builds external/legacy wireless, BT, CAN, SDR, FS drivers cleanly.
for mk in \
  drivers/net/wireless/realtek/rtw88/Makefile \
  drivers/net/wireless/realtek/rtl818x/rtl8187/Makefile \
  drivers/net/wireless/realtek/rtl8xxxu/Makefile \
  drivers/net/wireless/ath/ath9k/Makefile \
  drivers/net/wireless/ath/carl9170/Makefile \
  drivers/net/wireless/ath/ath6kl/Makefile \
  drivers/net/wireless/mediatek/mt76/Makefile \
  drivers/net/wireless/mediatek/mt7601u/Makefile \
  drivers/net/wireless/ralink/rt2x00/Makefile \
  drivers/net/wireless/zydas/zd1211rw/Makefile \
  drivers/net/can/usb/peak_usb/Makefile \
  drivers/net/can/usb/Makefile \
  drivers/bluetooth/Makefile \
  drivers/media/usb/hackrf/Makefile \
  drivers/media/usb/airspy/Makefile \
  drivers/media/usb/msi2500/Makefile \
  drivers/media/usb/dvb-usb-v2/Makefile \
  fs/nfs/Makefile \
  fs/nfsd/Makefile \
  fs/cifs/Makefile \
  fs/ntfs/Makefile \
  net/sunrpc/Makefile \
  net/mac80211/Makefile \
  net/wireless/Makefile; do
  if [ -f "$mk" ] && ! grep -q '\-Wno-error' "$mk"; then
    printf '\nccflags-y += -Wno-error\n' >> "$mk"
  fi
done
# Also ensure qcacld-3.0 frame injection files build cleanly under Clang 19 -Werror
if ! grep -q 'wlan_hdd_frame_inject.o.*-Wno-error' drivers/staging/qcacld-3.0/Kbuild; then
  cat >> drivers/staging/qcacld-3.0/Kbuild <<'EOF'

CFLAGS_wlan_hdd_frame_inject.o += -Wno-error
CFLAGS_wlan_hdd_frame_inject_debug.o += -Wno-error
CFLAGS_wlan_hdd_frame_validate.o += -Wno-error
CFLAGS_wlan_hdd_inject_security.o += -Wno-error
CFLAGS_wma_frame_inject.o += -Wno-error
EOF
fi
echo "  [+] Applied -Wno-error guards to NetHunter driver Makefiles (CONFIG_CC_WERROR safe)"

# [7/7] Strict post-apply assertions & hook-integrity guard
echo "[7/7] Running post-apply assertions & SUSFS/KSU hook integrity guard..."
sha256sum "${GUARD_FILES[@]}" > "$GUARD_AFTER"
if ! diff -u "$GUARD_BEFORE" "$GUARD_AFTER"; then
  echo "[-] FATAL: NetHunter patcher unexpectedly modified a SUSFS/KSU hook-critical file!" >&2
  exit 1
fi
echo "  [PASS] 9/9 SUSFS/KSU/VFS hook-critical files untouched (SHA-256 identical)"

test -f drivers/net/wireless/realtek/rtw88/main.c
test -f drivers/net/can/usb-can-2-module/hlcan.c
test -f drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_frame_inject.c
test -f drivers/staging/qcacld-3.0/core/wma/src/wma_frame_inject.c
test -L drivers/staging/qcacld-3.0/inc/wlan_hdd_frame_inject.h
grep -q "Don't overwrite QoS header in monitor mode" net/mac80211/tx.c
grep -q '0x2357' drivers/bluetooth/btusb.c
grep -q 'htc_connect_service_hst' drivers/net/wireless/ath/ath9k/htc_hst.h
grep -q '"/data/local/nhsystem/firmware"' drivers/base/firmware_loader/main.c
grep -q 'CONFIG_RTW88' drivers/net/wireless/realtek/Makefile
grep -q 'usb-can-2-module/' drivers/net/can/Makefile
grep -q 'Ignoring framework wifi OFF while monitor mode is active' drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_main.c
grep -q 'FEATURE_FRAME_INJECTION_SUPPORT' drivers/staging/qcacld-3.0/configs/qca6390_defconfig
grep -q 'static int __wlan_hdd_cfg80211_get_channel(' drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_cfg80211.c
grep -q 'if (!wiphy || !wdev || !wdev->netdev)' drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_frame_inject.c
grep -q 'union iwreq_data \*wrqu' drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_wext.c
grep -q 'if (!dev || !soc)' drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_rx_monitor.c
grep -q 'if (!adapter || !adapter->dev || !g_injection_debugfs_root)' drivers/staging/qcacld-3.0/core/hdd/src/wlan_hdd_frame_inject_debug.c
if grep -q 'desc_id == 0 || WMA_IS_INJECTION_DESC_ID' drivers/staging/qcacld-3.0/core/wma/src/wma_mgmt.c; then
  echo "[-] FATAL: wma_mgmt.c still swallows normal STA mgmt desc_id == 0!" >&2
  exit 1
fi
if grep -q '"/vendor/firmware"' drivers/base/firmware_loader/main.c; then
  echo "[-] FATAL: drivers/base/firmware_loader/main.c still has prepended /vendor/firmware in fw_path[]!" >&2
  exit 1
fi

echo "[+] apply_nethunter_419 completed successfully!"
