#!/bin/sh
# HotSPatch2 v2.0 - Linux / macOS / Termux 启动脚本
# License: HHG Free Software License v1.0 (Signatory: HHG)
# 用法: 把 boot.img（以及可选的 Magisk/APatch APK）放进本目录，执行 ./patch.sh
set -eu

cd "$(dirname "$0")"

PY=""
for c in python3 python; do
    if command -v "$c" >/dev/null 2>&1; then
        if "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 7) else 1)' 2>/dev/null; then
            PY="$c"
            break
        fi
    fi
done

if [ -z "$PY" ]; then
    echo "[-] 没有找到 Python 3.7+。"
    echo "    Linux (Debian/Ubuntu): sudo apt install python3"
    echo "    Linux (Arch):          sudo pacman -S python"
    echo "    macOS:                 brew install python3 或从 python.org 安装"
    echo "    Termux (Android):      pkg install python"
    exit 1
fi

exec "$PY" boot_patch.py "$@"
