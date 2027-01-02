#!/usr/bin/env bash
# ==============================================================================
# apply_zram_algos_419.sh
# Integrate LZ4K, LZ4KD, LZ4K_OPLUS and expose all Linux 4.19 ZRAM algorithms
# (lzo, lz4, lz4hc, lz4k, lz4k_oplus, lz4kd, deflate, 842, zstd).
#
# Sources: https://github.com/SukiSU-Nova/SukiSU_patch (other/zram/)
#
# Key Linux 4.19 NonGKI adaptations:
#   1) Do NOT port GKI kernel/module.c blacklist/bad_version hacks (ZRAM is =y).
#   2) Do NOT add lzo-rle (introduced in Linux 5.1; 4.19 only has lzo).
#   3) Use subsys_initcall() in crypto/lz4kd.c and lib/lz4k_oplus/lz4k.c so
#      all built-in crypto algorithms register before ZRAM device_initcall.
#   4) Append -Wno-error to lib/lz4k*, lib/lz4k_oplus Makefiles for
#      CONFIG_CC_WERROR=y kernels (luk); drop GCOV_PROFILE := y from lz4k_oplus.
#   5) Leave CONFIG_ZRAM (select CRYPTO_LZO), CONFIG_HYBRIDSWAP, and
#      CONFIG_OPLUS_ZRAM_OPT untouched.
#
# Usage (run inside kernel root directory device_kernel/):
#   bash apply_zram_algos_419.sh [path_to_cloned_SukiSU_patch]
# ==============================================================================
set -euo pipefail

SUKISU_PATCH_REPO="${1:-}"
TMP_CLONE=""

cleanup() {
  if [ -n "$TMP_CLONE" ] && [ -d "$TMP_CLONE" ]; then
    rm -rf "$TMP_CLONE"
  fi
}
trap cleanup EXIT

if [ -z "$SUKISU_PATCH_REPO" ]; then
  TMP_CLONE="$(mktemp -d)"
  echo "[i] Cloning https://github.com/SukiSU-Nova/SukiSU_patch.git (--depth=1)..."
  git clone --depth=1 https://github.com/SukiSU-Nova/SukiSU_patch.git "$TMP_CLONE/SukiSU_patch"
  SUKISU_PATCH_REPO="$TMP_CLONE/SukiSU_patch"
fi

ZRAM_SRC="${SUKISU_PATCH_REPO}/other/zram"
if [ ! -d "${ZRAM_SRC}/lz4k" ] || [ ! -d "${ZRAM_SRC}/lz4k_oplus" ]; then
  echo "[-] ERROR: invalid SukiSU_patch directory: $SUKISU_PATCH_REPO" >&2
  exit 1
fi

if [ -d "$SUKISU_PATCH_REPO/.git" ]; then
  echo "[i] SukiSU_patch HEAD: $(git -C "$SUKISU_PATCH_REPO" rev-parse HEAD) ($(git -C "$SUKISU_PATCH_REPO" log -1 --format='%s'))"
fi

if [ ! -f "drivers/block/zram/zcomp.c" ] || [ ! -f "drivers/block/zram/zram_drv.c" ]; then
  echo "[-] ERROR: must be run from Linux kernel root directory (drivers/block/zram missing)" >&2
  exit 1
fi

echo "=== apply_zram_algos_419: integrating LZ4K / LZ4KD / LZ4K_OPLUS & ZRAM choice ==="

# [1/7] Copy algorithm sources
echo "[1/7] Copying lz4k, lz4kd, lz4k_oplus sources"
cp -rf "${ZRAM_SRC}/lz4k/include/linux/"* include/linux/
cp -rf "${ZRAM_SRC}/lz4k/lib/"* lib/
cp -rf "${ZRAM_SRC}/lz4k/crypto/"* crypto/
rm -rf lib/lz4k_oplus
cp -rf "${ZRAM_SRC}/lz4k_oplus" lib/lz4k_oplus

# [2/7] Fix built-in initcall order & Makefiles
echo "[2/7] Adapting initcalls and Makefiles for built-in 4.19"
sed -i 's/^module_init(lz4kd_mod_init);$/subsys_initcall(lz4kd_mod_init);/' crypto/lz4kd.c
sed -i 's/^module_init(lz4k_oplus_mod_init);$/subsys_initcall(lz4k_oplus_mod_init);/' lib/lz4k_oplus/lz4k.c

# Drop GCOV_PROFILE := y (unnecessary instrumentation, can conflict with flags/WERROR)
sed -i '/^GCOV_PROFILE[[:space:]]*:=/d' lib/lz4k_oplus/Makefile

for mk in lib/lz4k/Makefile lib/lz4kd/Makefile lib/lz4k_oplus/Makefile; do
  if ! grep -q '\-Wno-error' "$mk"; then
    printf '\nccflags-y += -Wno-error\n' >> "$mk"
  fi
done

# [3/7] Wire lib/Kconfig and lib/Makefile
echo "[3/7] Wiring lib/Kconfig and lib/Makefile"
python3 - <<'PY'
from pathlib import Path
import re

kpath = Path("lib/Kconfig")
ktext = kpath.read_text()

if 'source "lib/lz4k_oplus/Kconfig"' not in ktext:
    if 'config BINARY_PRINTF' in ktext:
        ktext = re.sub(
            r'^(config BINARY_PRINTF\n\tdef_bool n\n)',
            r'\1\nsource "lib/lz4k_oplus/Kconfig"\n',
            ktext,
            count=1,
            flags=re.M,
        )
    else:
        idx = ktext.rfind("endmenu")
        if idx == -1:
            raise SystemExit("[-] ERROR: cannot place lz4k_oplus/Kconfig in lib/Kconfig")
        ktext = ktext[:idx] + 'source "lib/lz4k_oplus/Kconfig"\n\n' + ktext[idx:]

if "config LZ4K_COMPRESS" not in ktext:
    insert_block = (
        "\nconfig LZ4K_COMPRESS\n\ttristate\n"
        "\nconfig LZ4K_DECOMPRESS\n\ttristate\n"
        "\nconfig LZ4KD_COMPRESS\n\ttristate\n"
        "\nconfig LZ4KD_DECOMPRESS\n\ttristate\n"
    )
    new_text, count = re.subn(
        r'(config LZ4_DECOMPRESS\n\ttristate\n)',
        r'\1' + insert_block,
        ktext,
        count=1,
    )
    if count != 1:
        raise SystemExit("[-] ERROR: anchor 'config LZ4_DECOMPRESS' not found in lib/Kconfig")
    ktext = new_text

kpath.write_text(ktext)

mpath = Path("lib/Makefile")
mtext = mpath.read_text()
if "lz4k_oplus/" not in mtext:
    add_lines = (
        "obj-$(CONFIG_LZ4K_COMPRESS) += lz4k/\n"
        "obj-$(CONFIG_LZ4K_DECOMPRESS) += lz4k/\n"
        "obj-$(CONFIG_LZ4KD_COMPRESS) += lz4kd/\n"
        "obj-$(CONFIG_LZ4KD_DECOMPRESS) += lz4kd/\n"
        "obj-$(CONFIG_CRYPTO_LZ4K_OPLUS) += lz4k_oplus/\n"
    )
    new_text, count = re.subn(
        r'^(obj-\$\(CONFIG_LZ4_DECOMPRESS\) \+= lz4/\n)',
        r'\1' + add_lines,
        mtext,
        count=1,
        flags=re.M,
    )
    if count != 1:
        raise SystemExit("[-] ERROR: anchor 'obj-$(CONFIG_LZ4_DECOMPRESS) += lz4/' not found in lib/Makefile")
    mtext = new_text
    mpath.write_text(mtext)
PY

# [4/7] Wire crypto/Kconfig and crypto/Makefile
echo "[4/7] Wiring crypto/Kconfig and crypto/Makefile"
python3 - <<'PY'
from pathlib import Path
import re

kpath = Path("crypto/Kconfig")
ktext = kpath.read_text()
if "config CRYPTO_LZ4K" not in ktext:
    insert_block = (
        "\nconfig CRYPTO_LZ4K\n"
        '\ttristate "LZ4K compression algorithm"\n'
        "\tselect CRYPTO_ALGAPI\n"
        "\tselect CRYPTO_ACOMP2\n"
        "\tselect LZ4K_COMPRESS\n"
        "\tselect LZ4K_DECOMPRESS\n"
        "\thelp\n"
        "\t  This is the LZ4K compression algorithm.\n"
        "\nconfig CRYPTO_LZ4KD\n"
        '\ttristate "LZ4KD compression algorithm"\n'
        "\tselect CRYPTO_ALGAPI\n"
        "\tselect CRYPTO_ACOMP2\n"
        "\tselect LZ4KD_COMPRESS\n"
        "\tselect LZ4KD_DECOMPRESS\n"
        "\thelp\n"
        "\t  This is the LZ4KD compression algorithm.\n"
    )
    new_text, count = re.subn(
        r'(config CRYPTO_LZ4\n(?:(?!(?:config |endif)).*\n)*?\thelp\n(?:\t  .*\n)+)',
        r'\1' + insert_block,
        ktext,
        count=1,
    )
    if count != 1:
        raise SystemExit("[-] ERROR: anchor 'config CRYPTO_LZ4' not found in crypto/Kconfig")
    kpath.write_text(new_text)

mpath = Path("crypto/Makefile")
mtext = mpath.read_text()
if "lz4kd.o" not in mtext:
    add_lines = (
        "obj-$(CONFIG_CRYPTO_LZ4K) += lz4k.o\n"
        "obj-$(CONFIG_CRYPTO_LZ4KD) += lz4kd.o\n"
    )
    new_text, count = re.subn(
        r'^(obj-\$\(CONFIG_CRYPTO_LZ4HC\) \+= lz4hc\.o\n)',
        r'\1' + add_lines,
        mtext,
        count=1,
        flags=re.M,
    )
    if count != 1:
        raise SystemExit("[-] ERROR: anchor 'obj-$(CONFIG_CRYPTO_LZ4HC) += lz4hc.o' not found in crypto/Makefile")
    mpath.write_text(new_text)
PY

# [5/7] Update drivers/block/zram/zcomp.c (NO lzo-rle on Linux 4.19)
echo "[5/7] Updating drivers/block/zram/zcomp.c"
python3 - <<'PY'
from pathlib import Path
import re

path = Path("drivers/block/zram/zcomp.c")
text = path.read_text()

if '"lz4k_oplus"' not in text:
    extra = (
        "#if IS_ENABLED(CONFIG_CRYPTO_LZ4K)\n"
        '\t"lz4k",\n'
        "#endif\n"
        "#if IS_ENABLED(CONFIG_CRYPTO_LZ4K_OPLUS)\n"
        '\t"lz4k_oplus",\n'
        "#endif\n"
        "#if IS_ENABLED(CONFIG_CRYPTO_LZ4KD)\n"
        '\t"lz4kd",\n'
        "#endif\n"
        "#if IS_ENABLED(CONFIG_CRYPTO_DEFLATE)\n"
        '\t"deflate",\n'
        "#endif\n"
    )
    new_text, count = re.subn(
        r'(#if IS_ENABLED\(CONFIG_CRYPTO_LZ4HC\)\n\t"lz4hc",\n#endif\n)',
        r'\1' + extra,
        text,
        count=1,
    )
    if count != 1:
        raise SystemExit("[-] ERROR: anchor CONFIG_CRYPTO_LZ4HC not found in drivers/block/zram/zcomp.c")
    path.write_text(new_text)
PY

# [6/7] Update drivers/block/zram/Kconfig (keep config ZRAM, HYBRIDSWAP, OPLUS_ZRAM_OPT intact)
echo "[6/7] Updating drivers/block/zram/Kconfig"
python3 - <<'PY'
from pathlib import Path
import re

path = Path("drivers/block/zram/Kconfig")
text = path.read_text()

if "config ZRAM_DEF_COMP" not in text:
    choice_block = """
choice
	prompt "Default zram compressor"
	default ZRAM_DEF_COMP_LZO
	depends on ZRAM

config ZRAM_DEF_COMP_LZO
	bool "lzo"
	depends on CRYPTO_LZO

config ZRAM_DEF_COMP_LZ4
	bool "lz4"
	depends on CRYPTO_LZ4

config ZRAM_DEF_COMP_LZ4HC
	bool "lz4hc"
	depends on CRYPTO_LZ4HC

config ZRAM_DEF_COMP_LZ4K
	bool "lz4k"
	depends on CRYPTO_LZ4K

config ZRAM_DEF_COMP_LZ4K_OPLUS
	bool "lz4k_oplus"
	depends on CRYPTO_LZ4K_OPLUS

config ZRAM_DEF_COMP_LZ4KD
	bool "lz4kd"
	depends on CRYPTO_LZ4KD

config ZRAM_DEF_COMP_842
	bool "842"
	depends on CRYPTO_842

config ZRAM_DEF_COMP_ZSTD
	bool "zstd"
	depends on CRYPTO_ZSTD

config ZRAM_DEF_COMP_DEFLATE
	bool "deflate"
	depends on CRYPTO_DEFLATE

endchoice

config ZRAM_DEF_COMP
	string
	default "lzo" if ZRAM_DEF_COMP_LZO
	default "lz4" if ZRAM_DEF_COMP_LZ4
	default "lz4hc" if ZRAM_DEF_COMP_LZ4HC
	default "lz4k" if ZRAM_DEF_COMP_LZ4K
	default "lz4k_oplus" if ZRAM_DEF_COMP_LZ4K_OPLUS
	default "lz4kd" if ZRAM_DEF_COMP_LZ4KD
	default "842" if ZRAM_DEF_COMP_842
	default "zstd" if ZRAM_DEF_COMP_ZSTD
	default "deflate" if ZRAM_DEF_COMP_DEFLATE

"""
    if "config ZRAM_DEDUP" in text:
        text = text.replace("config ZRAM_DEDUP", choice_block + "config ZRAM_DEDUP", 1)
    elif "config ZRAM_WRITEBACK" in text:
        text = text.replace("config ZRAM_WRITEBACK", choice_block + "config ZRAM_WRITEBACK", 1)
    else:
        raise SystemExit("[-] ERROR: cannot find insertion anchor in drivers/block/zram/Kconfig")
    path.write_text(text)
PY

# [7/7] Update drivers/block/zram/zram_drv.c
echo "[7/7] Updating drivers/block/zram/zram_drv.c"
if grep -Eq 'static const char \*default_compressor = "lzo(-rle)?";' drivers/block/zram/zram_drv.c; then
  sed -i -E 's/static const char \*default_compressor = "lzo(-rle)?";/static const char *default_compressor = CONFIG_ZRAM_DEF_COMP;/' drivers/block/zram/zram_drv.c
fi

# Strict post-apply assertions
echo "[+] Running post-apply assertions..."
for f in \
  include/linux/lz4k.h \
  include/linux/lz4kd.h \
  lib/lz4k/lz4k_encode.c \
  lib/lz4kd/lz4kd_encode.c \
  lib/lz4k_oplus/lz4k.c \
  lib/lz4k_oplus/Kconfig \
  crypto/lz4k.c \
  crypto/lz4kd.c; do
  test -f "$f" || { echo "[-] ERROR: missing file after apply: $f" >&2; exit 1; }
done

grep -q '^subsys_initcall(lz4k_mod_init);' crypto/lz4k.c
grep -q '^subsys_initcall(lz4kd_mod_init);' crypto/lz4kd.c
grep -q '^subsys_initcall(lz4k_oplus_mod_init);' lib/lz4k_oplus/lz4k.c
grep -q 'source "lib/lz4k_oplus/Kconfig"' lib/Kconfig
grep -q 'config LZ4KD_COMPRESS' lib/Kconfig
grep -q 'lz4k_oplus/' lib/Makefile
grep -q 'config CRYPTO_LZ4KD' crypto/Kconfig
grep -q 'lz4kd.o' crypto/Makefile
grep -q '"lz4k_oplus"' drivers/block/zram/zcomp.c
grep -q '"lz4kd"' drivers/block/zram/zcomp.c
if [ ! -f crypto/lzo-rle.c ]; then
  ! grep -q '"lzo-rle"' drivers/block/zram/zcomp.c
fi
grep -q 'config ZRAM_DEF_COMP_LZ4K_OPLUS' drivers/block/zram/Kconfig
grep -q 'CONFIG_ZRAM_DEF_COMP' drivers/block/zram/zram_drv.c

echo "[+] apply_zram_algos_419 completed successfully!"
