#!/usr/bin/env bash
# ==============================================================================
# apply_lz4_419.sh
# Upgrade Linux 4.19 (NonGKI OP8) LZ4/LZ4HC to upstream 1.10.0 + ARMv8 NEON
# acceleration (sourced from https://github.com/Numbersf/lz4_oplus).
#
# Key Linux 4.19 NonGKI adaptations:
#   1) lz4armv8.S: unconditionally use w6/x6 instead of w18/x18 to avoid
#      clobbering Shadow Call Stack register x18 (CONFIG_SHADOW_CALL_STACK=y).
#   2) lz4armv8.S: define SYM_FUNC_START / SYM_FUNC_END / SYM_INNER_LABEL
#      compatibility macros missing in Linux 4.19 include/linux/linkage.h.
#   3) lib/lz4/lz4.c: ensure <linux/errno.h> is included (-EIO) and export
#      LZ4_compressBound.
#   4) lib/lz4/Makefile: append -Wno-error for CONFIG_CC_WERROR=y kernels (luk).
#   5) fs/incfs/data_mgmt.c: support both multi-line (LOS/crDroid/luk) and
#      single-line (TropsPK) LZ4_decompress_safe call patterns.
#
# Usage (run inside kernel root directory device_kernel/):
#   bash apply_lz4_419.sh [path_to_cloned_lz4_oplus]
# ==============================================================================
set -euo pipefail

LZ4_REPO="${1:-}"
TMP_CLONE=""

cleanup() {
  if [ -n "$TMP_CLONE" ] && [ -d "$TMP_CLONE" ]; then
    rm -rf "$TMP_CLONE"
  fi
}
trap cleanup EXIT

if [ -z "$LZ4_REPO" ]; then
  TMP_CLONE="$(mktemp -d)"
  echo "[i] Cloning https://github.com/Numbersf/lz4_oplus.git (--depth=1)..."
  git clone --depth=1 https://github.com/Numbersf/lz4_oplus.git "$TMP_CLONE/lz4_oplus"
  LZ4_REPO="$TMP_CLONE/lz4_oplus"
fi

if [ ! -d "$LZ4_REPO/lib/lz4" ] || [ ! -f "$LZ4_REPO/include/linux/lz4.h" ]; then
  echo "[-] ERROR: invalid lz4_oplus directory: $LZ4_REPO" >&2
  exit 1
fi

if [ -d "$LZ4_REPO/.git" ]; then
  echo "[i] lz4_oplus HEAD: $(git -C "$LZ4_REPO" rev-parse HEAD) ($(git -C "$LZ4_REPO" log -1 --format='%s'))"
fi

if [ ! -d "lib/lz4" ] || [ ! -f "include/linux/lz4.h" ]; then
  echo "[-] ERROR: must be run from Linux kernel root directory (lib/lz4 missing)" >&2
  exit 1
fi

echo "=== apply_lz4_419: upgrading LZ4/LZ4HC to 1.10.0 + ARMv8 NEON ==="

# [1/5] Replace lib/lz4/
echo "[1/5] Replacing lib/lz4/"
for OLD in \
  lib/lz4/lz4_compress.c \
  lib/lz4/lz4_decompress.c \
  lib/lz4/lz4defs.h \
  lib/lz4/lz4hc_compress.c; do
  if [ -f "$OLD" ]; then
    rm -f "$OLD"
    echo "  removed legacy file: $OLD"
  fi
done

if [ -d "fs/f2fs/lz4armv8" ]; then
  rm -rf "fs/f2fs/lz4armv8"
  echo "  removed legacy dir: fs/f2fs/lz4armv8/"
fi

mkdir -p lib/lz4/lz4armv8
for F in \
  lib/lz4/lz4.c \
  lib/lz4/lz4.h \
  lib/lz4/lz4hc.c \
  lib/lz4/lz4hc.h \
  lib/lz4/Makefile \
  lib/lz4/lz4armv8/lz4accel.c \
  lib/lz4/lz4armv8/lz4accel.h \
  lib/lz4/lz4armv8/lz4armv8.S; do
  cp -f "${LZ4_REPO}/${F}" "${F}"
done

# Linux 4.19 adaptation: lz4armv8.S
# - Define SYM_FUNC_* / SYM_INNER_LABEL (added in Linux 5.5)
# - Unconditionally use w6/x6 instead of w18/x18 (SCS register on arm64!)
python3 - <<'PY'
from pathlib import Path
import re

path = Path("lib/lz4/lz4armv8/lz4armv8.S")
text = path.read_text()

macro_block = """#include <linux/version.h>

#ifndef SYM_FUNC_START
#define SYM_FUNC_START(name) ENTRY(name)
#endif
#ifndef SYM_FUNC_END
#define SYM_FUNC_END(name) ENDPROC(name)
#endif
#ifndef SYM_INNER_LABEL
#define SYM_INNER_LABEL(name, linkage) name:
#endif"""

if "SYM_FUNC_START(name) ENTRY(name)" not in text:
    new_text, count = re.subn(r'^#include <linux/version\.h>\s*$', macro_block, text, count=1, flags=re.M)
    if count != 1:
        raise SystemExit("[-] ERROR: failed to find #include <linux/version.h> in lz4armv8.S")
    text = new_text

old_x18_pattern = re.compile(
    r'#if LINUX_VERSION_CODE >= KERNEL_VERSION\(5, 4, 0\)\s*'
    r'#define w_tmp_match_length\s+w6\s*'
    r'#define tmp_match_length\s+x6\s*'
    r'#else\s*'
    r'#define w_tmp_match_length\s+w18\s*'
    r'#define tmp_match_length\s+x18\s*'
    r'#endif',
    re.M,
)
replacement = (
    "/* Always use w6/x6 to preserve x18 (Shadow Call Stack register on 4.19 arm64) */\n"
    "#define w_tmp_match_length\tw6\n"
    "#define tmp_match_length\tx6"
)
if "w18" in text or "x18" in text:
    new_text, count = old_x18_pattern.subn(replacement, text)
    if count != 1:
        raise SystemExit("[-] ERROR: failed to replace x18/w18 block in lz4armv8.S")
    text = new_text

path.write_text(text)
print("[+] Patched lib/lz4/lz4armv8/lz4armv8.S (4.19 linkage macros + SCS-safe x6/w6)")
PY

# Linux 4.19 adaptation: lib/lz4/lz4.c (<linux/errno.h> + EXPORT_SYMBOL(LZ4_compressBound))
python3 - <<'PY'
from pathlib import Path
import re

path = Path("lib/lz4/lz4.c")
text = path.read_text()

if "#include <linux/errno.h>" not in text:
    new_text, count = re.subn(
        r'^(#include <linux/types\.h>)$',
        r'\1\n#include <linux/errno.h>',
        text,
        count=1,
        flags=re.M,
    )
    if count != 1:
        raise SystemExit("[-] ERROR: failed to insert <linux/errno.h> in lib/lz4/lz4.c")
    text = new_text
    print("[+] Added #include <linux/errno.h> to lib/lz4/lz4.c")

if "EXPORT_SYMBOL(LZ4_compressBound);" not in text:
    new_text, count = re.subn(
        r'(int LZ4_compressBound\(int isize\)\s*\{\s*return LZ4_COMPRESSBOUND\(isize\);\s*\})',
        r'\1\nEXPORT_SYMBOL(LZ4_compressBound);',
        text,
        count=1,
    )
    if count != 1:
        raise SystemExit("[-] ERROR: failed to export LZ4_compressBound in lib/lz4/lz4.c")
    text = new_text
    print("[+] Added EXPORT_SYMBOL(LZ4_compressBound) to lib/lz4/lz4.c")

path.write_text(text)
PY

# Linux 4.19 adaptation: lib/lz4/Makefile (-Wno-error for CONFIG_CC_WERROR kernels)
if ! grep -q '\-Wno-error' lib/lz4/Makefile; then
  printf '\nccflags-y += -Wno-error\n' >> lib/lz4/Makefile
  echo "[+] Appended -Wno-error to lib/lz4/Makefile"
fi

# [2/5] Replace include/linux/lz4.h
echo "[2/5] Updating include/linux/lz4.h"
cp -f "${LZ4_REPO}/include/linux/lz4.h" include/linux/lz4.h

# [3/5] Patch crypto/lz4.c and crypto/lz4hc.c for ARM64 NEON decompression
echo "[3/5] Patching crypto/lz4.c and crypto/lz4hc.c"
for FILE in crypto/lz4.c crypto/lz4hc.c; do
  if [ ! -f "$FILE" ]; then
    echo "  [skip] $FILE not present"
    continue
  fi
  if grep -q 'LZ4_arm64_decompress_safe' "$FILE"; then
    echo "  [skip] $FILE already patched"
    continue
  fi
  perl -i -pe '
    if (/\tint out_len = LZ4_decompress_safe\(src, dst, slen, \*dlen\);/) {
      $_ = "\tint out_len;\n\n"
         . "#if defined(CONFIG_ARM64) && defined(CONFIG_KERNEL_MODE_NEON)\n"
         . "\tout_len = LZ4_arm64_decompress_safe(src, dst, slen, *dlen, false);\n"
         . "#else\n"
         . "\tout_len = LZ4_decompress_safe(src, dst, slen, *dlen);\n"
         . "#endif\n";
    }
  ' "$FILE"
  grep -q 'LZ4_arm64_decompress_safe' "$FILE" || {
    echo "[-] ERROR: failed to patch ARM64 NEON branch into $FILE" >&2
    exit 1
  }
  echo "[+] Patched $FILE"
done

# [4/5] Clean stale lz4armv8 references in fs/f2fs/ if present
echo "[4/5] Cleaning stale lz4armv8 references in fs/f2fs/"
if [ -f "fs/f2fs/Makefile" ] && grep -q 'lz4armv8' fs/f2fs/Makefile; then
  perl -i -0777 -pe '
    s/\nifeq \(\$\(CONFIG_F2FS_FS_COMPRESSION_FIXED_OUTPUT\),y\)\nf2fs-\$\(CONFIG_ARM64\) \+= \$\(addprefix lz4armv8\/,.*?\)\nendif//gs;
    s/\nf2fs-\$\(CONFIG_ARM64\) \+= \$\(addprefix lz4armv8\/,.*\)//g;
  ' fs/f2fs/Makefile
  if grep -q 'lz4armv8' fs/f2fs/Makefile; then
    echo "[-] ERROR: failed to remove lz4armv8 from fs/f2fs/Makefile" >&2
    exit 1
  fi
  echo "[+] Cleaned fs/f2fs/Makefile"
else
  echo "  [skip] fs/f2fs/Makefile has no lz4armv8 entries"
fi

if [ -f "fs/f2fs/compress.c" ] && grep -q 'lz4armv8/lz4accel.h' fs/f2fs/compress.c; then
  sed -i '/#include "lz4armv8\/lz4accel\.h"/d' fs/f2fs/compress.c
  echo "[+] Cleaned fs/f2fs/compress.c"
else
  echo "  [skip] fs/f2fs/compress.c has no lz4armv8 include"
fi

# [5/5] Patch fs/incfs/data_mgmt.c (handles both multi-line and TropsPK single-line forms)
echo "[5/5] Patching fs/incfs/data_mgmt.c"
INCFS="fs/incfs/data_mgmt.c"
if [ -f "$INCFS" ]; then
  if ! grep -q 'LZ4_arm64_decompress_safe' "$INCFS"; then
    python3 - <<'PY'
from pathlib import Path
import re

path = Path("fs/incfs/data_mgmt.c")
text = path.read_text()

# Pattern A: LOS / crDroid / luk (two-line assignment)
pat_multi = re.compile(
    r'([ \t]+)result = LZ4_decompress_safe\(src\.data, dst\.data, src\.len,\s*\n\s*dst\.len\);'
)
# Pattern B: TropsPK (single-line declaration + assignment)
pat_single = re.compile(
    r'([ \t]+)int result = LZ4_decompress_safe\(src\.data, dst\.data, src\.len, dst\.len\);'
)

if pat_multi.search(text):
    text = pat_multi.sub(
        r'#if defined(CONFIG_ARM64) && defined(CONFIG_KERNEL_MODE_NEON)\n'
        r'\1result = LZ4_arm64_decompress_safe(src.data, dst.data, src.len, dst.len, false);\n'
        r'#else\n'
        r'\1result = LZ4_decompress_safe(src.data, dst.data, src.len, dst.len);\n'
        r'#endif',
        text,
        count=1,
    )
    print("[+] Patched fs/incfs/data_mgmt.c (multi-line NEON branch)")
elif pat_single.search(text):
    text = pat_single.sub(
        r'\1int result;\n\n'
        r'#if defined(CONFIG_ARM64) && defined(CONFIG_KERNEL_MODE_NEON)\n'
        r'\1result = LZ4_arm64_decompress_safe(src.data, dst.data, src.len, dst.len, false);\n'
        r'#else\n'
        r'\1result = LZ4_decompress_safe(src.data, dst.data, src.len, dst.len);\n'
        r'#endif',
        text,
        count=1,
    )
    print("[+] Patched fs/incfs/data_mgmt.c (single-line NEON branch)")
else:
    raise SystemExit("[-] ERROR: unrecognized LZ4_decompress_safe call in fs/incfs/data_mgmt.c")

path.write_text(text)
PY
  else
    echo "  [skip] $INCFS LZ4 NEON branch already present"
  fi

  if grep -q 'schedule_delayed_work(&log->ml_wakeup_work,' "$INCFS"; then
    sed -i 's/schedule_delayed_work(\&log->ml_wakeup_work,/queue_delayed_work(system_power_efficient_wq, \&log->ml_wakeup_work,/' "$INCFS"
    echo "[+] Replaced schedule_delayed_work with queue_delayed_work(system_power_efficient_wq, ...) in $INCFS"
  fi
else
  echo "  [skip] $INCFS not present"
fi

# Strict post-apply assertions
echo "[+] Running post-apply assertions..."
test -f lib/lz4/lz4.c
test -f lib/lz4/lz4hc.c
test -f lib/lz4/lz4armv8/lz4armv8.S
if grep -vE '^[[:space:]]*(/\*|\*|//)' lib/lz4/lz4armv8/lz4armv8.S | grep -qE '\b(w18|x18)\b'; then
  echo "[-] ERROR: SCS register w18/x18 still referenced in lib/lz4/lz4armv8/lz4armv8.S!" >&2
  exit 1
fi
grep -q 'SYM_FUNC_START' lib/lz4/lz4armv8/lz4armv8.S
grep -q 'ENTRY(name)' lib/lz4/lz4armv8/lz4armv8.S
grep -q 'lib/lz4/lz4.h' include/linux/lz4.h
grep -q 'LZ4_arm64_decompress_safe' crypto/lz4.c
grep -q 'LZ4_arm64_decompress_safe' crypto/lz4hc.c
if [ -f "$INCFS" ]; then
  grep -q 'LZ4_arm64_decompress_safe' "$INCFS"
fi
grep -q 'EXPORT_SYMBOL(LZ4_compressBound);' lib/lz4/lz4.c

echo "[+] apply_lz4_419 completed successfully!"
