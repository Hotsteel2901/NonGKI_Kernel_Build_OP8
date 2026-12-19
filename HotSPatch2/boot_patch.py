#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
HotSPatch2 v2.0 - 通用安全 Android boot.img 内核替换 & Root 协同修补工具
========================================================================
License: HHG Free Software License v1.0 (Signatory: HHG)

核心特性:
  1. 全版本 Boot Header 支持: v0 / v1 / v2 (Non-GKI) 与 v3 / v4 (GKI)
  2. 多重安全防线: 自动时间戳备份、防误选内核校验、分区尺寸保护、原子写入 + 写入后自检
  3. 自动识别同目录 Magisk / APatch 官方 APK，交互菜单或 CLI 选择修补方式
  4. 严格遵循 Magisk / APatch 官方 boot_patch.sh 流程（绝不魔改/跳过官方逻辑），
     宿主架构不兼容时自动支持 ADB 机端官方修补或安全回退到纯净内核替换
"""

import argparse
import getpass
import hashlib
import os
import platform
import re
import secrets
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import time
import zipfile

VERSION = "2.0.0"
BOOT_MAGIC = b"ANDROID!"
AVB_MAGIC = b"AVBf"
VENDOR_BOOT_MAGIC = b"VNDRBOOT"
FDT_MAGIC_BE = b"\xd0\x0d\xfe\xed"
FDT_MAGIC_LE = b"\xed\xfe\x0d\xd0"
ZIP_MAGIC = b"PK\x03\x04"

HDR_V0_SIZE = 1632
HDR_V1_SIZE = 1648
HDR_V2_SIZE = 1660
HDR_V3_SIZE = 1580
HDR_V4_SIZE = 1584
V3_PAGE_SIZE = 4096

MAX_KERNEL_SIZE = 256 * 1024 * 1024


class PatchError(Exception):
    pass


# ---------------------------------------------------------------------------
# 基础工具
# ---------------------------------------------------------------------------

def align(value, page_size):
    if page_size <= 0:
        raise PatchError("page_size 非法: %d" % page_size)
    return (value + page_size - 1) // page_size * page_size


def u32(buf, off):
    return struct.unpack_from("<I", buf, off)[0]


def u64(buf, off):
    return struct.unpack_from("<Q", buf, off)[0]


def put_u32(buf, off, val):
    struct.pack_into("<I", buf, off, val)


def human(n):
    val = float(n)
    for unit in ("B", "KiB", "MiB", "GiB"):
        if val < 1024.0 or unit == "GiB":
            return "%d B" % int(val) if unit == "B" else "%.2f %s" % (val, unit)
        val /= 1024.0
    return "%d B" % n


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def decode_os_version(os_ver):
    """解码 Android boot header 的 os_version 字段 (AOSP 规范)。"""
    if not os_ver:
        return "未设置", "未设置"
    ver_bits = os_ver >> 11
    patch_bits = os_ver & 0x7FF
    major = (ver_bits >> 14) & 0x7F
    minor = (ver_bits >> 7) & 0x7F
    patch = ver_bits & 0x7F
    year = ((patch_bits >> 4) & 0x7F) + 2000
    month = patch_bits & 0x0F
    os_str = "%d.%d.%d" % (major, minor, patch) if ver_bits else "未设置"
    patch_str = "%04d-%02d" % (year, month) if (patch_bits and 1 <= month <= 12) else "未设置"
    return os_str, patch_str


def detect_blob_format(blob, kind="kernel"):
    """检测内核或 ramdisk 的常见压缩/容器格式。"""
    if not blob:
        return "空"
    if blob[:8] == BOOT_MAGIC:
        return "ANDROID_BOOT"
    if blob[:8] == VENDOR_BOOT_MAGIC:
        return "VENDOR_BOOT"
    if blob[:4] == ZIP_MAGIC:
        return "ZIP/APK"
    if blob[:4] in (FDT_MAGIC_BE, FDT_MAGIC_LE):
        return "DTB"
    if blob[:2] == b"\x1f\x8b":
        return "gzip (Image.gz / Image.gz-dtb)" if kind == "kernel" else "gzip"
    if blob[:4] == b"\xfd7zX":
        return "xz"
    if blob[:4] == b"\x28\xb5\x2f\xfd":
        return "zstd"
    if blob[:4] in (b"\x02\x21\x4c\x18", b"\x04\x22\x4d\x18"):
        return "lz4"
    if blob[:4] == b"\x7fELF":
        return "ELF"
    if len(blob) >= 0x40 and blob[0x38:0x3C] == b"ARM\x64":
        return "ARM64 未压缩 Image"
    if blob[:6] in (b"070701", b"070702"):
        return "cpio (未压缩)"
    return "未知/自定义容器"


def validate_kernel_blob(kernel):
    """强校验内核文件，防止误把 dtb / boot.img / zip / 空文件刷进 boot。"""
    if len(kernel) < 4096:
        raise PatchError("内核文件只有 %d 字节，明显不合法。" % len(kernel))
    if len(kernel) > MAX_KERNEL_SIZE:
        raise PatchError("内核文件超过 %s，明显不合法，已中止。" % human(MAX_KERNEL_SIZE))
    fmt = detect_blob_format(kernel, kind="kernel")
    if fmt in ("ANDROID_BOOT", "VENDOR_BOOT", "ZIP/APK", "DTB"):
        raise PatchError(
            "检测到传入的内核文件实际是 %s，而非内核镜像，已拒绝继续以防变砖。" % fmt
        )
    return fmt


# ---------------------------------------------------------------------------
# Boot Header 解析与重打包 (v0 / v1 / v2 / v3 / v4)
# ---------------------------------------------------------------------------

def parse_header(data):
    if len(data) < HDR_V3_SIZE:
        raise PatchError("文件太小，不是有效的 boot.img (%d 字节)" % len(data))
    if data[:8] == VENDOR_BOOT_MAGIC:
        raise PatchError("这是 vendor_boot.img，不是 boot.img。请提供 boot 分区镜像。")
    if data[:8] != BOOT_MAGIC:
        raise PatchError("找不到 ANDROID! 魔数，不是 Android boot 镜像。")

    ver = u32(data, 40)
    if ver > 4:
        raise PatchError("不支持的 boot header 版本: v%d（仅支持 v0~v4）。" % ver)

    if ver <= 2:
        if len(data) < HDR_V0_SIZE:
            raise PatchError("v%d boot.img 头部被截断。" % ver)
        hdr = {
            "header_version": ver,
            "kernel_size": u32(data, 8),
            "kernel_addr": u32(data, 12),
            "ramdisk_size": u32(data, 16),
            "ramdisk_addr": u32(data, 20),
            "second_size": u32(data, 24),
            "second_addr": u32(data, 28),
            "tags_addr": u32(data, 32),
            "page_size": u32(data, 36),
            "os_version": u32(data, 44),
            "name": data[48:64].split(b"\x00", 1)[0].decode("ascii", "replace"),
            "cmdline": data[64:576].split(b"\x00", 1)[0].decode("ascii", "replace"),
            "id": data[576:608],
            "extra_cmdline": data[608:1632].split(b"\x00", 1)[0].decode("ascii", "replace"),
            "recovery_dtbo_size": u32(data, 1632) if ver >= 1 else 0,
            "recovery_dtbo_offset": u64(data, 1636) if ver >= 1 else 0,
            "header_size": u32(data, 1644) if ver >= 1 else HDR_V0_SIZE,
            "dtb_size": u32(data, 1648) if ver >= 2 else 0,
            "dtb_addr": u64(data, 1652) if ver >= 2 else 0,
            "signature_size": 0,
        }
        ps = hdr["page_size"]
        if ps not in (2048, 4096, 8192, 16384, 65536):
            raise PatchError("page_size=%d 不合理，镜像可能已损坏。" % ps)

        hdr_size = HDR_V0_SIZE if ver == 0 else (HDR_V1_SIZE if ver == 1 else HDR_V2_SIZE)
        layout = {
            "header": (0, hdr_size),
            "kernel": (ps, hdr["kernel_size"]),
        }
        off = ps + align(hdr["kernel_size"], ps)
        layout["ramdisk"] = (off, hdr["ramdisk_size"])
        off += align(hdr["ramdisk_size"], ps)
        layout["second"] = (off, hdr["second_size"])
        off += align(hdr["second_size"], ps)
        if ver >= 1 and hdr["recovery_dtbo_size"]:
            layout["recovery_dtbo"] = (off, hdr["recovery_dtbo_size"])
            off += align(hdr["recovery_dtbo_size"], ps)
        if ver >= 2 and hdr["dtb_size"]:
            layout["dtb"] = (off, hdr["dtb_size"])
            off += align(hdr["dtb_size"], ps)
        hdr["layout"] = layout
        hdr["data_end"] = off
    else:
        # v3 / v4 (GKI boot.img, fixed page size 4096)
        ps = V3_PAGE_SIZE
        hdr_size = u32(data, 20)
        expected_hdr = HDR_V3_SIZE if ver == 3 else HDR_V4_SIZE
        if hdr_size < expected_hdr or hdr_size > ps:
            hdr_size = expected_hdr
        sig_size = u32(data, 1580) if ver >= 4 else 0
        hdr = {
            "header_version": ver,
            "kernel_size": u32(data, 8),
            "ramdisk_size": u32(data, 12),
            "os_version": u32(data, 16),
            "header_size": hdr_size,
            "page_size": ps,
            "name": "",
            "cmdline": data[44:1580].split(b"\x00", 1)[0].decode("ascii", "replace"),
            "extra_cmdline": "",
            "id": b"",
            "second_size": 0,
            "recovery_dtbo_size": 0,
            "dtb_size": 0,
            "signature_size": sig_size,
        }
        layout = {
            "header": (0, hdr_size),
            "kernel": (ps, hdr["kernel_size"]),
        }
        off = ps + align(hdr["kernel_size"], ps)
        layout["ramdisk"] = (off, hdr["ramdisk_size"])
        off += align(hdr["ramdisk_size"], ps)
        if ver >= 4 and sig_size:
            layout["boot_signature"] = (off, sig_size)
            off += align(sig_size, ps)
        hdr["layout"] = layout
        hdr["data_end"] = off

    hdr["has_avb_footer"] = (len(data) >= 64 and data[-64:-60] == AVB_MAGIC)
    return hdr


def extract_section(data, hdr, name):
    if name not in hdr["layout"]:
        return b""
    off, size = hdr["layout"][name]
    if size == 0:
        return b""
    if off + size > len(data):
        raise PatchError(
            "镜像被截断: %s 段需要 %d 字节，但文件只剩 %d 字节"
            % (name, off + size, len(data))
        )
    return data[off:off + size]


def build_boot_image(data, hdr, new_kernel, new_dtb=None):
    """用 new_kernel (及可选 new_dtb) 重打包 boot.img，支持 v0/v1/v2/v3/v4。"""
    ps = hdr["page_size"]
    ver = hdr["header_version"]
    ramdisk = extract_section(data, hdr, "ramdisk")
    stripped_avb = False
    stripped_sig = False

    if ver <= 2:
        second = extract_section(data, hdr, "second")
        rec_dtbo = extract_section(data, hdr, "recovery_dtbo")
        dtb = new_dtb if (new_dtb is not None and ver >= 2) else extract_section(data, hdr, "dtb")

        hdr_size = HDR_V0_SIZE if ver == 0 else (HDR_V1_SIZE if ver == 1 else HDR_V2_SIZE)
        header = bytearray(data[:hdr_size])
        put_u32(header, 8, len(new_kernel))

        if ver >= 1 and rec_dtbo:
            rec_off = ps + align(len(new_kernel), ps) + align(len(ramdisk), ps) + align(len(second), ps)
            struct.pack_into("<Q", header, 1636, rec_off)

        if ver >= 2 and new_dtb is not None:
            put_u32(header, 1648, len(dtb))

        sha = hashlib.sha1()
        sha.update(new_kernel)
        sha.update(struct.pack("<I", len(new_kernel)))
        sha.update(ramdisk)
        sha.update(struct.pack("<I", len(ramdisk)))
        sha.update(second)
        sha.update(struct.pack("<I", len(second)))
        if ver >= 1:
            sha.update(rec_dtbo)
            sha.update(struct.pack("<I", len(rec_dtbo)))
        if ver >= 2:
            sha.update(dtb)
            sha.update(struct.pack("<I", len(dtb)))
        header[576:608] = sha.digest().ljust(32, b"\x00")

        out = bytearray()
        out += bytes(header).ljust(ps, b"\x00")
        out += new_kernel.ljust(align(len(new_kernel), ps), b"\x00")
        out += ramdisk.ljust(align(len(ramdisk), ps), b"\x00")
        out += second.ljust(align(len(second), ps), b"\x00")
        if ver >= 1 and rec_dtbo:
            out += rec_dtbo.ljust(align(len(rec_dtbo), ps), b"\x00")
        if ver >= 2 and dtb:
            out += dtb.ljust(align(len(dtb), ps), b"\x00")
    else:
        # v3 / v4
        hdr_size = hdr["header_size"]
        header = bytearray(data[:hdr_size])
        put_u32(header, 8, len(new_kernel))
        if ver >= 4 and hdr["signature_size"]:
            # 替换内核后原 GKI boot signature 必然失效，清零避免启动校验失败
            put_u32(header, 1580, 0)
            stripped_sig = True

        out = bytearray()
        out += bytes(header).ljust(ps, b"\x00")
        out += new_kernel.ljust(align(len(new_kernel), ps), b"\x00")
        out += ramdisk.ljust(align(len(ramdisk), ps), b"\x00")

    # 剥离失效的 AVB footer（保留其他未知尾部数据仅在无 AVB 且非纯零填充时）
    tail = data[hdr["data_end"]:]
    if tail:
        if len(data) >= 64 and data[-64:-60] == AVB_MAGIC:
            stripped_avb = True
        elif len(tail) >= 64 and tail[-64:-60] == AVB_MAGIC:
            stripped_avb = True
        elif any(b != 0 for b in tail):
            # 非纯零且非 AVB footer 的尾部保留
            out += tail

    return bytes(out), stripped_avb, stripped_sig


# ---------------------------------------------------------------------------
# APK 自动识别 (Magisk / APatch)
# ---------------------------------------------------------------------------

def inspect_apk(apk_path):
    """通过标准库 zipfile 识别官方 Magisk / APatch APK，返回元信息 dict 或 None。"""
    if not os.path.isfile(apk_path) or not zipfile.is_zipfile(apk_path):
        return None
    try:
        with zipfile.ZipFile(apk_path, "r") as zf:
            names = set(zf.namelist())

            # APatch 官方 APK 特征: assets/boot_patch.sh + (assets/kpimg 或 lib/*/libkptools.so)
            has_boot_patch = "assets/boot_patch.sh" in names
            has_kpimg = "assets/kpimg" in names
            kptools_abis = sorted(
                n.split("/")[1] for n in names
                if n.startswith("lib/") and n.endswith("/libkptools.so")
            )
            magiskboot_abis = sorted(
                n.split("/")[1] for n in names
                if n.startswith("lib/") and n.endswith("/libmagiskboot.so")
            )

            if has_boot_patch and (has_kpimg or kptools_abis):
                ver = "官方 APK"
                m = re.search(r"(\d+\.\d+(?:\.\d+)?(?:[-_A-Za-z0-9]+)?)", os.path.basename(apk_path))
                if m:
                    ver = "v" + m.group(1)
                return {
                    "type": "apatch",
                    "name": "APatch",
                    "path": apk_path,
                    "version": ver,
                    "abis": kptools_abis or magiskboot_abis,
                    "has_kpimg": has_kpimg,
                }

            # Magisk 官方 APK 特征: assets/boot_patch.sh + assets/util_functions.sh + lib/*/libmagiskboot.so
            if has_boot_patch and "assets/util_functions.sh" in names and magiskboot_abis:
                ver = "官方 APK"
                try:
                    uf = zf.read("assets/util_functions.sh").decode("utf-8", "ignore")
                    mv = re.search(r"MAGISK_VER=['\"]?([^'\"\r\n]+)", uf)
                    mc = re.search(r"MAGISK_VER_CODE=(\d+)", uf)
                    if mv and mc:
                        ver = "v%s (%s)" % (mv.group(1), mc.group(1))
                    elif mv:
                        ver = "v%s" % mv.group(1)
                except Exception:
                    pass
                return {
                    "type": "magisk",
                    "name": "Magisk",
                    "path": apk_path,
                    "version": ver,
                    "abis": magiskboot_abis,
                }
    except (zipfile.BadZipFile, OSError):
        return None
    return None


def scan_root_apks(directory="."):
    """扫描目录中所有 .apk，返回已识别的 Magisk / APatch 列表。"""
    found = []
    for fname in sorted(os.listdir(directory)):
        if not fname.lower().endswith(".apk"):
            continue
        full = os.path.join(directory, fname)
        info = inspect_apk(full)
        if info:
            found.append(info)
    return found


# ---------------------------------------------------------------------------
# 官方修补流程执行器 (原生主机 / ADB 机端官方修补)
# ---------------------------------------------------------------------------

def host_abi_candidates():
    """映射当前宿主 OS + CPU 架构到 Android APK lib/<abi> 目录。"""
    if sys.platform != "linux":
        return []
    m = platform.machine().lower()
    if m in ("x86_64", "amd64"):
        return ["x86_64", "x86"]
    if m in ("aarch64", "arm64"):
        return ["arm64-v8a", "armeabi-v7a"]
    if m.startswith("arm"):
        return ["armeabi-v7a"]
    if m in ("i386", "i686", "x86"):
        return ["x86"]
    return []


def can_execute_binary(bin_path, test_args=("--help",)):
    """验证提取出的 ELF 二进制能否在当前宿主直接运行（避免 glibc/bionic 或架构不兼容）。"""
    if not os.path.isfile(bin_path):
        return False
    os.chmod(bin_path, os.stat(bin_path).st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    try:
        proc = subprocess.run(
            [bin_path] + list(test_args),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=5,
        )
        # magiskboot/kptools --help 或 -v 返回 0 或 1 均说明 ELF 已被内核正确加载执行
        return proc.returncode in (0, 1, 2)
    except (OSError, subprocess.SubprocessError):
        return False


def check_adb_device():
    """检查是否有可用的已授权 ADB 设备。"""
    adb = shutil.which("adb")
    if not adb:
        return None
    try:
        res = subprocess.run(
            [adb, "get-state"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=5,
        )
        if res.returncode == 0 and res.stdout.strip() == "device":
            return adb
    except (OSError, subprocess.SubprocessError):
        return None
    return None


def validate_superkey(key):
    """按 APatch 官方规范校验 SuperKey: 8~63 字符，含字母+数字，无空白/换行。"""
    if not key:
        return False, "SuperKey 不能为空。"
    if len(key) < 8 or len(key) > 63:
        return False, "SuperKey 长度必须为 8~63 位（当前 %d 位）。" % len(key)
    if any(ch.isspace() for ch in key):
        return False, "SuperKey 不能包含空格或换行符。"
    if not (any(ch.isalpha() for ch in key) and any(ch.isdigit() for ch in key)):
        return False, "按 APatch 官方要求，SuperKey 必须同时包含字母和数字。"
    return True, ""


def prompt_superkey():
    """交互式输入并二次确认 APatch SuperKey。"""
    print("\n[i] APatch 需要设置 SuperKey（8~63 位，须同时包含字母与数字，切勿遗忘）：")
    while True:
        key1 = getpass.getpass("    请输入 SuperKey（输入时不回显）: ")
        ok, msg = validate_superkey(key1)
        if not ok:
            print("    [-] %s" % msg)
            continue
        key2 = getpass.getpass("    请再次输入 SuperKey 确认: ")
        if key1 != key2:
            print("    [-] 两次输入的 SuperKey 不一致，请重试。")
            continue
        return key1


def extract_zip_member(zf, member, dst_path, executable=False):
    with zf.open(member, "r") as src, open(dst_path, "wb") as dst:
        shutil.copyfileobj(src, dst)
    if executable:
        os.chmod(dst_path, 0o755)


def prepare_magisk_workspace(apk_path, workdir, host_abi, target_abi="arm64-v8a"):
    """按 Magisk 官方 APK 布局提取官方 boot_patch.sh 与所需二进制。"""
    with zipfile.ZipFile(apk_path, "r") as zf:
        names = set(zf.namelist())
        for asset in ("assets/boot_patch.sh", "assets/util_functions.sh", "assets/stub.apk"):
            if asset in names:
                extract_zip_member(zf, asset, os.path.join(workdir, os.path.basename(asset)),
                                   executable=asset.endswith(".sh"))

        # 目标设备端组件 (arm64-v8a / armeabi-v7a)
        mapping = [
            ("lib/%s/libmagiskinit.so" % target_abi, "magiskinit"),
            ("lib/%s/libmagisk64.so" % target_abi, "magisk64"),
            ("lib/%s/libmagisk.so" % target_abi, "magisk64"),
            ("lib/%s/libinit-ld.so" % target_abi, "init-ld"),
            ("lib/armeabi-v7a/libmagisk32.so", "magisk32"),
            ("lib/armeabi-v7a/libmagisk.so", "magisk32"),
        ]
        for member, out_name in mapping:
            dst = os.path.join(workdir, out_name)
            if member in names and not os.path.exists(dst):
                extract_zip_member(zf, member, dst, executable=True)

        # 执行端 magiskboot
        mb_member = "lib/%s/libmagiskboot.so" % host_abi
        if mb_member not in names:
            return None
        mb_path = os.path.join(workdir, "magiskboot")
        extract_zip_member(zf, mb_member, mb_path, executable=True)
        return mb_path


def prepare_apatch_workspace(apk_path, workdir, host_abi):
    """按 APatch 官方 APK 布局提取官方 boot_patch.sh、kpimg、kptools 与 magiskboot。"""
    with zipfile.ZipFile(apk_path, "r") as zf:
        names = set(zf.namelist())
        if "assets/boot_patch.sh" not in names:
            raise PatchError("APatch APK 缺少官方 assets/boot_patch.sh")
        extract_zip_member(zf, "assets/boot_patch.sh", os.path.join(workdir, "boot_patch.sh"), executable=True)
        if "assets/kpimg" in names:
            extract_zip_member(zf, "assets/kpimg", os.path.join(workdir, "kpimg"))

        kp_member = "lib/%s/libkptools.so" % host_abi
        mb_member = "lib/%s/libmagiskboot.so" % host_abi
        if kp_member not in names or mb_member not in names:
            return None, None
        kp_path = os.path.join(workdir, "kptools")
        mb_path = os.path.join(workdir, "magiskboot")
        extract_zip_member(zf, kp_member, kp_path, executable=True)
        extract_zip_member(zf, mb_member, mb_path, executable=True)
        return kp_path, mb_path


def run_adb_official_patch(adb, mode, apk_path, staged_boot, out_path, magisk_env=None, superkey=None):
    """当宿主无法直接运行 Android ELF 时，通过 ADB 在已连接手机端 /data/local/tmp 执行官方 boot_patch.sh。"""
    remote_dir = "/data/local/tmp/hotspatch2_%s" % secrets.token_hex(4)
    local_stage = tempfile.mkdtemp(prefix="hotspatch2_adb_")
    try:
        if mode == "magisk":
            mb = prepare_magisk_workspace(apk_path, local_stage, host_abi="arm64-v8a", target_abi="arm64-v8a")
            if not mb:
                raise PatchError("Magisk APK 缺少 arm64-v8a 二进制，无法在机端执行。")
        else:
            kp, mb = prepare_apatch_workspace(apk_path, local_stage, host_abi="arm64-v8a")
            if not kp or not mb:
                raise PatchError("APatch APK 缺少 arm64-v8a 二进制，无法在机端执行。")

        shutil.copyfile(staged_boot, os.path.join(local_stage, "boot.img"))
        print("[i] 正在通过 ADB 推送官方修补环境到手机 %s ..." % remote_dir)
        subprocess.run([adb, "shell", "mkdir -p %s" % remote_dir], check=True)
        for item in os.listdir(local_stage):
            subprocess.run([adb, "push", os.path.join(local_stage, item), "%s/%s" % (remote_dir, item)],
                           check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

        if mode == "magisk":
            env_prefix = " ".join("%s=%s" % (k, v) for k, v in (magisk_env or {}).items())
            cmd = "cd %s && chmod 755 * && %s sh ./boot_patch.sh boot.img" % (remote_dir, env_prefix)
        else:
            # 通过独立文件传递 SuperKey，避免命令日志回显
            key_file = os.path.join(local_stage, ".sk")
            with open(key_file, "w", encoding="utf-8") as kf:
                kf.write(superkey)
            subprocess.run([adb, "push", key_file, "%s/.sk" % remote_dir],
                           check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            cmd = (
                "cd %s && chmod 755 boot_patch.sh kptools magiskboot && "
                "SK=$(cat .sk) && rm -f .sk && sh ./boot_patch.sh \"$SK\" boot.img false"
                % remote_dir
            )

        print("[i] 正在手机端执行 %s 官方 boot_patch.sh ..." % mode.upper())
        proc = subprocess.run([adb, "shell", cmd], text=True)
        if proc.returncode != 0:
            raise PatchError("机端官方 boot_patch.sh 执行失败 (rc=%d)。" % proc.returncode)

        tmp_out = out_path + ".tmp"
        subprocess.run([adb, "pull", "%s/new-boot.img" % remote_dir, tmp_out], check=True)
        return tmp_out
    finally:
        shutil.rmtree(local_stage, ignore_errors=True)
        subprocess.run([adb, "shell", "rm -rf %s" % remote_dir],
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def run_official_root_patch(apk_info, staged_boot, out_path, args):
    """
    使用官方 APK 内置的 boot_patch.sh 对已完成内核替换的 staged_boot 进行 Root 修补。
    返回 (patched_tmp_path, method_desc)，若宿主不兼容且无 ADB 则返回 (None, reason)。
    """
    mode = apk_info["type"]
    apk_path = apk_info["path"]
    superkey = None
    magisk_env = {
        "KEEPVERITY": "true" if args.keep_verity else "false",
        "KEEPFORCEENCRYPT": "true" if args.keep_forceencrypt else "false",
        "PATCHVBMETAFLAG": "true" if args.patch_vbmeta else "false",
        "RECOVERYMODE": "false",
        "BOOTMODE": "true",
    }

    if mode == "apatch":
        superkey = args.superkey or os.environ.get("APATCH_SUPERKEY")
        if superkey:
            ok, msg = validate_superkey(superkey)
            if not ok:
                raise PatchError(msg)
        else:
            superkey = prompt_superkey()

    # 1. 尝试在本机直接运行官方 boot_patch.sh（仅当宿主为 Linux 且 ELF 可直接执行）
    workdir = tempfile.mkdtemp(prefix="hotspatch2_%s_" % mode)
    try:
        sh_bin = shutil.which("sh")
        native_ok = False
        if sh_bin:
            for abi in host_abi_candidates():
                if mode == "magisk":
                    mb = prepare_magisk_workspace(apk_path, workdir, host_abi=abi)
                    if mb and can_execute_binary(mb, ("--help",)):
                        native_ok = True
                        break
                else:
                    kp, mb = prepare_apatch_workspace(apk_path, workdir, host_abi=abi)
                    if kp and mb and can_execute_binary(kp, ("-v",)) and can_execute_binary(mb, ("--help",)):
                        native_ok = True
                        break

        if native_ok:
            boot_in_work = os.path.join(workdir, "boot.img")
            shutil.copyfile(staged_boot, boot_in_work)
            env = os.environ.copy()
            env["PATH"] = workdir + os.pathsep + env.get("PATH", "")
            if mode == "magisk":
                env.update(magisk_env)
                cmd = [sh_bin, os.path.join(workdir, "boot_patch.sh"), boot_in_work]
            else:
                cmd = [sh_bin, os.path.join(workdir, "boot_patch.sh"), superkey, boot_in_work, "false"]

            print("[i] 正在本机执行 %s 官方 boot_patch.sh ..." % apk_info["name"])
            proc = subprocess.run(cmd, cwd=workdir, env=env)
            new_boot = os.path.join(workdir, "new-boot.img")
            if proc.returncode != 0 or not os.path.isfile(new_boot):
                raise PatchError("%s 官方 boot_patch.sh 执行失败 (rc=%d)。" % (apk_info["name"], proc.returncode))
            tmp_out = out_path + ".tmp"
            shutil.copyfile(new_boot, tmp_out)
            return tmp_out, "本机官方脚本 (%s)" % apk_info["name"]
    finally:
        shutil.rmtree(workdir, ignore_errors=True)

    # 2. 宿主无法直接运行 Android ELF（如 Windows/macOS 或架构不匹配）：检查 ADB 机端官方修补
    adb = check_adb_device()
    if adb:
        use_adb = args.adb or args.yes
        if not use_adb and sys.stdin.isatty():
            ans = input(
                "[?] 当前系统无法直接运行 APK 内的 Android ELF 工具，但检测到已连接 ADB 设备。\n"
                "    是否通过 ADB 在手机端 /data/local/tmp 执行 %s 官方 boot_patch.sh 并拉回成品？[Y/n]: "
                % apk_info["name"]
            ).strip().lower()
            use_adb = ans in ("", "y", "yes")
        if use_adb:
            tmp_out = run_adb_official_patch(
                adb, mode, apk_path, staged_boot, out_path,
                magisk_env=magisk_env, superkey=superkey
            )
            return tmp_out, "ADB 机端官方脚本 (%s)" % apk_info["name"]

    return None, (
        "当前系统 (%s/%s) 无法直接执行 %s APK 内的 Android 二进制，且未启用/未检测到 ADB 设备。\n"
        "    为保证 100%% 遵循官方修补流程，HotSPatch2 不会使用非官方魔改逻辑。"
        % (platform.system(), platform.machine(), apk_info["name"])
    )


# ---------------------------------------------------------------------------
# 文件查找、备份、深度体检与交互菜单
# ---------------------------------------------------------------------------

def find_file(names, desc):
    for n in names:
        if os.path.isfile(n):
            return n
    raise PatchError("当前目录找不到 %s (查找: %s)" % (desc, ", ".join(names)))


def find_boot_image():
    for n in ("boot.img", "original-boot.img"):
        if os.path.isfile(n):
            return n
    cands = [
        f for f in sorted(os.listdir("."))
        if f.lower().endswith(".img")
        and os.path.isfile(f)
        and not f.startswith("boot-patched")
        and f not in ("new-boot.img", "dtb.img", "dtbo.img", "vendor_boot.img")
    ]
    if len(cands) == 1:
        return cands[0]
    if len(cands) > 1:
        raise PatchError(
            "目录里有多个 .img，无法自动判断：%s\n"
            "      请改名为 boot.img，或用 --boot 指定。" % ", ".join(cands)
        )
    raise PatchError("当前目录没有 boot.img，请把原机 boot.img 放到本目录后重试。")


def create_backup(boot_path, data):
    os.makedirs("backup", exist_ok=True)
    ts = time.strftime("%Y%m%d-%H%M%S")
    digest = sha256_bytes(data)[:8]
    bak_name = "boot_%s_%s.img" % (ts, digest)
    bak_path = os.path.join("backup", bak_name)
    if not os.path.exists(bak_path):
        with open(bak_path, "wb") as f:
            f.write(data)
    return bak_path


def print_inspect(img_path):
    with open(img_path, "rb") as f:
        data = f.read()
    hdr = parse_header(data)
    os_str, patch_str = decode_os_version(hdr["os_version"])
    kblob = extract_section(data, hdr, "kernel")
    rblob = extract_section(data, hdr, "ramdisk")

    print("=== HotSPatch2 v%s 镜像体检 ===" % VERSION)
    print("  文件        : %s (%s)" % (img_path, human(len(data))))
    print("  SHA256      : %s" % sha256_bytes(data))
    print("  Header 版本 : v%d (page_size=%d)" % (hdr["header_version"], hdr["page_size"]))
    print("  OS / 安全补丁: Android %s / %s" % (os_str, patch_str))
    print("  Kernel      : %s (%s)" % (human(len(kblob)), detect_blob_format(kblob, "kernel")))
    print("  Ramdisk     : %s (%s)" % (human(len(rblob)), detect_blob_format(rblob, "ramdisk")))
    if hdr["header_version"] >= 2:
        print("  DTB         : %s" % (human(hdr["dtb_size"]) if hdr["dtb_size"] else "无"))
    if hdr["header_version"] >= 4:
        print("  Boot Sig    : %s" % (human(hdr["signature_size"]) if hdr["signature_size"] else "无"))
    print("  AVB Footer  : %s" % ("存在" if hdr["has_avb_footer"] else "无"))
    print("  Cmdline     : %s" % (hdr["cmdline"] or "(空)"))


def choose_root_option(args, apks):
    """根据 CLI 参数或交互菜单确定 Root 修补目标，返回 apk_info 或 None。"""
    if args.root == "none":
        return None

    if args.apk:
        info = inspect_apk(args.apk)
        if not info:
            raise PatchError("指定的 APK 不是有效的官方 Magisk 或 APatch 安装包: %s" % args.apk)
        if args.root in ("magisk", "apatch") and info["type"] != args.root:
            raise PatchError("指定 --root %s 与 APK 类型 (%s) 不一致。" % (args.root, info["name"]))
        return info

    if args.root in ("magisk", "apatch"):
        matched = [a for a in apks if a["type"] == args.root]
        if not matched:
            raise PatchError("未在当前目录找到 %s 官方 APK，请放入同目录或用 --apk 指定。" % args.root)
        return matched[0]

    if not apks:
        return None

    if args.yes or not sys.stdin.isatty():
        if args.root == "auto" and len(apks) == 1:
            return apks[0]
        return None

    print("\n[+] 在当前目录检测到以下官方 Root APK：")
    print("    [0] 仅替换内核 (Pure，不注入 Root)")
    for idx, info in enumerate(apks, 1):
        print("    [%d] %s (%s) — %s" % (idx, info["name"], info["version"], os.path.basename(info["path"])))

    while True:
        choice = input("\n请选择修补方式 [0-%d] (默认 0): " % len(apks)).strip()
        if choice == "" or choice == "0":
            return None
        if choice.isdigit() and 1 <= int(choice) <= len(apks):
            return apks[int(choice) - 1]
        print("[-] 无效选项，请输入 0 到 %d 之间的数字。" % len(apks))


def verify_image_bytes(img_path, expected_kernel=None):
    """自校验生成的 boot 镜像（结构完整 + 段不越界 + 可选内核逐字节比对）。"""
    with open(img_path, "rb") as f:
        data = f.read()
    hdr = parse_header(data)
    embedded = extract_section(data, hdr, "kernel")
    if len(embedded) < 4096:
        raise PatchError("自校验失败: 生成镜像的 kernel 段异常过小 (%d 字节)" % len(embedded))
    if expected_kernel is not None and embedded != expected_kernel:
        raise PatchError(
            "自校验失败: kernel 段与源内核不一致 (embedded=%d, source=%d)"
            % (len(embedded), len(expected_kernel))
        )
    for sec in ("ramdisk", "second", "recovery_dtbo", "dtb"):
        if sec in hdr["layout"]:
            off, size = hdr["layout"][sec]
            if off + size > len(data):
                raise PatchError("自校验失败: %s 段越界" % sec)
    return hdr, len(data), sha256_bytes(data)


def do_patch(args):
    print("=================================================================")
    print("  HotSPatch2 v%s  |  License: HHG Free Software License (HHG)" % VERSION)
    print("=================================================================")

    boot_path = args.boot or find_boot_image()
    kernel_path = args.kernel or find_file(
        ["kernel", "Image.gz-dtb", "Image.gz", "Image"], "内核文件"
    )

    if not os.path.isfile(boot_path):
        raise PatchError("找不到 boot 镜像: %s" % boot_path)
    if not os.path.isfile(kernel_path):
        raise PatchError("找不到内核文件: %s" % kernel_path)

    with open(boot_path, "rb") as f:
        data = f.read()
    with open(kernel_path, "rb") as f:
        kernel = f.read()

    hdr = parse_header(data)
    kfmt = validate_kernel_blob(kernel)
    os_str, patch_str = decode_os_version(hdr["os_version"])

    new_dtb = None
    if args.dtb:
        if not os.path.isfile(args.dtb):
            raise PatchError("找不到指定的 DTB 文件: %s" % args.dtb)
        if hdr["header_version"] != 2:
            raise PatchError("--dtb 仅支持 boot header v2（当前为 v%d）。" % hdr["header_version"])
        with open(args.dtb, "rb") as f:
            new_dtb = f.read()
        if detect_blob_format(new_dtb) != "DTB":
            raise PatchError("指定的 --dtb 文件不是合法 DTB（缺少 FDT 魔数）。")

    print("[i] 原始 boot : %s (%s)" % (boot_path, human(len(data))))
    print("[i] 目标内核  : %s (%s, %s)" % (kernel_path, human(len(kernel)), kfmt))
    print("[i] Header    : v%d | page_size=%d | Android %s (%s)" % (
        hdr["header_version"], hdr["page_size"], os_str, patch_str))
    print("[i] 内核尺寸  : %s -> %s" % (human(hdr["kernel_size"]), human(len(kernel))))

    # 扫描并选择 Root APK
    apks = scan_root_apks(".")
    selected_apk = choose_root_option(args, apks)

    default_out = "boot-patched.img" if not selected_apk else "boot-patched-%s.img" % selected_apk["type"]
    out_path = args.output or default_out
    if os.path.abspath(boot_path) == os.path.abspath(out_path):
        raise PatchError("安全拦截: 输出文件不能覆盖原始 boot.img，请更换输出文件名。")

    # 自动备份原始 boot.img
    if not args.no_backup:
        bak = create_backup(boot_path, data)
        print("[+] 已自动备份原始镜像: %s" % bak)

    # 第一阶段: 纯 Python 替换内核
    new_img, stripped_avb, stripped_sig = build_boot_image(data, hdr, kernel, new_dtb=new_dtb)

    # 分区大小安全检查（若原始镜像是整分区导出，通常为 64/96/100/128 MiB）
    if len(data) >= 32 * 1024 * 1024 and len(new_img) > len(data):
        print("[!] 警告: 新镜像 (%s) 大于原始镜像 (%s)，请确认未超出设备 boot 分区上限！"
              % (human(len(new_img)), human(len(data))))

    tmp_pure = out_path + ".pure.tmp"
    try:
        with open(tmp_pure, "wb") as f:
            f.write(new_img)
        verify_image_bytes(tmp_pure, expected_kernel=kernel)

        final_tmp = tmp_pure
        root_summary = "无（Pure 纯净内核）"

        # 第二阶段: 若用户选择了 Magisk / APatch，严格调用官方 boot_patch.sh
        if selected_apk:
            patched_tmp, detail = run_official_root_patch(selected_apk, tmp_pure, out_path, args)
            if patched_tmp:
                verify_image_bytes(patched_tmp, expected_kernel=None)
                final_tmp = patched_tmp
                root_summary = "%s (%s) — %s" % (selected_apk["name"], selected_apk["version"], detail)
            else:
                print("\n[!] %s" % detail)
                print("[i] 已安全保留完成内核替换的纯净镜像，请直接拷贝到手机后用 %s App 选择修补。"
                      % selected_apk["name"])
                out_path = args.output or "boot-patched.img"
                root_summary = "未注入（请用手机端 %s App 修补输出镜像）" % selected_apk["name"]

        os.replace(final_tmp, out_path)
    finally:
        for p in (tmp_pure, out_path + ".tmp"):
            if os.path.exists(p):
                try:
                    os.remove(p)
                except OSError:
                    pass

    out_sha = sha256_file(out_path)
    out_size = os.path.getsize(out_path)
    print("\n[+] 生成成功: %s (%s)" % (out_path, human(out_size)))
    print("[i] SHA256  : %s" % out_sha)
    print("[i] Root    : %s" % root_summary)
    if stripped_avb:
        print("[i] 已剥离失效的 AVB footer。")
    if stripped_sig:
        print("[i] 已清除失效的 GKI v4 boot signature。")

    print("\n[刷入命令]")
    print("    adb reboot bootloader")
    print("    fastboot flash boot %s" % out_path)
    print("    fastboot reboot")
    print("[回滚命令]")
    print("    fastboot flash boot %s" % boot_path)


def main():
    ap = argparse.ArgumentParser(
        description="HotSPatch2 v%s - 通用安全 Android boot.img 内核替换与 Magisk/APatch 官方流程修补工具" % VERSION,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument("--version", action="version", version="HotSPatch2 v%s (License: HHG Free Software License v1.0)" % VERSION)
    ap.add_argument("--boot", help="原始 boot.img（默认自动识别）")
    ap.add_argument("--kernel", help="新内核镜像（默认查找 kernel / Image.gz-dtb / Image.gz / Image）")
    ap.add_argument("--dtb", help="可选: 替换 v2 boot.img 的 dtb 段")
    ap.add_argument("-o", "--output", help="输出文件名（默认 boot-patched[-magisk|-apatch].img）")
    ap.add_argument("--root", choices=("prompt", "none", "magisk", "apatch", "auto"), default="prompt",
                    help="Root 修补模式（默认 prompt: 检测到 APK 时交互选择）")
    ap.add_argument("--apk", help="手动指定 Magisk 或 APatch 官方 APK 路径")
    ap.add_argument("--superkey", help="APatch SuperKey（也可用环境变量 APATCH_SUPERKEY）")
    ap.add_argument("--keep-verity", dest="keep_verity", action="store_true", default=True,
                    help="Magisk 官方选项: KEEPVERITY=true（默认）")
    ap.add_argument("--no-keep-verity", dest="keep_verity", action="store_false",
                    help="Magisk 官方选项: KEEPVERITY=false")
    ap.add_argument("--keep-forceencrypt", dest="keep_forceencrypt", action="store_true", default=True,
                    help="Magisk 官方选项: KEEPFORCEENCRYPT=true（默认）")
    ap.add_argument("--no-keep-forceencrypt", dest="keep_forceencrypt", action="store_false",
                    help="Magisk 官方选项: KEEPFORCEENCRYPT=false")
    ap.add_argument("--patch-vbmeta", action="store_true", default=False,
                    help="Magisk 官方选项: PATCHVBMETAFLAG=true")
    ap.add_argument("--adb", action="store_true", default=False,
                    help="宿主不兼容 Android ELF 时自动通过 ADB 在手机端执行官方修补脚本")
    ap.add_argument("--no-backup", action="store_true", default=False,
                    help="跳过自动备份原始 boot.img")
    ap.add_argument("-y", "--yes", action="store_true", default=False,
                    help="非交互确认")
    ap.add_argument("--inspect", metavar="IMG", help="深度体检指定 boot.img 并退出")
    ap.add_argument("--verify", metavar="IMG", help="校验模式: 检查 IMG 结构与内核段")
    args = ap.parse_args()

    try:
        if args.inspect:
            print_inspect(args.inspect)
        elif args.verify:
            kpath = args.kernel or find_file(["kernel", "Image.gz-dtb", "Image.gz", "Image"], "内核文件")
            with open(kpath, "rb") as f:
                kdata = f.read()
            hdr, sz, digest = verify_image_bytes(args.verify, expected_kernel=kdata)
            print("[+] 校验通过: %s (v%d, %s, SHA256=%s...)" % (
                args.verify, hdr["header_version"], human(sz), digest[:16]))
        else:
            do_patch(args)
    except PatchError as e:
        print("[-] 错误: %s" % e, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("\n[!] 已由用户中止。", file=sys.stderr)
        return 130
    except OSError as e:
        print("[-] 文件/系统操作失败: %s" % e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
