#!/usr/bin/env bash
# Adapt LyraVoid/FinaSU kernel driver for Linux 4.19 (Non-GKI SM8250 / OnePlus 8).
# Run from the kernel source root after FinaSU is linked at drivers/kernelsu.
set -euo pipefail

KSU_DIR="${1:-drivers/kernelsu}"
if [ ! -d "$KSU_DIR" ] || [ ! -f "$KSU_DIR/Kbuild" ]; then
  echo "ERROR: FinaSU kernel dir not found at '$KSU_DIR'" >&2
  exit 1
fi

if [ -f "$KSU_DIR/compat/legacy.mk" ]; then
    echo "==> Detected upstream FinaSU native legacy compat layer (compat/legacy.mk)"
    echo "==> Applying OP8 4.19 CI-only adaptations (KSU_RUNNER_LD, CMD_SUSFS_SET_SUS_PATH_UID_FILTER, pud_sect/pmd_sect)"
    python3 - "$KSU_DIR" <<'PY_NATIVE'
import os, sys

ksu_dir = sys.argv[1]

def patch_file(rel_path, replacements):
    full = os.path.join(ksu_dir, rel_path)
    with open(full, "r", encoding="utf-8") as f:
        text = f.read()
    changed = False
    for old, new, marker in replacements:
        if marker and marker in text:
            continue
        if old not in text:
            raise RuntimeError(f"Anchor not found in {rel_path}: {old[:80]!r}")
        text = text.replace(old, new, 1)
        changed = True
    if changed:
        with open(full, "w", encoding="utf-8") as f:
            f.write(text)
        print(f"  patched {rel_path}")
    else:
        print(f"  already patched {rel_path}")

# 1. Kbuild: skip broken prebuilt ld.lld (missing libxml2.so.2 on Ubuntu 26.04)
patch_file("Kbuild", [
    (
        "KSU_RUNNER_LDFLAGS := -static -nostdlib -e _start --gc-sections -s \\\n"
        "\t-z max-page-size=0x10000 -z noseparate-code\n\n"
        "quiet_cmd_ksu_runner = RUNNER  $@\n"
        "      cmd_ksu_runner = $(CC) $(KSU_RUNNER_CFLAGS) -c -o $@.o $< && \\\n"
        "\t\t$(LD) $(KSU_RUNNER_LDFLAGS) -o $@ $@.o && \\\n"
        "\t\trm -f $@.o\n",
        "KSU_RUNNER_LD := $(strip $(shell \\\n"
        "\tfor l in ld.lld /usr/bin/ld.lld; do \\\n"
        "\t\tif \"$$l\" --version >/dev/null 2>&1; then echo \"$$l\"; break; fi; \\\n"
        "\tdone))\n"
        "ifeq ($(KSU_RUNNER_LD),)\n"
        "KSU_RUNNER_LD := $(LD)\n"
        "endif\n"
        "KSU_RUNNER_NOSEP := $(shell \\\n"
        "\tif $(KSU_RUNNER_LD) --version 2>&1 | grep -qi LLD || \\\n"
        "\t   $(KSU_RUNNER_LD) --help 2>&1 | grep -q -- 'noseparate-code'; then \\\n"
        "\t\techo -z noseparate-code; \\\n"
        "\tfi)\n"
        "KSU_RUNNER_LDFLAGS := -static -nostdlib -e _start --gc-sections -s \\\n"
        "\t-z max-page-size=0x10000 $(KSU_RUNNER_NOSEP)\n\n"
        "quiet_cmd_ksu_runner = RUNNER  $@\n"
        "      cmd_ksu_runner = $(CC) $(KSU_RUNNER_CFLAGS) -c -o $@.o $< && \\\n"
        "\t\t$(KSU_RUNNER_LD) $(KSU_RUNNER_LDFLAGS) -o $@ $@.o && \\\n"
        "\t\trm -f $@.o\n",
        "KSU_RUNNER_LD :=",
    ),
])

# 2. extension/susfs.c: dispatch CMD_SUSFS_SET_SUS_PATH_UID_FILTER when present in 4.19 SUSFS v2.4.0
patch_file("extension/susfs.c", [
    (
        "#ifdef CMD_SUSFS_SET_PRIORITY_UID_FILTER\n"
        "    case CMD_SUSFS_SET_PRIORITY_UID_FILTER:\n"
        "        susfs_set_priority_uid_filter(arg);\n"
        "        return 0;\n"
        "#endif\n",
        "#ifdef CMD_SUSFS_SET_PRIORITY_UID_FILTER\n"
        "    case CMD_SUSFS_SET_PRIORITY_UID_FILTER:\n"
        "        susfs_set_priority_uid_filter(arg);\n"
        "        return 0;\n"
        "#endif\n"
        "#ifdef CMD_SUSFS_SET_SUS_PATH_UID_FILTER\n"
        "    case CMD_SUSFS_SET_SUS_PATH_UID_FILTER:\n"
        "        susfs_set_sus_path_uid_filter(arg);\n"
        "        return 0;\n"
        "#endif\n",
        "CMD_SUSFS_SET_SUS_PATH_UID_FILTER",
    ),
])

# 3. hook/arm64/patch_memory.c: Linux < 5.6 arm64 uses pud_sect/pmd_sect (no pud_leaf/pmd_leaf)
patch_file("hook/arm64/patch_memory.c", [
    (
        "    pud = pud_offset(p4d, addr);\n"
        "    if (pud_none(*pud) || pud_bad(*pud))\n"
        "        goto fail;\n"
        "#if defined(pud_leaf)\n"
        "    if (pud_leaf(*pud)) {\n"
        "        return __pud_to_phys(*pud) + ((addr & ~PUD_MASK));\n"
        "    }\n"
        "#endif\n\n"
        "    pmd = pmd_offset(pud, addr);\n"
        "#if defined(pmd_leaf)\n"
        "    if (pmd_leaf(*pmd)) {\n"
        "        return __pmd_to_phys(*pmd) + ((addr & ~PMD_MASK));\n"
        "    }\n"
        "#endif\n\n"
        "    if (pmd_none(*pmd) || pmd_bad(*pmd))\n"
        "        goto fail;\n",
        "    pud = pud_offset(p4d, addr);\n"
        "    if (pud_none(*pud))\n"
        "        goto fail;\n"
        "#if defined(pud_leaf)\n"
        "    if (pud_leaf(*pud)) {\n"
        "        return (__pud_to_phys(*pud) & PUD_MASK) + ((addr & ~PUD_MASK));\n"
        "    }\n"
        "#elif defined(pud_sect) || LINUX_VERSION_CODE < KERNEL_VERSION(5, 6, 0)\n"
        "    if (pud_sect(*pud)) {\n"
        "        return (__pud_to_phys(*pud) & PUD_MASK) + ((addr & ~PUD_MASK));\n"
        "    }\n"
        "#endif\n"
        "    if (pud_bad(*pud))\n"
        "        goto fail;\n\n"
        "    pmd = pmd_offset(pud, addr);\n"
        "    if (pmd_none(*pmd))\n"
        "        goto fail;\n"
        "#if defined(pmd_leaf)\n"
        "    if (pmd_leaf(*pmd)) {\n"
        "        return (__pmd_to_phys(*pmd) & PMD_MASK) + ((addr & ~PMD_MASK));\n"
        "    }\n"
        "#elif defined(pmd_sect) || LINUX_VERSION_CODE < KERNEL_VERSION(5, 6, 0)\n"
        "    if (pmd_sect(*pmd)) {\n"
        "        return (__pmd_to_phys(*pmd) & PMD_MASK) + ((addr & ~PMD_MASK));\n"
        "    }\n"
        "#endif\n"
        "    if (pmd_bad(*pmd))\n"
        "        goto fail;\n",
        "if (pmd_sect(*pmd))",
    ),
])

print("==> FinaSU OP8 Linux 4.19 adaptations applied cleanly (native legacy.mk mode).")
PY_NATIVE
    exit 0
fi

echo "==> Applying FinaSU Linux 4.19 compatibility adaptations to $KSU_DIR"

HAS_KERNEL_NOFAULT=0
HAS_USER_NOFAULT=0
if [ -f include/linux/uaccess.h ]; then
  grep -q 'copy_from_kernel_nofault(' include/linux/uaccess.h && HAS_KERNEL_NOFAULT=1
  grep -q 'strncpy_from_user_nofault(' include/linux/uaccess.h && HAS_USER_NOFAULT=1
fi

# 1. Shared Linux 4.19 compatibility header (force-included via Kbuild ccflags-y)
cat > "$KSU_DIR/include/compat_419.h" <<EOF
#ifndef __KSU_COMPAT_419_H
#define __KSU_COMPAT_419_H

#include <linux/version.h>
#include <linux/types.h>
#include <linux/errno.h>
#include <linux/sched.h>
#include <linux/sched/task.h>
#include <linux/sched/signal.h>
#include <linux/uaccess.h>

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 4, 0)
#ifndef MODULE_IMPORT_NS
#define MODULE_IMPORT_NS(ns)
#endif
#ifndef untagged_addr
#define untagged_addr(addr) (addr)
#endif
#endif

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 9, 0)
#ifndef TWA_RESUME
#define TWA_RESUME true
#endif
#endif

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 8, 0) && !${HAS_KERNEL_NOFAULT}
#define copy_from_kernel_nofault(dst, src, size) probe_kernel_read(dst, src, size)
#define copy_to_kernel_nofault(dst, src, size) probe_kernel_write(dst, src, size)
#endif

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 8, 0) && !${HAS_USER_NOFAULT}
static inline long strncpy_from_user_nofault(char *dst, const void __user *unsafe_addr, long count)
{
    mm_segment_t old_fs = get_fs();
    long ret;

    if (unlikely(count <= 0))
        return 0;

    set_fs(USER_DS);
    pagefault_disable();
    ret = strncpy_from_user(dst, unsafe_addr, count);
    pagefault_enable();
    set_fs(old_fs);

    if (ret >= count) {
        ret = count;
        dst[ret - 1] = '\0';
    } else if (ret >= 0) {
        ret++;
    }
    return ret;
}

static inline long copy_from_user_nofault(void *dst, const void __user *src, size_t size)
{
    long ret = -EFAULT;
    mm_segment_t old_fs = get_fs();

    set_fs(USER_DS);
    if (access_ok(VERIFY_READ, src, size)) {
        pagefault_disable();
        ret = __copy_from_user_inatomic(dst, src, size);
        pagefault_enable();
    }
    set_fs(old_fs);
    return ret ? -EFAULT : 0;
}

static inline long copy_to_user_nofault(void __user *dst, const void *src, size_t size)
{
    long ret = -EFAULT;
    mm_segment_t old_fs = get_fs();

    set_fs(USER_DS);
    if (access_ok(VERIFY_WRITE, dst, size)) {
        pagefault_disable();
        ret = __copy_to_user_inatomic(dst, src, size);
        pagefault_enable();
    }
    set_fs(old_fs);
    return ret ? -EFAULT : 0;
}
#endif

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 9, 0)
struct path;
extern int path_umount(struct path *path, int flags);
extern int path_mount(const char *dev_name, struct path *path, const char *type_page,
                      unsigned long flags, void *data_page);
#endif

#endif /* __KSU_COMPAT_419_H */
EOF

# 2. Runtime helpers for Linux 4.19 (path_umount/path_mount shims + optional KSU_NO_PREINIT stubs)
cat > "$KSU_DIR/compat_419.c" <<'EOF'
#include <linux/version.h>
#include <linux/fs.h>
#include <linux/namei.h>
#include <linux/path.h>
#include <linux/slab.h>
#include <linux/syscalls.h>
#include <linux/uaccess.h>
#include <linux/limits.h>

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 9, 0)
/*
 * Weak fallbacks for kernels (< 5.9) without backported path_umount()/path_mount().
 * If the kernel tree already provides strong definitions, they win automatically.
 */
int __weak path_umount(struct path *path, int flags)
{
    char *buf;
    char *p;
    mm_segment_t old_fs;
    int ret;

    if (!path)
        return -EINVAL;

    buf = kmalloc(PATH_MAX, GFP_KERNEL);
    if (!buf) {
        path_put(path);
        return -ENOMEM;
    }

    p = d_path(path, buf, PATH_MAX);
    path_put(path);
    if (IS_ERR(p)) {
        ret = PTR_ERR(p);
        goto out;
    }

    old_fs = get_fs();
    set_fs(KERNEL_DS);
    ret = ksys_umount((char __user *)p, flags);
    set_fs(old_fs);

out:
    kfree(buf);
    return ret;
}

int __weak path_mount(const char *dev_name, struct path *path, const char *type_page,
                      unsigned long flags, void *data_page)
{
    char *buf;
    char *p;
    mm_segment_t old_fs;
    int ret;

    if (!path)
        return -EINVAL;

    buf = kmalloc(PATH_MAX, GFP_KERNEL);
    if (!buf)
        return -ENOMEM;

    p = d_path(path, buf, PATH_MAX);
    if (IS_ERR(p)) {
        ret = PTR_ERR(p);
        goto out;
    }

    old_fs = get_fs();
    set_fs(KERNEL_DS);
    ret = (int)do_mount(dev_name, (const char __user *)p, type_page, flags, data_page);
    set_fs(old_fs);

out:
    kfree(buf);
    return ret;
}
#endif

#ifdef KSU_NO_PREINIT
struct filename;
struct user_arg_ptr;

int __weak ksu_setup_preinit_file(struct filename **filename_ptr, struct user_arg_ptr *argv_user)
{
    (void)filename_ptr;
    (void)argv_user;
    return 0;
}

int __weak ksu_preinit_handle_post_execveat(int *fd, struct filename **filename_ptr, void *argv_user,
                                            void *envp_user, int *flags, int *retval, int *preinit_fd)
{
    (void)fd;
    (void)filename_ptr;
    (void)argv_user;
    (void)envp_user;
    (void)flags;
    (void)retval;
    (void)preinit_fd;
    return 0;
}
#endif
EOF

# 3. Patch FinaSU source files in-place with strict assertions
python3 - "$KSU_DIR" <<'PY'
import os
import sys

ksu_dir = sys.argv[1]


def patch_file(rel_path, replacements):
    full_path = os.path.join(ksu_dir, rel_path)
    with open(full_path, "r", encoding="utf-8") as f:
        text = f.read()
    changed = False
    for old, new, marker in replacements:
        if marker in text:
            continue
        if old not in text:
            raise RuntimeError(f"Anchor not found in {rel_path}: {old[:100]!r}")
        if text.count(old) != 1:
            raise RuntimeError(f"Anchor matched {text.count(old)} times in {rel_path}: {old[:100]!r}")
        text = text.replace(old, new, 1)
        changed = True
    if changed:
        with open(full_path, "w", encoding="utf-8") as f:
            f.write(text)
        print(f"  patched {rel_path}")
    else:
        print(f"  already patched {rel_path}")


# 3a. Kbuild: add compat_419.o, force-include compat_419.h, and pick a working linker for preinit runner
#     (On Ubuntu 26.04, prebuilt LLVM-19.1.7 ld.lld fails to launch due to missing libxml2.so.2, while
#      native /usr/bin/ld.lld works; if neither works, fall back to $(LD) and drop -z noseparate-code
#      for GNU ld < 2.31 which already lays out PT_LOAD contiguously by default.)
patch_file("Kbuild", [
    (
        "kernelsu-objs := core/init.o\n",
        "kernelsu-objs := core/init.o\nkernelsu-objs += compat_419.o\n",
        "compat_419.o",
    ),
    (
        "ccflags-y += -I$(KSU_KERNEL_DIR) -I$(KSU_KERNEL_DIR)/include\n",
        "ccflags-y += -I$(KSU_KERNEL_DIR) -I$(KSU_KERNEL_DIR)/include\n"
        "ccflags-y += -include $(KSU_KERNEL_DIR)/include/compat_419.h\n",
        "compat_419.h",
    ),
    (
        "KSU_RUNNER_LDFLAGS := -static -nostdlib -e _start --gc-sections -s \\\n"
        "\t-z max-page-size=0x10000 -z noseparate-code\n\n"
        "quiet_cmd_ksu_runner = RUNNER  $@\n"
        "      cmd_ksu_runner = $(CC) $(KSU_RUNNER_CFLAGS) -c -o $@.o $< && \\\n"
        "\t\t$(LD) $(KSU_RUNNER_LDFLAGS) -o $@ $@.o && \\\n"
        "\t\trm -f $@.o\n",
        "KSU_RUNNER_LD := $(strip $(shell \\\n"
        "\tfor l in ld.lld /usr/bin/ld.lld; do \\\n"
        "\t\tif \"$$l\" --version >/dev/null 2>&1; then echo \"$$l\"; break; fi; \\\n"
        "\tdone))\n"
        "ifeq ($(KSU_RUNNER_LD),)\n"
        "KSU_RUNNER_LD := $(LD)\n"
        "endif\n"
        "KSU_RUNNER_NOSEP := $(shell \\\n"
        "\tif $(KSU_RUNNER_LD) --version 2>&1 | grep -qi LLD || \\\n"
        "\t   $(KSU_RUNNER_LD) --help 2>&1 | grep -q -- 'noseparate-code'; then \\\n"
        "\t\techo -z noseparate-code; \\\n"
        "\tfi)\n"
        "KSU_RUNNER_LDFLAGS := -static -nostdlib -e _start --gc-sections -s \\\n"
        "\t-z max-page-size=0x10000 $(KSU_RUNNER_NOSEP)\n\n"
        "quiet_cmd_ksu_runner = RUNNER  $@\n"
        "      cmd_ksu_runner = $(CC) $(KSU_RUNNER_CFLAGS) -c -o $@.o $< && \\\n"
        "\t\t$(KSU_RUNNER_LD) $(KSU_RUNNER_LDFLAGS) -o $@ $@.o && \\\n"
        "\t\trm -f $@.o\n",
        "KSU_RUNNER_LD :=",
    ),
])

# 3b. infra/su_mount_ns.c: <uapi/linux/mount.h> does not exist on < 5.2
patch_file("infra/su_mount_ns.c", [
    (
        "#include <uapi/linux/mount.h>\n",
        "#include <linux/version.h>\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 2, 0)\n"
        "#include <uapi/linux/mount.h>\n"
        "#else\n"
        "#include <linux/mount.h>\n"
        "#endif\n",
        "KERNEL_VERSION(5, 2, 0)",
    ),
])

# 3c. sulog/event.c: <linux/minmax.h> does not exist on < 5.10
patch_file("sulog/event.c", [
    (
        "#include <linux/minmax.h>\n",
        "#include <linux/version.h>\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 10, 0)\n"
        "#include <linux/minmax.h>\n"
        "#else\n"
        "#include <linux/kernel.h>\n"
        "#endif\n",
        "KERNEL_VERSION(5, 10, 0)",
    ),
])

# 3d. preinit/runner/nolibc/sys/mount.h: UAPI linux/mount.h was split out of linux/fs.h in 5.2
patch_file("preinit/runner/nolibc/sys/mount.h", [
    (
        "#include <linux/mount.h>\n",
        "#if defined(__has_include)\n"
        "#if __has_include(<linux/mount.h>)\n"
        "#include <linux/mount.h>\n"
        "#else\n"
        "#include <linux/fs.h>\n"
        "#endif\n"
        "#else\n"
        "#include <linux/mount.h>\n"
        "#endif\n",
        "__has_include(<linux/mount.h>)",
    ),
])

# 3e. infra/seccomp_cache.c: seccomp action cache was introduced in 5.11
patch_file("infra/seccomp_cache.c", [
    (
        "struct action_cache {\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 11, 0)\n"
        "struct action_cache {\n",
        "KERNEL_VERSION(5, 11, 0)",
    ),
    (
        "#ifdef SECCOMP_ARCH_COMPAT\n"
        "    if (nr >= 0 && nr < SECCOMP_ARCH_COMPAT_NR) {\n"
        "        set_bit(nr, filter->cache.allow_compat);\n"
        "    }\n"
        "#endif\n"
        "}\n",
        "#ifdef SECCOMP_ARCH_COMPAT\n"
        "    if (nr >= 0 && nr < SECCOMP_ARCH_COMPAT_NR) {\n"
        "        set_bit(nr, filter->cache.allow_compat);\n"
        "    }\n"
        "#endif\n"
        "}\n"
        "#else\n"
        "void ksu_seccomp_clear_cache(struct seccomp_filter *filter, int nr)\n"
        "{\n"
        "    (void)filter;\n"
        "    (void)nr;\n"
        "}\n\n"
        "void ksu_seccomp_allow_cache(struct seccomp_filter *filter, int nr)\n"
        "{\n"
        "    (void)filter;\n"
        "    (void)nr;\n"
        "}\n"
        "#endif /* LINUX_VERSION_CODE >= 5.11 */\n",
        "/* LINUX_VERSION_CODE >= 5.11 */",
    ),
])

# 3f. policy/app_profile.c: < 5.9 has no seccomp.filter_count or seccomp_filter_release()
patch_file("policy/app_profile.c", [
    (
        "static void disable_seccomp(void)\n"
        "{\n"
        "    struct task_struct *fake;\n",
        "static void disable_seccomp(void)\n"
        "{\n"
        "#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 9, 0)\n"
        "    struct task_struct *fake = kmalloc(sizeof(*fake), GFP_KERNEL);\n"
        "    if (!fake) {\n"
        "        pr_warn(\"failed to alloc fake task_struct\\n\");\n"
        "        return;\n"
        "    }\n"
        "    spin_lock_irq(&current->sighand->siglock);\n"
        "    clear_thread_flag(TIF_SECCOMP);\n"
        "    memcpy(fake, current, sizeof(*fake));\n"
        "    current->seccomp.mode = 0;\n"
        "    current->seccomp.filter = NULL;\n"
        "    spin_unlock_irq(&current->sighand->siglock);\n"
        "    put_seccomp_filter(fake);\n"
        "    kfree(fake);\n"
        "    return;\n"
        "#else\n"
        "    struct task_struct *fake;\n",
        "put_seccomp_filter(fake);",
    ),
    (
        "    seccomp_filter_release(fake);\n"
        "    kfree(fake);\n"
        "}\n",
        "    seccomp_filter_release(fake);\n"
        "    kfree(fake);\n"
        "#endif\n"
        "}\n",
        "    seccomp_filter_release(fake);\n    kfree(fake);\n#endif\n}",
    ),
])

# 3g. infra/file_wrapper.c: iopoll (>= 5.1) and remap_file_range (>= 4.20)
patch_file("infra/file_wrapper.c", [
    (
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)\n"
        "static int ksu_wrapper_iopoll(struct kiocb *kiocb, struct io_comp_batch *icb, unsigned int v)\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)\n"
        "static int ksu_wrapper_iopoll(struct kiocb *kiocb, struct io_comp_batch *icb, unsigned int v)\n",
        "KERNEL_VERSION(5, 1, 0)",
    ),
    (
        "    return orig->f_op->iopoll(kiocb, spin);\n"
        "}\n"
        "#endif\n",
        "    return orig->f_op->iopoll(kiocb, spin);\n"
        "}\n"
        "#endif\n"
        "#endif /* >= 5.1 iopoll */\n",
        "/* >= 5.1 iopoll */",
    ),
    (
        "static loff_t ksu_wrapper_remap_file_range(struct file *file_in, loff_t pos_in, struct file *file_out, loff_t pos_out,\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(4, 20, 0)\n"
        "static loff_t ksu_wrapper_remap_file_range(struct file *file_in, loff_t pos_in, struct file *file_out, loff_t pos_out,\n",
        "KERNEL_VERSION(4, 20, 0)",
    ),
    (
        "        return orig->f_op->remap_file_range(orig, pos_in, file_out, pos_out, len, remap_flags);\n"
        "    }\n"
        "}\n",
        "        return orig->f_op->remap_file_range(orig, pos_in, file_out, pos_out, len, remap_flags);\n"
        "    }\n"
        "}\n"
        "#endif /* >= 4.20 remap_file_range */\n",
        "/* >= 4.20 remap_file_range */",
    ),
    (
        "    p->ops.iopoll = fp->f_op->iopoll ? ksu_wrapper_iopoll : NULL;\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n"
        "    p->ops.iopoll = fp->f_op->iopoll ? ksu_wrapper_iopoll : NULL;\n"
        "#endif\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n    p->ops.iopoll",
    ),
    (
        "    p->ops.remap_file_range = fp->f_op->remap_file_range ? ksu_wrapper_remap_file_range : NULL;\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(4, 20, 0)\n"
        "    p->ops.remap_file_range = fp->f_op->remap_file_range ? ksu_wrapper_remap_file_range : NULL;\n"
        "#endif\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(4, 20, 0)\n    p->ops.remap_file_range",
    ),
])

# 3h. manager/pkg_observer.c: fsnotify_ops.handle_event on < 5.9
patch_file("manager/pkg_observer.c", [
    (
        "static int ksu_handle_inode_event(struct fsnotify_mark *mark, u32 mask, struct inode *inode, struct inode *dir,\n"
        "                                  const struct qstr *file_name, u32 cookie)\n"
        "{\n"
        "    if (!file_name)\n"
        "        return 0;\n"
        "    if (mask & FS_ISDIR)\n"
        "        return 0;\n"
        "    if (file_name->len == 13 && !memcmp(file_name->name, \"packages.list\", 13)) {\n"
        "        pr_info(\"packages.list detected: %d\\n\", mask);\n"
        "        ksu_defer_track_throne();\n"
        "    }\n"
        "    return 0;\n"
        "}\n\n"
        "static void ksu_free_mark(struct fsnotify_mark *mark)\n"
        "{\n"
        "    kfree(mark);\n"
        "}\n\n"
        "static const struct fsnotify_ops ksu_ops = {\n"
        "    .handle_inode_event = ksu_handle_inode_event,\n"
        "    .free_mark = ksu_free_mark,\n"
        "};\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "static int ksu_handle_inode_event(struct fsnotify_mark *mark, u32 mask, struct inode *inode, struct inode *dir,\n"
        "                                  const struct qstr *file_name, u32 cookie)\n"
        "{\n"
        "    if (!file_name)\n"
        "        return 0;\n"
        "    if (mask & FS_ISDIR)\n"
        "        return 0;\n"
        "    if (file_name->len == 13 && !memcmp(file_name->name, \"packages.list\", 13)) {\n"
        "        pr_info(\"packages.list detected: %d\\n\", mask);\n"
        "        ksu_defer_track_throne();\n"
        "    }\n"
        "    return 0;\n"
        "}\n"
        "#else\n"
        "static int ksu_handle_event(struct fsnotify_group *group, struct inode *inode, u32 mask, const void *data,\n"
        "                            int data_type, const unsigned char *file_name, u32 cookie,\n"
        "                            struct fsnotify_iter_info *iter_info)\n"
        "{\n"
        "    (void)group;\n"
        "    (void)inode;\n"
        "    (void)data;\n"
        "    (void)data_type;\n"
        "    (void)cookie;\n"
        "    (void)iter_info;\n"
        "    if (!file_name)\n"
        "        return 0;\n"
        "    if (mask & FS_ISDIR)\n"
        "        return 0;\n"
        "    if (strcmp((const char *)file_name, \"packages.list\") == 0) {\n"
        "        pr_info(\"packages.list detected: %d\\n\", mask);\n"
        "        ksu_defer_track_throne();\n"
        "    }\n"
        "    return 0;\n"
        "}\n"
        "#endif\n\n"
        "static void ksu_free_mark(struct fsnotify_mark *mark)\n"
        "{\n"
        "    kfree(mark);\n"
        "}\n\n"
        "static const struct fsnotify_ops ksu_ops = {\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "    .handle_inode_event = ksu_handle_inode_event,\n"
        "#else\n"
        "    .handle_event = ksu_handle_event,\n"
        "#endif\n"
        "    .free_mark = ksu_free_mark,\n"
        "};\n",
        "ksu_handle_event(",
    ),
])

# 3i. feature/path_hide.c: openat2 / struct open_how was introduced in 5.6
patch_file("feature/path_hide.c", [
    (
        "#if defined(__aarch64__)\n",
        "#if defined(__aarch64__) && LINUX_VERSION_CODE >= KERNEL_VERSION(5, 6, 0)\n",
        "KERNEL_VERSION(5, 6, 0)",
    ),
])

# 3j. selinux/sepolicy.h: provide struct selinux_policy shim + dup/destroy policydb on < 5.9
patch_file("selinux/sepolicy.h", [
    (
        "#include \"ss/policydb.h\"\n\n"
        "struct selinux_policy *ksu_dup_sepolicy(struct selinux_policy *old_pol);\n\n"
        "void ksu_destroy_sepolicy(struct selinux_policy *orig);\n",
        "#include <linux/version.h>\n"
        "#include \"ss/policydb.h\"\n\n"
        "#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 9, 0)\n"
        "struct sidtab;\n"
        "struct selinux_policy {\n"
        "    struct sidtab *sidtab;\n"
        "    struct policydb policydb;\n"
        "    u32 latest_granting;\n"
        "};\n"
        "int ksu_dup_policydb(struct policydb *old_db, struct policydb *new_db);\n"
        "void ksu_destroy_policydb(struct policydb *db);\n"
        "#endif\n\n"
        "struct selinux_policy *ksu_dup_sepolicy(struct selinux_policy *old_pol);\n\n"
        "void ksu_destroy_sepolicy(struct selinux_policy *orig);\n",
        "ksu_dup_policydb(",
    ),
])

# 3k. selinux/sepolicy.c: flex_array (< 5.1), legacy filename_trans (< 5.7), legacy dup_policydb (< 5.9)
patch_file("selinux/sepolicy.c", [
    (
        "    for (i = 0; i < db->te_avtab.nslot; i++) {\n"
        "        prev = NULL;\n"
        "        for (n = db->te_avtab.htable[i]; n; prev = n, n = n->next) {\n"
        "            if (n != node)\n"
        "                continue;\n\n"
        "            if (prev)\n"
        "                prev->next = n->next;\n"
        "            else\n"
        "                db->te_avtab.htable[i] = n->next;\n\n"
        "            if (db->te_avtab.nel > 0)\n"
        "                db->te_avtab.nel--;\n\n"
        "            if (n->key.specified & AVTAB_XPERMS)\n"
        "                // specified and driver are u8, perms.p holds 8 u32s\n"
        "                shrink_size += sizeof(n->datum.u.xperms->specified) + sizeof(n->datum.u.xperms->driver) +\n"
        "                               sizeof(n->datum.u.xperms->perms.p);\n"
        "            else\n"
        "                // data is u32\n"
        "                shrink_size += sizeof(n->datum.u.data);\n"
        "            n->next = NULL;\n"
        "            removed.htable[0] = n;\n"
        "            removed.nel = 1;\n"
        "            avtab_destroy(&removed);\n"
        "            if (db->len >= shrink_size)\n"
        "                db->len -= shrink_size;\n"
        "            return true;\n"
        "        }\n"
        "    }\n",
        "    for (i = 0; i < db->te_avtab.nslot; i++) {\n"
        "        prev = NULL;\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n"
        "        for (n = db->te_avtab.htable[i]; n; prev = n, n = n->next) {\n"
        "            if (n != node)\n"
        "                continue;\n\n"
        "            if (prev)\n"
        "                prev->next = n->next;\n"
        "            else\n"
        "                db->te_avtab.htable[i] = n->next;\n\n"
        "            if (db->te_avtab.nel > 0)\n"
        "                db->te_avtab.nel--;\n\n"
        "            if (n->key.specified & AVTAB_XPERMS)\n"
        "                shrink_size += sizeof(n->datum.u.xperms->specified) + sizeof(n->datum.u.xperms->driver) +\n"
        "                               sizeof(n->datum.u.xperms->perms.p);\n"
        "            else\n"
        "                shrink_size += sizeof(n->datum.u.data);\n"
        "            n->next = NULL;\n"
        "            removed.htable[0] = n;\n"
        "            removed.nel = 1;\n"
        "            avtab_destroy(&removed);\n"
        "            if (db->len >= shrink_size)\n"
        "                db->len -= shrink_size;\n"
        "            return true;\n"
        "        }\n"
        "#else\n"
        "        for (n = flex_array_get_ptr(db->te_avtab.htable, i); n; prev = n, n = n->next) {\n"
        "            if (n != node)\n"
        "                continue;\n\n"
        "            if (prev)\n"
        "                prev->next = n->next;\n"
        "            else\n"
        "                flex_array_put_ptr(db->te_avtab.htable, i, n->next, GFP_KERNEL | __GFP_ZERO);\n\n"
        "            if (db->te_avtab.nel > 0)\n"
        "                db->te_avtab.nel--;\n\n"
        "            if ((n->key.specified & AVTAB_XPERMS) && n->datum.u.xperms)\n"
        "                shrink_size += sizeof(n->datum.u.xperms->specified) + sizeof(n->datum.u.xperms->driver) +\n"
        "                               sizeof(n->datum.u.xperms->perms.p);\n"
        "            else\n"
        "                shrink_size += sizeof(n->datum.u.data);\n"
        "            n->next = NULL;\n"
        "            flex_array_put_ptr(removed.htable, 0, n, GFP_KERNEL | __GFP_ZERO);\n"
        "            removed.nel = 1;\n"
        "            avtab_destroy(&removed);\n"
        "            if (db->len >= shrink_size)\n"
        "                db->len -= shrink_size;\n"
        "            return true;\n"
        "        }\n"
        "#endif\n"
        "    }\n",
        "flex_array_get_ptr(db->te_avtab.htable",
    ),
    (
        "    struct type_datum *src, *tgt, *def;\n"
        "    struct class_datum *cls;\n"
        "    struct filename_trans_key *new_key = NULL;\n"
        "    int rc;\n",
        "    struct type_datum *src, *tgt, *def;\n"
        "    struct class_datum *cls;\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 7, 0)\n"
        "    struct filename_trans_key *new_key = NULL;\n"
        "    int rc;\n"
        "#endif\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 7, 0)\n    struct filename_trans_key",
    ),
    (
        "    struct filename_trans_key key;\n"
        "    key.ttype = tgt->value;\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 7, 0)\n"
        "    struct filename_trans_key key;\n"
        "    key.ttype = tgt->value;\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 7, 0)\n    struct filename_trans_key key;",
    ),
    (
        "free_name:\n"
        "    kfree(new_key->name);\n"
        "free_key:\n"
        "    kfree(new_key);\n"
        "free_trans:\n"
        "    kfree(trans);\n"
        "out:\n"
        "    return false;\n"
        "}\n",
        "free_name:\n"
        "    kfree(new_key->name);\n"
        "free_key:\n"
        "    kfree(new_key);\n"
        "free_trans:\n"
        "    kfree(trans);\n"
        "out:\n"
        "    return false;\n"
        "#else\n"
        "    {\n"
        "        struct filename_trans key;\n"
        "        struct filename_trans_datum *trans;\n\n"
        "        key.stype = src->value;\n"
        "        key.ttype = tgt->value;\n"
        "        key.tclass = cls->value;\n"
        "        key.name = o;\n\n"
        "        trans = hashtab_search(db->filename_trans, &key);\n"
        "        if (trans) {\n"
        "            trans->otype = def->value;\n"
        "            return true;\n"
        "        }\n"
        "        trans = kzalloc(sizeof(*trans), GFP_KERNEL);\n"
        "        if (!trans)\n"
        "            return false;\n"
        "        {\n"
        "            struct filename_trans *new_key = kzalloc(sizeof(*new_key), GFP_KERNEL);\n"
        "            if (!new_key) {\n"
        "                kfree(trans);\n"
        "                return false;\n"
        "            }\n"
        "            *new_key = key;\n"
        "            new_key->name = kstrdup(o, GFP_KERNEL);\n"
        "            if (!new_key->name) {\n"
        "                kfree(new_key);\n"
        "                kfree(trans);\n"
        "                return false;\n"
        "            }\n"
        "            trans->otype = def->value;\n"
        "            if (hashtab_insert(db->filename_trans, new_key, trans)) {\n"
        "                kfree(new_key->name);\n"
        "                kfree(new_key);\n"
        "                kfree(trans);\n"
        "                return false;\n"
        "            }\n"
        "        }\n"
        "        return ebitmap_set_bit(&db->filename_trans_ttypes, tgt->value, 1) == 0;\n"
        "    }\n"
        "#endif\n"
        "}\n",
        "key.stype = src->value;",
    ),
    (
        "    struct ebitmap *new_type_attr_map_array =\n"
        "        ksu_kvrealloc(db->type_attr_map_array, value * sizeof(struct ebitmap), (value - 1) * sizeof(struct ebitmap));\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n"
        "    struct ebitmap *new_type_attr_map_array =\n"
        "        ksu_kvrealloc(db->type_attr_map_array, value * sizeof(struct ebitmap), (value - 1) * sizeof(struct ebitmap));\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n    struct ebitmap *new_type_attr_map_array",
    ),
    (
        "    int i;\n"
        "    for (i = 0; i < db->p_roles.nprim; ++i) {\n"
        "        ebitmap_set_bit(&db->role_val_to_struct[i]->types, value - 1, 1);\n"
        "    }\n\n"
        "#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION\n"
        "    susfs_add_sus_type(type_name, type->value);\n"
        "#endif\n"
        "    return true;\n"
        "}\n",
        "    int i;\n"
        "    for (i = 0; i < db->p_roles.nprim; ++i) {\n"
        "        ebitmap_set_bit(&db->role_val_to_struct[i]->types, value - 1, 1);\n"
        "    }\n"
        "#else\n"
        "    {\n"
        "        struct flex_array *new_type_attr_map_array =\n"
        "            flex_array_alloc(sizeof(struct ebitmap), db->p_types.nprim, GFP_KERNEL | __GFP_ZERO);\n"
        "        struct flex_array *new_type_val_to_struct =\n"
        "            flex_array_alloc(sizeof(struct type_datum *), db->p_types.nprim, GFP_KERNEL | __GFP_ZERO);\n"
        "        struct flex_array *new_val_to_name_types =\n"
        "            flex_array_alloc(sizeof(char *), db->symtab[SYM_TYPES].nprim, GFP_KERNEL | __GFP_ZERO);\n"
        "        struct flex_array *old_fa;\n"
        "        void *old_elem;\n"
        "        int j, i;\n\n"
        "        if (!new_type_attr_map_array || !new_type_val_to_struct || !new_val_to_name_types) {\n"
        "            if (new_type_attr_map_array)\n"
        "                flex_array_free(new_type_attr_map_array);\n"
        "            if (new_type_val_to_struct)\n"
        "                flex_array_free(new_type_val_to_struct);\n"
        "            if (new_val_to_name_types)\n"
        "                flex_array_free(new_val_to_name_types);\n"
        "            pr_err(\"add_type: alloc flex_array failed\\n\");\n"
        "            return false;\n"
        "        }\n\n"
        "        if (flex_array_prealloc(new_type_attr_map_array, 0, db->p_types.nprim, GFP_KERNEL | __GFP_ZERO) ||\n"
        "            flex_array_prealloc(new_type_val_to_struct, 0, db->p_types.nprim, GFP_KERNEL | __GFP_ZERO) ||\n"
        "            flex_array_prealloc(new_val_to_name_types, 0, db->symtab[SYM_TYPES].nprim, GFP_KERNEL | __GFP_ZERO)) {\n"
        "            flex_array_free(new_type_attr_map_array);\n"
        "            flex_array_free(new_type_val_to_struct);\n"
        "            flex_array_free(new_val_to_name_types);\n"
        "            pr_err(\"add_type: prealloc flex_array failed\\n\");\n"
        "            return false;\n"
        "        }\n\n"
        "        for (j = 0; j < db->type_attr_map_array->total_nr_elements; j++) {\n"
        "            old_elem = flex_array_get(db->type_attr_map_array, j);\n"
        "            if (old_elem)\n"
        "                flex_array_put(new_type_attr_map_array, j, old_elem, GFP_KERNEL | __GFP_ZERO);\n"
        "        }\n"
        "        for (j = 0; j < db->type_val_to_struct_array->total_nr_elements; j++) {\n"
        "            old_elem = flex_array_get_ptr(db->type_val_to_struct_array, j);\n"
        "            if (old_elem)\n"
        "                flex_array_put_ptr(new_type_val_to_struct, j, old_elem, GFP_KERNEL | __GFP_ZERO);\n"
        "        }\n"
        "        for (j = 0; j < db->sym_val_to_name[SYM_TYPES]->total_nr_elements; j++) {\n"
        "            old_elem = flex_array_get_ptr(db->sym_val_to_name[SYM_TYPES], j);\n"
        "            if (old_elem)\n"
        "                flex_array_put_ptr(new_val_to_name_types, j, old_elem, GFP_KERNEL | __GFP_ZERO);\n"
        "        }\n\n"
        "        old_fa = db->type_attr_map_array;\n"
        "        db->type_attr_map_array = new_type_attr_map_array;\n"
        "        if (old_fa)\n"
        "            flex_array_free(old_fa);\n"
        "        ebitmap_init(flex_array_get(db->type_attr_map_array, value - 1));\n"
        "        ebitmap_set_bit(flex_array_get(db->type_attr_map_array, value - 1), value - 1, 1);\n\n"
        "        old_fa = db->type_val_to_struct_array;\n"
        "        db->type_val_to_struct_array = new_type_val_to_struct;\n"
        "        if (old_fa)\n"
        "            flex_array_free(old_fa);\n"
        "        flex_array_put_ptr(db->type_val_to_struct_array, value - 1, type, GFP_KERNEL | __GFP_ZERO);\n\n"
        "        old_fa = db->sym_val_to_name[SYM_TYPES];\n"
        "        db->sym_val_to_name[SYM_TYPES] = new_val_to_name_types;\n"
        "        if (old_fa)\n"
        "            flex_array_free(old_fa);\n"
        "        flex_array_put_ptr(db->sym_val_to_name[SYM_TYPES], value - 1, key, GFP_KERNEL | __GFP_ZERO);\n\n"
        "        for (i = 0; i < db->p_roles.nprim; ++i) {\n"
        "            ebitmap_set_bit(&db->role_val_to_struct[i]->types, value - 1, 1);\n"
        "        }\n"
        "    }\n"
        "#endif\n\n"
        "#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION\n"
        "    susfs_add_sus_type(type_name, type->value);\n"
        "#endif\n"
        "    return true;\n"
        "}\n",
        "flex_array_alloc(sizeof(struct ebitmap)",
    ),
    (
        "static void add_typeattribute_raw(struct policydb *db, struct type_datum *type, struct type_datum *attr)\n"
        "{\n"
        "    struct ebitmap *sattr = &db->type_attr_map_array[type->value - 1];\n",
        "static void add_typeattribute_raw(struct policydb *db, struct type_datum *type, struct type_datum *attr)\n"
        "{\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n"
        "    struct ebitmap *sattr = &db->type_attr_map_array[type->value - 1];\n"
        "#else\n"
        "    struct ebitmap *sattr = flex_array_get(db->type_attr_map_array, type->value - 1);\n"
        "#endif\n",
        "flex_array_get(db->type_attr_map_array, type->value - 1)",
    ),
    (
        "void ksu_destroy_sepolicy(struct selinux_policy *pol)\n"
        "{\n"
        "    policydb_destroy(&pol->policydb);\n"
        "    kfree(pol);\n"
        "}\n",
        "#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 9, 0)\n"
        "void ksu_destroy_policydb(struct policydb *db)\n"
        "{\n"
        "    policydb_destroy(db);\n"
        "}\n\n"
        "int ksu_dup_policydb(struct policydb *old_db, struct policydb *new_db)\n"
        "{\n"
        "    struct policy_file fp = { 0 };\n"
        "    void *data;\n"
        "    int ret = 0;\n"
        "    size_t len;\n\n"
        "    read_lock(&selinux_state.ss->policy_rwlock);\n"
        "    len = old_db->len + (size_t)old_db->p_types.nprim * (sizeof(u32) + sizeof(u64));\n"
        "    read_unlock(&selinux_state.ss->policy_rwlock);\n\n"
        "    data = vmalloc(len);\n"
        "    if (!data) {\n"
        "        pr_err(\"alloc policy buffer len %zu\\n\", len);\n"
        "        return -ENOMEM;\n"
        "    }\n\n"
        "    fp.data = data;\n"
        "    fp.len = len;\n\n"
        "    read_lock(&selinux_state.ss->policy_rwlock);\n"
        "    ret = policydb_write(old_db, &fp);\n"
        "    if (ret) {\n"
        "        pr_err(\"sepolicy: policydb_write: %d\\n\", ret);\n"
        "        read_unlock(&selinux_state.ss->policy_rwlock);\n"
        "        goto out_free_data;\n"
        "    }\n"
        "    len -= fp.len;\n"
        "    read_unlock(&selinux_state.ss->policy_rwlock);\n\n"
        "    {\n"
        "        static const size_t kConfigOff = 20;\n"
        "        if (len >= kConfigOff + sizeof(u32)) {\n"
        "            u32 *config_ptr = (u32 *)((unsigned long)data + kConfigOff);\n"
        "            if (old_db->android_netlink_route)\n"
        "                *config_ptr |= POLICYDB_CONFIG_ANDROID_NETLINK_ROUTE;\n"
        "            if (old_db->android_netlink_getneigh)\n"
        "                *config_ptr |= POLICYDB_CONFIG_ANDROID_NETLINK_GETNEIGH;\n"
        "        }\n"
        "    }\n\n"
        "    fp.data = data;\n"
        "    fp.len = len;\n\n"
        "    ret = policydb_read(new_db, &fp);\n"
        "    if (ret) {\n"
        "        pr_err(\"sepolicy: policydb_read: %d\\n\", ret);\n"
        "        goto out_free_data;\n"
        "    }\n"
        "    new_db->len = len;\n"
        "    vfree(data);\n"
        "    return (int)len;\n\n"
        "out_free_data:\n"
        "    vfree(data);\n"
        "    return ret;\n"
        "}\n"
        "#endif\n\n"
        "void ksu_destroy_sepolicy(struct selinux_policy *pol)\n"
        "{\n"
        "    policydb_destroy(&pol->policydb);\n"
        "    kfree(pol);\n"
        "}\n",
        "int ksu_dup_policydb(",
    ),
])

# 3l. selinux/rules.c: Linux 4.19 (< 5.9) uses selinux_state.ss + selinuxfs_mount->mnt_sb->s_fs_info->mutex
patch_file("selinux/rules.c", [
    (
        "#include <linux/string.h>\n",
        "#include <linux/string.h>\n"
        "#include <linux/rwlock.h>\n"
        "#include <linux/mount.h>\n"
        "#include <linux/vmalloc.h>\n",
        "#include <linux/rwlock.h>",
    ),
    (
        "#define SELINUX_POLICY_INSTEAD_SELINUX_SS\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "#define SELINUX_POLICY_INSTEAD_SELINUX_SS\n"
        "#else\n"
        "struct selinux_fs_info {\n"
        "    struct dentry *bool_dir;\n"
        "    unsigned int bool_num;\n"
        "    char **bool_pending_names;\n"
        "    unsigned int *bool_pending_values;\n"
        "    struct dentry *class_dir;\n"
        "    unsigned long last_class_ino;\n"
        "    bool policy_opened;\n"
        "    struct dentry *policycap_dir;\n"
        "    struct mutex mutex;\n"
        "    unsigned long last_ino;\n"
        "    struct selinux_state *state;\n"
        "    struct super_block *sb;\n"
        "};\n\n"
        "static inline void ksu_lock_sel_mutex_419(void)\n"
        "{\n"
        "    struct selinux_fs_info *fsi = selinuxfs_mount->mnt_sb->s_fs_info;\n"
        "    mutex_lock(&fsi->mutex);\n"
        "}\n\n"
        "static inline void ksu_unlock_sel_mutex_419(void)\n"
        "{\n"
        "    struct selinux_fs_info *fsi = selinuxfs_mount->mnt_sb->s_fs_info;\n"
        "    mutex_unlock(&fsi->mutex);\n"
        "}\n"
        "#endif\n",
        "ksu_lock_sel_mutex_419",
    ),
    (
        "void apply_kernelsu_rules()\n"
        "{\n"
        "    struct selinux_policy *pol, *old_pol;\n"
        "    struct policydb *db;\n\n"
        "    if (!getenforce()) {\n"
        "        pr_info(\"SELinux permissive or disabled, apply rules!\\n\");\n"
        "    }\n\n"
        "    mutex_lock(&selinux_state.policy_mutex);\n\n"
        "    old_pol = rcu_dereference_protected(selinux_state.policy, lockdep_is_held(&selinux_state.policy_mutex));\n"
        "    backup_sepolicy = ksu_dup_sepolicy(old_pol);\n"
        "    if (IS_ERR(backup_sepolicy)) {\n"
        "        pr_err(\"failed to create backup sepolicy: %ld\\n\", PTR_ERR(backup_sepolicy));\n"
        "        backup_sepolicy = NULL;\n"
        "    } else {\n"
        "        backup_sepolicy->sidtab = kzalloc(sizeof(*backup_sepolicy->sidtab), GFP_KERNEL);\n"
        "        if (!backup_sepolicy->sidtab) {\n"
        "            pr_err(\"failed to alloc backup sidtab\\n\");\n"
        "            ksu_destroy_sepolicy(backup_sepolicy);\n"
        "            backup_sepolicy = NULL;\n"
        "        } else {\n"
        "            int ret = policydb_load_isids(&backup_sepolicy->policydb, backup_sepolicy->sidtab);\n"
        "            if (ret) {\n"
        "                pr_err(\"failed to load isids for backup sepolicy: %d!\\n\", ret);\n"
        "                kfree(backup_sepolicy->sidtab);\n"
        "                ksu_destroy_sepolicy(backup_sepolicy);\n"
        "                backup_sepolicy = NULL;\n"
        "            } else {\n"
        "                pr_info(\"backup sepolicy success! latest_granting=%d\\n\", backup_sepolicy->latest_granting);\n"
        "            }\n"
        "        }\n"
        "    }\n"
        "    pol = ksu_dup_sepolicy(old_pol);\n"
        "    if (IS_ERR(pol)) {\n"
        "        pr_err(\"failed to dup selinux_policy: %ld\\n\", PTR_ERR(pol));\n"
        "        goto out_unlock;\n"
        "    }\n\n"
        "    db = &pol->policydb;\n\n"
        "#if !defined(CONFIG_KSU_SUSFS) || !defined(KSU_SUSFS_HAS_TYPE_REGISTRATION)\n"
        "    pol->latest_granting = old_pol->latest_granting + 1;\n"
        "    if (!ksu_set_original_types(db, &old_pol->policydb, pol->latest_granting))\n"
        "        pr_warn(\"failed to save original type metadata, use backup lookups\\n\");\n"
        "#endif\n",
        "void apply_kernelsu_rules()\n"
        "{\n"
        "    struct policydb *db;\n"
        "#ifdef SELINUX_POLICY_INSTEAD_SELINUX_SS\n"
        "    struct selinux_policy *pol, *old_pol;\n"
        "#else\n"
        "    struct policydb *policydb_ptr = &selinux_state.ss->policydb;\n"
        "    struct policydb *oldpolicydb = NULL, *newpolicydb = NULL;\n"
        "    u32 seqno;\n"
        "    int dup_ret;\n"
        "#endif\n\n"
        "    if (!getenforce()) {\n"
        "        pr_info(\"SELinux permissive or disabled, apply rules!\\n\");\n"
        "    }\n\n"
        "#ifdef SELINUX_POLICY_INSTEAD_SELINUX_SS\n"
        "    mutex_lock(&selinux_state.policy_mutex);\n\n"
        "    old_pol = rcu_dereference_protected(selinux_state.policy, lockdep_is_held(&selinux_state.policy_mutex));\n"
        "    backup_sepolicy = ksu_dup_sepolicy(old_pol);\n"
        "    if (IS_ERR(backup_sepolicy)) {\n"
        "        pr_err(\"failed to create backup sepolicy: %ld\\n\", PTR_ERR(backup_sepolicy));\n"
        "        backup_sepolicy = NULL;\n"
        "    } else {\n"
        "        backup_sepolicy->sidtab = kzalloc(sizeof(*backup_sepolicy->sidtab), GFP_KERNEL);\n"
        "        if (!backup_sepolicy->sidtab) {\n"
        "            pr_err(\"failed to alloc backup sidtab\\n\");\n"
        "            ksu_destroy_sepolicy(backup_sepolicy);\n"
        "            backup_sepolicy = NULL;\n"
        "        } else {\n"
        "            int ret = policydb_load_isids(&backup_sepolicy->policydb, backup_sepolicy->sidtab);\n"
        "            if (ret) {\n"
        "                pr_err(\"failed to load isids for backup sepolicy: %d!\\n\", ret);\n"
        "                kfree(backup_sepolicy->sidtab);\n"
        "                ksu_destroy_sepolicy(backup_sepolicy);\n"
        "                backup_sepolicy = NULL;\n"
        "            } else {\n"
        "                pr_info(\"backup sepolicy success! latest_granting=%d\\n\", backup_sepolicy->latest_granting);\n"
        "            }\n"
        "        }\n"
        "    }\n"
        "    pol = ksu_dup_sepolicy(old_pol);\n"
        "    if (IS_ERR(pol)) {\n"
        "        pr_err(\"failed to dup selinux_policy: %ld\\n\", PTR_ERR(pol));\n"
        "        goto out_unlock;\n"
        "    }\n\n"
        "    db = &pol->policydb;\n\n"
        "#if !defined(CONFIG_KSU_SUSFS) || !defined(KSU_SUSFS_HAS_TYPE_REGISTRATION)\n"
        "    pol->latest_granting = old_pol->latest_granting + 1;\n"
        "    if (!ksu_set_original_types(db, &old_pol->policydb, pol->latest_granting))\n"
        "        pr_warn(\"failed to save original type metadata, use backup lookups\\n\");\n"
        "#endif\n"
        "#else\n"
        "    oldpolicydb = kcalloc(2, sizeof(*oldpolicydb), GFP_KERNEL);\n"
        "    if (!oldpolicydb) {\n"
        "        pr_err(\"failed to alloc policydb pair\\n\");\n"
        "        return;\n"
        "    }\n"
        "    newpolicydb = oldpolicydb + 1;\n"
        "    db = newpolicydb;\n\n"
        "    ksu_lock_sel_mutex_419();\n"
        "retry_419:\n"
        "    if (!backup_sepolicy) {\n"
        "        backup_sepolicy = kzalloc(sizeof(*backup_sepolicy), GFP_KERNEL);\n"
        "        if (backup_sepolicy) {\n"
        "            dup_ret = ksu_dup_policydb(policydb_ptr, &backup_sepolicy->policydb);\n"
        "            if (dup_ret < 0) {\n"
        "                pr_err(\"failed to create backup policydb: %d\\n\", dup_ret);\n"
        "                kfree(backup_sepolicy);\n"
        "                backup_sepolicy = NULL;\n"
        "            } else {\n"
        "                backup_sepolicy->latest_granting = selinux_state.ss->latest_granting;\n"
        "                backup_sepolicy->sidtab = kzalloc(sizeof(*backup_sepolicy->sidtab), GFP_KERNEL);\n"
        "                if (!backup_sepolicy->sidtab) {\n"
        "                    ksu_destroy_policydb(&backup_sepolicy->policydb);\n"
        "                    kfree(backup_sepolicy);\n"
        "                    backup_sepolicy = NULL;\n"
        "                } else {\n"
        "                    int ret = policydb_load_isids(&backup_sepolicy->policydb, backup_sepolicy->sidtab);\n"
        "                    if (ret) {\n"
        "                        pr_err(\"failed to load isids for backup sepolicy: %d\\n\", ret);\n"
        "                        kfree(backup_sepolicy->sidtab);\n"
        "                        ksu_destroy_policydb(&backup_sepolicy->policydb);\n"
        "                        kfree(backup_sepolicy);\n"
        "                        backup_sepolicy = NULL;\n"
        "                    } else {\n"
        "                        pr_info(\"backup sepolicy success! latest_granting=%u\\n\", backup_sepolicy->latest_granting);\n"
        "                    }\n"
        "                }\n"
        "            }\n"
        "        }\n"
        "    }\n\n"
        "    seqno = selinux_state.ss->latest_granting;\n"
        "    dup_ret = ksu_dup_policydb(policydb_ptr, db);\n"
        "    if (dup_ret < 0) {\n"
        "        pr_err(\"failed to dup policydb: %d\\n\", dup_ret);\n"
        "        goto out_unlock;\n"
        "    }\n"
        "#endif\n",
        "retry_419:",
    ),
    (
        "    rcu_assign_pointer(selinux_state.policy, pol);\n"
        "    synchronize_rcu();\n"
        "    ksu_destroy_sepolicy(old_pol);\n\n"
        "#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION\n"
        "    reset_avc_cache(0);\n"
        "#else\n"
        "    reset_avc_cache(pol->latest_granting);\n"
        "#endif\n"
        "#ifdef CONFIG_KSU_SUSFS\n"
        "    susfs_set_batch_sid();\n"
        "#endif\n"
        "out_unlock:\n"
        "    mutex_unlock(&selinux_state.policy_mutex);\n"
        "}\n",
        "#ifdef SELINUX_POLICY_INSTEAD_SELINUX_SS\n"
        "    rcu_assign_pointer(selinux_state.policy, pol);\n"
        "    synchronize_rcu();\n"
        "    ksu_destroy_sepolicy(old_pol);\n\n"
        "#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION\n"
        "    reset_avc_cache(0);\n"
        "#else\n"
        "    reset_avc_cache(pol->latest_granting);\n"
        "#endif\n"
        "#ifdef CONFIG_KSU_SUSFS\n"
        "    susfs_set_batch_sid();\n"
        "#endif\n"
        "out_unlock:\n"
        "    mutex_unlock(&selinux_state.policy_mutex);\n"
        "#else\n"
        "    write_lock_irq(&selinux_state.ss->policy_rwlock);\n"
        "    if (selinux_state.ss->latest_granting != seqno) {\n"
        "        write_unlock_irq(&selinux_state.ss->policy_rwlock);\n"
        "        ksu_destroy_policydb(newpolicydb);\n"
        "        memset(newpolicydb, 0, sizeof(*newpolicydb));\n"
        "        goto retry_419;\n"
        "    }\n"
        "    memcpy(oldpolicydb, policydb_ptr, sizeof(*policydb_ptr));\n"
        "#if !defined(CONFIG_KSU_SUSFS) || !defined(KSU_SUSFS_HAS_TYPE_REGISTRATION)\n"
        "    seqno = selinux_state.ss->latest_granting + 1;\n"
        "    selinux_state.ss->latest_granting = seqno;\n"
        "#endif\n"
        "    memcpy(policydb_ptr, newpolicydb, sizeof(*policydb_ptr));\n"
        "#if !defined(CONFIG_KSU_SUSFS) || !defined(KSU_SUSFS_HAS_TYPE_REGISTRATION)\n"
        "    if (!ksu_set_original_types(policydb_ptr, oldpolicydb, seqno))\n"
        "        pr_warn(\"failed to save original type metadata, use backup lookups\\n\");\n"
        "#endif\n"
        "    write_unlock_irq(&selinux_state.ss->policy_rwlock);\n\n"
        "#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION\n"
        "    reset_avc_cache(0);\n"
        "#else\n"
        "    reset_avc_cache(seqno);\n"
        "#endif\n"
        "#ifdef CONFIG_KSU_SUSFS\n"
        "    susfs_set_batch_sid();\n"
        "#endif\n"
        "    ksu_destroy_policydb(oldpolicydb);\n"
        "out_unlock:\n"
        "    kfree(oldpolicydb);\n"
        "    ksu_unlock_sel_mutex_419();\n"
        "#endif\n"
        "}\n",
        "ksu_unlock_sel_mutex_419();\n#endif\n}",
    ),
    (
        "int handle_sepolicy(void __user *user_data, u64 data_len)\n"
        "{\n"
        "    struct selinux_policy *pol, *old_pol;\n"
        "    struct policydb *db;\n",
        "int handle_sepolicy(void __user *user_data, u64 data_len)\n"
        "{\n"
        "#ifdef SELINUX_POLICY_INSTEAD_SELINUX_SS\n"
        "    struct selinux_policy *pol, *old_pol;\n"
        "#else\n"
        "    struct policydb *policydb_ptr = &selinux_state.ss->policydb;\n"
        "    struct policydb *oldpolicydb = NULL, *newpolicydb = NULL;\n"
        "    u32 seqno;\n"
        "    int dup_ret;\n"
        "#endif\n"
        "    struct policydb *db;\n",
        "    struct policydb *policydb_ptr = &selinux_state.ss->policydb;\n    struct policydb *oldpolicydb = NULL, *newpolicydb = NULL;\n    u32 seqno;\n    int dup_ret;\n#endif\n    struct policydb *db;",
    ),
    (
        "    mutex_lock(&selinux_state.policy_mutex);\n\n"
        "    old_pol = rcu_dereference_protected(selinux_state.policy, lockdep_is_held(&selinux_state.policy_mutex));\n"
        "    pol = ksu_dup_sepolicy(old_pol);\n"
        "    if (IS_ERR(pol)) {\n"
        "        ret = PTR_ERR(pol);\n"
        "        pr_err(\"ksu_dup_sepolicy err: %d\\n\", ret);\n"
        "        goto out_unlock;\n"
        "    }\n"
        "    db = &pol->policydb;\n",
        "#ifdef SELINUX_POLICY_INSTEAD_SELINUX_SS\n"
        "    mutex_lock(&selinux_state.policy_mutex);\n\n"
        "    old_pol = rcu_dereference_protected(selinux_state.policy, lockdep_is_held(&selinux_state.policy_mutex));\n"
        "    pol = ksu_dup_sepolicy(old_pol);\n"
        "    if (IS_ERR(pol)) {\n"
        "        ret = PTR_ERR(pol);\n"
        "        pr_err(\"ksu_dup_sepolicy err: %d\\n\", ret);\n"
        "        goto out_unlock;\n"
        "    }\n"
        "    db = &pol->policydb;\n"
        "#else\n"
        "    oldpolicydb = kcalloc(2, sizeof(*oldpolicydb), GFP_KERNEL);\n"
        "    if (!oldpolicydb) {\n"
        "        ret = -ENOMEM;\n"
        "        goto out_free;\n"
        "    }\n"
        "    newpolicydb = oldpolicydb + 1;\n"
        "    db = newpolicydb;\n\n"
        "    ksu_lock_sel_mutex_419();\n"
        "retry_handle_419:\n"
        "    seqno = selinux_state.ss->latest_granting;\n"
        "    dup_ret = ksu_dup_policydb(policydb_ptr, db);\n"
        "    if (dup_ret < 0) {\n"
        "        ret = dup_ret;\n"
        "        pr_err(\"ksu_dup_policydb err: %d\\n\", ret);\n"
        "        goto out_unlock;\n"
        "    }\n"
        "#endif\n",
        "retry_handle_419:",
    ),
    (
        "#if !defined(CONFIG_KSU_SUSFS) || !defined(KSU_SUSFS_HAS_TYPE_REGISTRATION)\n"
        "    pol->latest_granting = old_pol->latest_granting + 1;\n"
        "    if (!ksu_advance_original_types(db, &old_pol->policydb, old_pol->latest_granting, pol->latest_granting))\n"
        "        pr_warn(\"failed to carry original type metadata, use backup lookups\\n\");\n"
        "#endif\n\n"
        "    rcu_assign_pointer(selinux_state.policy, pol);\n"
        "    synchronize_rcu();\n"
        "    ksu_destroy_sepolicy(old_pol);\n\n"
        "#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION\n"
        "    reset_avc_cache(0);\n"
        "#else\n"
        "    reset_avc_cache(pol->latest_granting);\n"
        "#endif\n"
        "#ifdef CONFIG_KSU_SUSFS\n"
        "    susfs_set_batch_sid();\n"
        "#endif\n"
        "    ret = success_cmd_count;\n"
        "    goto out_unlock;\n\n"
        "out_drop_new_policy:\n"
        "    ksu_destroy_sepolicy(pol);\n"
        "out_unlock:\n"
        "    mutex_unlock(&selinux_state.policy_mutex);\n",
        "#ifdef SELINUX_POLICY_INSTEAD_SELINUX_SS\n"
        "#if !defined(CONFIG_KSU_SUSFS) || !defined(KSU_SUSFS_HAS_TYPE_REGISTRATION)\n"
        "    pol->latest_granting = old_pol->latest_granting + 1;\n"
        "    if (!ksu_advance_original_types(db, &old_pol->policydb, old_pol->latest_granting, pol->latest_granting))\n"
        "        pr_warn(\"failed to carry original type metadata, use backup lookups\\n\");\n"
        "#endif\n\n"
        "    rcu_assign_pointer(selinux_state.policy, pol);\n"
        "    synchronize_rcu();\n"
        "    ksu_destroy_sepolicy(old_pol);\n\n"
        "#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION\n"
        "    reset_avc_cache(0);\n"
        "#else\n"
        "    reset_avc_cache(pol->latest_granting);\n"
        "#endif\n"
        "#ifdef CONFIG_KSU_SUSFS\n"
        "    susfs_set_batch_sid();\n"
        "#endif\n"
        "    ret = success_cmd_count;\n"
        "    goto out_unlock;\n\n"
        "out_drop_new_policy:\n"
        "    ksu_destroy_sepolicy(pol);\n"
        "out_unlock:\n"
        "    mutex_unlock(&selinux_state.policy_mutex);\n"
        "#else\n"
        "    write_lock_irq(&selinux_state.ss->policy_rwlock);\n"
        "    if (selinux_state.ss->latest_granting != seqno) {\n"
        "        write_unlock_irq(&selinux_state.ss->policy_rwlock);\n"
        "        ksu_destroy_policydb(newpolicydb);\n"
        "        memset(newpolicydb, 0, sizeof(*newpolicydb));\n"
        "        goto retry_handle_419;\n"
        "    }\n"
        "    memcpy(oldpolicydb, policydb_ptr, sizeof(*policydb_ptr));\n"
        "#if !defined(CONFIG_KSU_SUSFS) || !defined(KSU_SUSFS_HAS_TYPE_REGISTRATION)\n"
        "    {\n"
        "        u32 prev_seqno = seqno;\n"
        "        seqno = prev_seqno + 1;\n"
        "        selinux_state.ss->latest_granting = seqno;\n"
        "        memcpy(policydb_ptr, newpolicydb, sizeof(*policydb_ptr));\n"
        "        if (!ksu_advance_original_types(policydb_ptr, policydb_ptr, prev_seqno, seqno))\n"
        "            pr_warn(\"failed to carry original type metadata, use backup lookups\\n\");\n"
        "    }\n"
        "#else\n"
        "    memcpy(policydb_ptr, newpolicydb, sizeof(*policydb_ptr));\n"
        "#endif\n"
        "    write_unlock_irq(&selinux_state.ss->policy_rwlock);\n\n"
        "#ifdef KSU_SUSFS_HAS_TYPE_REGISTRATION\n"
        "    reset_avc_cache(0);\n"
        "#else\n"
        "    reset_avc_cache(seqno);\n"
        "#endif\n"
        "#ifdef CONFIG_KSU_SUSFS\n"
        "    susfs_set_batch_sid();\n"
        "#endif\n"
        "    ksu_destroy_policydb(oldpolicydb);\n"
        "    ret = success_cmd_count;\n"
        "    goto out_unlock;\n\n"
        "out_drop_new_policy:\n"
        "    ksu_destroy_policydb(newpolicydb);\n"
        "out_unlock:\n"
        "    kfree(oldpolicydb);\n"
        "    ksu_unlock_sel_mutex_419();\n"
        "#endif\n",
        "out_drop_new_policy:\n    ksu_destroy_policydb(newpolicydb);",
    ),
])

# 3m. feature/selinux_hide.c: Linux 4.19 (< 5.9 / < 5.7 / < 5.1) shims for full selinux_hide support
patch_file("feature/selinux_hide.c", [
    (
        "#include \"util.h\"\n",
        "#include \"util.h\"\n"
        "#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 9, 0)\n"
        "#define symtab_search(s, name) hashtab_search((s)->table, name)\n"
        "#endif\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 7, 0)\n"
        "#define KSU_SELINUX_STATUS_LOCK (&selinux_state.status_lock)\n"
        "#define KSU_SELINUX_STATUS_PAGE (selinux_state.status_page)\n"
        "#else\n"
        "#define KSU_SELINUX_STATUS_LOCK (&selinux_state.ss->status_lock)\n"
        "#define KSU_SELINUX_STATUS_PAGE (selinux_state.ss->status_page)\n"
        "#endif\n",
        "KSU_SELINUX_STATUS_LOCK",
    ),
    (
        "    mutex_lock(&selinux_state.status_lock);\n"
        "    if (fake_status)\n"
        "        goto out;\n"
        "    if (!selinux_state.status_page) {\n"
        "        pr_warn(\"initialize_fake_status: status_page not exist\\n\");\n"
        "        goto out;\n"
        "    }\n\n"
        "    struct selinux_kernel_status *status = page_address(selinux_state.status_page);\n",
        "    mutex_lock(KSU_SELINUX_STATUS_LOCK);\n"
        "    if (fake_status)\n"
        "        goto out;\n"
        "    if (!KSU_SELINUX_STATUS_PAGE) {\n"
        "        pr_warn(\"initialize_fake_status: status_page not exist\\n\");\n"
        "        goto out;\n"
        "    }\n\n"
        "    struct selinux_kernel_status *status = page_address(KSU_SELINUX_STATUS_PAGE);\n",
        "mutex_lock(KSU_SELINUX_STATUS_LOCK);\n    if (fake_status)",
    ),
    (
        "out:\n"
        "    mutex_unlock(&selinux_state.status_lock);\n"
        "}\n",
        "out:\n"
        "    mutex_unlock(KSU_SELINUX_STATUS_LOCK);\n"
        "}\n",
        "out:\n    mutex_unlock(KSU_SELINUX_STATUS_LOCK);",
    ),
    (
        "    mutex_lock(&selinux_state.status_lock);\n"
        "    if (fake_status)\n"
        "        __free_page(fake_status);\n"
        "    fake_status = NULL;\n"
        "    mutex_unlock(&selinux_state.status_lock);\n",
        "    mutex_lock(KSU_SELINUX_STATUS_LOCK);\n"
        "    if (fake_status)\n"
        "        __free_page(fake_status);\n"
        "    fake_status = NULL;\n"
        "    mutex_unlock(KSU_SELINUX_STATUS_LOCK);\n",
        "fake_status = NULL;\n    mutex_unlock(KSU_SELINUX_STATUS_LOCK);",
    ),
    (
        "retry:\n"
        "    rcu_read_lock();\n"
        "    policydb = &policy->policydb;\n"
        "    sidtab = policy->sidtab;\n"
        "    orig_policy = rcu_dereference(selinux_state.policy);\n"
        "    orig_policydb = &orig_policy->policydb;\n"
        "    orig_sidtab = orig_policy->sidtab;\n\n"
        "    orig_rc = -EINVAL;\n"
        "    rc = string_to_context_struct(policydb, orig_policydb, sidtab, orig_sidtab, scontext2, scontext, scontext_len,\n"
        "                                  &context, &orig_context, orig_policy->latest_granting, def_sid, &orig_rc);\n"
        "    if (rc)\n"
        "        goto out_unlock;\n\n"
        "    rc = sidtab_context_to_sid(sidtab, &context, sid);\n"
        "    context_destroy(&context);\n"
        "    if (rc) {\n"
        "        if (!orig_rc)\n"
        "            context_destroy(&orig_context);\n"
        "        orig_rc = rc;\n"
        "        goto out_unlock;\n"
        "    }\n\n"
        "    if (orig_rc)\n"
        "        goto out_unlock;\n\n"
        "    orig_rc = sidtab_context_to_sid(orig_sidtab, &orig_context, &orig_sid);\n"
        "    context_destroy(&orig_context);\n"
        "    if (!orig_rc && orig_sid_p)\n"
        "        *orig_sid_p = orig_sid;\n"
        "    if (orig_rc == -ESTALE) {\n"
        "        rcu_read_unlock();\n"
        "        memcpy(scontext2, scontext, scontext_len);\n"
        "        scontext2[scontext_len] = '\\0';\n"
        "        goto retry;\n"
        "    }\n"
        "out_unlock:\n"
        "    rcu_read_unlock();\n",
        "retry:\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "    rcu_read_lock();\n"
        "    policydb = &policy->policydb;\n"
        "    sidtab = policy->sidtab;\n"
        "    orig_policy = rcu_dereference(selinux_state.policy);\n"
        "    orig_policydb = &orig_policy->policydb;\n"
        "    orig_sidtab = orig_policy->sidtab;\n"
        "#else\n"
        "    (void)orig_policy;\n"
        "    read_lock(&selinux_state.ss->policy_rwlock);\n"
        "    policydb = &policy->policydb;\n"
        "    sidtab = policy->sidtab;\n"
        "    orig_policydb = &selinux_state.ss->policydb;\n"
        "    orig_sidtab = selinux_state.ss->sidtab;\n"
        "#endif\n\n"
        "    orig_rc = -EINVAL;\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "    rc = string_to_context_struct(policydb, orig_policydb, sidtab, orig_sidtab, scontext2, scontext, scontext_len,\n"
        "                                  &context, &orig_context, orig_policy->latest_granting, def_sid, &orig_rc);\n"
        "#else\n"
        "    rc = string_to_context_struct(policydb, orig_policydb, sidtab, orig_sidtab, scontext2, scontext, scontext_len,\n"
        "                                  &context, &orig_context, selinux_state.ss->latest_granting, def_sid, &orig_rc);\n"
        "#endif\n"
        "    if (rc)\n"
        "        goto out_unlock;\n\n"
        "    rc = sidtab_context_to_sid(sidtab, &context, sid);\n"
        "    context_destroy(&context);\n"
        "    if (rc) {\n"
        "        if (!orig_rc)\n"
        "            context_destroy(&orig_context);\n"
        "        orig_rc = rc;\n"
        "        goto out_unlock;\n"
        "    }\n\n"
        "    if (orig_rc)\n"
        "        goto out_unlock;\n\n"
        "    orig_rc = sidtab_context_to_sid(orig_sidtab, &orig_context, &orig_sid);\n"
        "    context_destroy(&orig_context);\n"
        "    if (!orig_rc && orig_sid_p)\n"
        "        *orig_sid_p = orig_sid;\n"
        "    if (orig_rc == -ESTALE) {\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "        rcu_read_unlock();\n"
        "#else\n"
        "        read_unlock(&selinux_state.ss->policy_rwlock);\n"
        "#endif\n"
        "        memcpy(scontext2, scontext, scontext_len);\n"
        "        scontext2[scontext_len] = '\\0';\n"
        "        goto retry;\n"
        "    }\n"
        "out_unlock:\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "    rcu_read_unlock();\n"
        "#else\n"
        "    read_unlock(&selinux_state.ss->policy_rwlock);\n"
        "#endif\n",
        "orig_policydb = &selinux_state.ss->policydb;",
    ),
    (
        "retry:\n"
        "    rcu_read_lock();\n"
        "    policy = rcu_dereference(selinux_state.policy);\n"
        "    rc = backup_string_to_context_struct(&backup_sepolicy->policydb, &policy->policydb, backup_sepolicy->sidtab,\n"
        "                                         scontext2, &context, policy->latest_granting, SECSID_NULL);\n"
        "    if (rc)\n"
        "        goto out_unlock;\n\n"
        "    rc = sidtab_context_to_sid(backup_sepolicy->sidtab, &context, &backup_sid);\n"
        "    if (!rc)\n"
        "        rc = sidtab_context_to_sid(policy->sidtab, &context, sid);\n"
        "    context_destroy(&context);\n"
        "    if (rc == -ESTALE) {\n"
        "        rcu_read_unlock();\n"
        "        memcpy(scontext2, scontext, scontext_len);\n"
        "        scontext2[scontext_len] = '\\0';\n"
        "        goto retry;\n"
        "    }\n"
        "out_unlock:\n"
        "    rcu_read_unlock();\n",
        "retry:\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "    rcu_read_lock();\n"
        "    policy = rcu_dereference(selinux_state.policy);\n"
        "    rc = backup_string_to_context_struct(&backup_sepolicy->policydb, &policy->policydb, backup_sepolicy->sidtab,\n"
        "                                         scontext2, &context, policy->latest_granting, SECSID_NULL);\n"
        "#else\n"
        "    (void)policy;\n"
        "    read_lock(&selinux_state.ss->policy_rwlock);\n"
        "    rc = backup_string_to_context_struct(&backup_sepolicy->policydb, &selinux_state.ss->policydb,\n"
        "                                         backup_sepolicy->sidtab, scontext2, &context,\n"
        "                                         selinux_state.ss->latest_granting, SECSID_NULL);\n"
        "#endif\n"
        "    if (rc)\n"
        "        goto out_unlock;\n\n"
        "    rc = sidtab_context_to_sid(backup_sepolicy->sidtab, &context, &backup_sid);\n"
        "    if (!rc)\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "        rc = sidtab_context_to_sid(policy->sidtab, &context, sid);\n"
        "#else\n"
        "        rc = sidtab_context_to_sid(selinux_state.ss->sidtab, &context, sid);\n"
        "#endif\n"
        "    context_destroy(&context);\n"
        "    if (rc == -ESTALE) {\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "        rcu_read_unlock();\n"
        "#else\n"
        "        read_unlock(&selinux_state.ss->policy_rwlock);\n"
        "#endif\n"
        "        memcpy(scontext2, scontext, scontext_len);\n"
        "        scontext2[scontext_len] = '\\0';\n"
        "        goto retry;\n"
        "    }\n"
        "out_unlock:\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "    rcu_read_unlock();\n"
        "#else\n"
        "    read_unlock(&selinux_state.ss->policy_rwlock);\n"
        "#endif\n",
        "sidtab_context_to_sid(selinux_state.ss->sidtab",
    ),
    (
        "static int sidtab_entry_to_string(struct policydb *p, struct sidtab *sidtab, struct sidtab_entry *entry,\n"
        "                                  char **scontext, u32 *scontext_len)\n"
        "{\n"
        "    int rc = sidtab_sid2str_get(sidtab, entry, scontext, scontext_len);\n\n"
        "    if (rc != -ENOENT)\n"
        "        return rc;\n\n"
        "    rc = context_struct_to_string(p, &entry->context, scontext, scontext_len);\n"
        "    if (!rc && scontext)\n"
        "        sidtab_sid2str_put(sidtab, entry, *scontext, *scontext_len);\n"
        "    return rc;\n"
        "}\n\n"
        "static int security_sid_to_context_with_policy(struct selinux_policy *policy, u32 sid, char **scontext,\n"
        "                                               u32 *scontext_len)\n"
        "{\n"
        "    struct policydb *policydb;\n"
        "    struct sidtab *sidtab;\n"
        "    struct sidtab_entry *entry;\n"
        "    int rc = 0;\n\n"
        "    if (scontext)\n"
        "        *scontext = NULL;\n"
        "    *scontext_len = 0;\n\n"
        "    // removed: if (!selinux_initialized())\n"
        "    // removed: rcu lock\n"
        "    policydb = &policy->policydb;\n"
        "    sidtab = policy->sidtab;\n\n"
        "    // removed: force\n"
        "    entry = sidtab_search_entry(sidtab, sid);\n"
        "    if (!entry) {\n"
        "        pr_err(\"SELinux: %s:  unrecognized SID %d\\n\", __func__, sid);\n"
        "        rc = -EINVAL;\n"
        "        goto out_unlock;\n"
        "    }\n"
        "    // removed: only_invalid\n\n"
        "    rc = sidtab_entry_to_string(policydb, sidtab, entry, scontext, scontext_len);\n\n"
        "out_unlock:\n"
        "    return rc;\n"
        "}\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "static int sidtab_entry_to_string(struct policydb *p, struct sidtab *sidtab, struct sidtab_entry *entry,\n"
        "                                  char **scontext, u32 *scontext_len)\n"
        "{\n"
        "    int rc = sidtab_sid2str_get(sidtab, entry, scontext, scontext_len);\n\n"
        "    if (rc != -ENOENT)\n"
        "        return rc;\n\n"
        "    rc = context_struct_to_string(p, &entry->context, scontext, scontext_len);\n"
        "    if (!rc && scontext)\n"
        "        sidtab_sid2str_put(sidtab, entry, *scontext, *scontext_len);\n"
        "    return rc;\n"
        "}\n"
        "#endif\n\n"
        "static int security_sid_to_context_with_policy(struct selinux_policy *policy, u32 sid, char **scontext,\n"
        "                                               u32 *scontext_len)\n"
        "{\n"
        "    struct policydb *policydb;\n"
        "    struct sidtab *sidtab;\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "    struct sidtab_entry *entry;\n"
        "#else\n"
        "    struct context *context;\n"
        "#endif\n"
        "    int rc = 0;\n\n"
        "    if (scontext)\n"
        "        *scontext = NULL;\n"
        "    *scontext_len = 0;\n\n"
        "    policydb = &policy->policydb;\n"
        "    sidtab = policy->sidtab;\n\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 9, 0)\n"
        "    entry = sidtab_search_entry(sidtab, sid);\n"
        "    if (!entry) {\n"
        "        pr_err(\"SELinux: %s:  unrecognized SID %d\\n\", __func__, sid);\n"
        "        rc = -EINVAL;\n"
        "        goto out_unlock;\n"
        "    }\n"
        "    rc = sidtab_entry_to_string(policydb, sidtab, entry, scontext, scontext_len);\n"
        "#else\n"
        "    context = sidtab_search(sidtab, sid);\n"
        "    if (!context) {\n"
        "        pr_err(\"SELinux: %s:  unrecognized SID %d\\n\", __func__, sid);\n"
        "        rc = -EINVAL;\n"
        "        goto out_unlock;\n"
        "    }\n"
        "    rc = context_struct_to_string(policydb, context, scontext, scontext_len);\n"
        "#endif\n\n"
        "out_unlock:\n"
        "    return rc;\n"
        "}\n",
        "context = sidtab_search(sidtab, sid);",
    ),
    (
        "    source = policydb->type_val_to_struct[scontext->type - 1];\n"
        "    BUG_ON(!source);\n\n"
        "    if (!source->bounds)\n"
        "        return;\n\n"
        "    target = policydb->type_val_to_struct[tcontext->type - 1];\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n"
        "    source = policydb->type_val_to_struct[scontext->type - 1];\n"
        "#else\n"
        "    source = flex_array_get_ptr(policydb->type_val_to_struct_array, scontext->type - 1);\n"
        "#endif\n"
        "    BUG_ON(!source);\n\n"
        "    if (!source->bounds)\n"
        "        return;\n\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n"
        "    target = policydb->type_val_to_struct[tcontext->type - 1];\n"
        "#else\n"
        "    target = flex_array_get_ptr(policydb->type_val_to_struct_array, tcontext->type - 1);\n"
        "#endif\n",
        "flex_array_get_ptr(policydb->type_val_to_struct_array",
    ),
    (
        "    sattr = &policydb->type_attr_map_array[scontext->type - 1];\n"
        "    tattr = &policydb->type_attr_map_array[tcontext->type - 1];\n",
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 1, 0)\n"
        "    sattr = &policydb->type_attr_map_array[scontext->type - 1];\n"
        "    tattr = &policydb->type_attr_map_array[tcontext->type - 1];\n"
        "#else\n"
        "    sattr = flex_array_get(policydb->type_attr_map_array, scontext->type - 1);\n"
        "    tattr = flex_array_get(policydb->type_attr_map_array, tcontext->type - 1);\n"
        "#endif\n",
        "flex_array_get(policydb->type_attr_map_array, scontext->type - 1)",
    ),
])

# 3n. extension/susfs.c: also dispatch CMD_SUSFS_SET_SUS_PATH_UID_FILTER when present in 4.19 SUSFS v2.4.0
patch_file("extension/susfs.c", [
    (
        "#ifdef CMD_SUSFS_SET_PRIORITY_UID_FILTER\n"
        "    case CMD_SUSFS_SET_PRIORITY_UID_FILTER:\n"
        "        susfs_set_priority_uid_filter(arg);\n"
        "        return 0;\n"
        "#endif\n",
        "#ifdef CMD_SUSFS_SET_PRIORITY_UID_FILTER\n"
        "    case CMD_SUSFS_SET_PRIORITY_UID_FILTER:\n"
        "        susfs_set_priority_uid_filter(arg);\n"
        "        return 0;\n"
        "#endif\n"
        "#ifdef CMD_SUSFS_SET_SUS_PATH_UID_FILTER\n"
        "    case CMD_SUSFS_SET_SUS_PATH_UID_FILTER:\n"
        "        susfs_set_sus_path_uid_filter(arg);\n"
        "        return 0;\n"
        "#endif\n",
        "CMD_SUSFS_SET_SUS_PATH_UID_FILTER",
    ),
])

# 3o. hook/arm64/patch_memory.c: Linux < 5.6 arm64 uses pud_sect/pmd_sect (no pud_leaf/pmd_leaf);
#     must check section mappings before pud_bad()/pmd_bad() or 2MB/1GB kernel rodata mappings fail with -ENOENT.
patch_file("hook/arm64/patch_memory.c", [
    (
        "    pud = pud_offset(p4d, addr);\n"
        "    if (pud_none(*pud) || pud_bad(*pud))\n"
        "        goto fail;\n"
        "#if defined(pud_leaf)\n"
        "    if (pud_leaf(*pud)) {\n"
        "        return __pud_to_phys(*pud) + ((addr & ~PUD_MASK));\n"
        "    }\n"
        "#endif\n\n"
        "    pmd = pmd_offset(pud, addr);\n"
        "#if defined(pmd_leaf)\n"
        "    if (pmd_leaf(*pmd)) {\n"
        "        return __pmd_to_phys(*pmd) + ((addr & ~PMD_MASK));\n"
        "    }\n"
        "#endif\n\n"
        "    if (pmd_none(*pmd) || pmd_bad(*pmd))\n"
        "        goto fail;\n",
        "    pud = pud_offset(p4d, addr);\n"
        "    if (pud_none(*pud))\n"
        "        goto fail;\n"
        "#if defined(pud_leaf)\n"
        "    if (pud_leaf(*pud)) {\n"
        "        return (__pud_to_phys(*pud) & PUD_MASK) + ((addr & ~PUD_MASK));\n"
        "    }\n"
        "#elif defined(pud_sect) || LINUX_VERSION_CODE < KERNEL_VERSION(5, 6, 0)\n"
        "    if (pud_sect(*pud)) {\n"
        "        return (__pud_to_phys(*pud) & PUD_MASK) + ((addr & ~PUD_MASK));\n"
        "    }\n"
        "#endif\n"
        "    if (pud_bad(*pud))\n"
        "        goto fail;\n\n"
        "    pmd = pmd_offset(pud, addr);\n"
        "    if (pmd_none(*pmd))\n"
        "        goto fail;\n"
        "#if defined(pmd_leaf)\n"
        "    if (pmd_leaf(*pmd)) {\n"
        "        return (__pmd_to_phys(*pmd) & PMD_MASK) + ((addr & ~PMD_MASK));\n"
        "    }\n"
        "#elif defined(pmd_sect) || LINUX_VERSION_CODE < KERNEL_VERSION(5, 6, 0)\n"
        "    if (pmd_sect(*pmd)) {\n"
        "        return (__pmd_to_phys(*pmd) & PMD_MASK) + ((addr & ~PMD_MASK));\n"
        "    }\n"
        "#endif\n"
        "    if (pmd_bad(*pmd))\n"
        "        goto fail;\n",
        "if (pmd_sect(*pmd))",
    ),
])

print("==> FinaSU Linux 4.19 adaptations applied cleanly.")
PY