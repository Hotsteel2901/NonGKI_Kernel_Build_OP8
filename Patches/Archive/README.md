# ReSukiSU-SUSFS Kernel Patch Archive

内核: LineageOS 23.2 (sm8250/kona) 4.19.325-cip132
Base commit: 4238ee49a84b (techpack: audio: tfa98xx-v6: Prevent node being created twice)
内核源码: ~/android_kernel_oneplus_sm8250_official
生成时间: 2026-08-05, 工作树当时状态 (git status 见 0000 头部)
更新记录:
  - 2026-08-05: ReSukiSU 88dbc786 -> 058cdc93 (12 commits, 仅 x86_64/tracepoint/用户态变化, 集成未破坏)
  - 2026-08-05: SUSFS v2.1.0 -> v2.2.0 (官方 gki-android15-6.6@be7b7ef 最新, 2026-06-21 发布),
    构建 #6 Wed Aug 5 16:56:49 UTC 2026
  - 2026-08-05: 【修复】v2.2.0 首版开不了机(黄警告屏后黑屏, recovery 正常)。回退 fs/namei.c
    到原版 (构建 #7)。根因判断: 我移植的 namei.c 查找级 SUS_PATH 隐藏(stat/open 对
    sus 路径返回 ENOENT + 假 dentry)是相对 v2.1.0 的全新行为, 在带真实 sus 配置的
    system 启动中触发异常; v2.1.0/KSUN 从未有查找级隐藏(仅 readdir/proc 列表层),
    回退后行为与已验证的 v2.1.0 一致。fs/namei.c 保持原版, 不再做任何修改。
    附带说明: susfs.c 中 susfs_fake_qstr_name/susfs_open_redirect_spoof_do_sys_openat
    仍定义但无调用方(无害); OPEN_REDIRECT 实际重定向本来就不生效。
  - 2026-08-05: 【最终决定】回退整个 SUSFS 到 v2.1.0 (wagamy/KSUN 版本), 仅保留
    ReSukiSU 更新 (058cdc93)。v2.2.0 集成(含 namei 回退后的 #7 构建)在实机上
    依然黑屏无法开机, 未定位到根因(无 pstore 日志, 崩溃极早)。重建方式:
    KSUN_SUSFS 内核提交 ac5f7e57d3f1 提取全部 v2.1.0 susfs 文件 + 5 处 ReSukiSU
    适配(见下), 构建 #8 Wed Aug 5 18:50 UTC 2026, Image 54835216 B 与用户能正常
    开机的旧 2.1.0 构建字节数完全一致。v2.2.0 不再尝试。
    教训: 4.19 上只做"列表层隐藏"的 v2.1.0 是唯一验证可用的状态;
    v2.2.0 的所有新特性 (UID_SCHEME/open_redirect 重构/2e9 mnt_id/静态键化)
    对 4.19 收益低且引入了无法定位的开机崩溃。
  - 2026-08-06: 【v2.2.0 重做 - 按 JackA1ltman 实证方法】构建 #9 Wed Aug 6 16:57 UTC 2026。
    参考 NonGKI_Kernel_Build_2nd (github.com/JackA1ltman) 的通用 susfs_patch_to_4.19.patch
    (v2.2.0 for 4.19, 15+ 设备 Stable) 重做集成:
      - 直接应用其通用 4.19 补丁 (仅 namespace.c 两个 hunk + task_mmu pagemap hunk 手工修)
      - 关键 4.19 适配: set_nameidata() 里 p->state = 0 (此前黑屏的头号嫌疑!);
        AS_FLAGS_* 存 inode->i_state (非 GKI 的 i_mapping->flags);
        fsnotify 用旧 API (SUSFS_DECL_FSNOTIFY_OPS + m_free);
        namei 层 FUSE+O_CREAT 返回 -EACCES 防护
      - namespace.c: 同 IDA 2e9 (与他们的 LOS 构建一致, 独立 IDA 声明未使用已删);
        钩 vfs_create_mount (本树 fs_context 版, 唯一分配点)
      - 保留 ReSukiSU inline 钩子 (exec/open/read_write/stat/input/reboot/setresuid),
        补回 stat.c ksu_handle_stat + reboot.c + sys.c setresuid (其补丁不含)
      - 构建内存教训: 环境跑在手机本体 (8G), 必须 -j2, 严禁 -j8 (OOM 黑屏卡死)
    若此版仍黑屏: 回退 v2.1.0 包 (build #8 存档) 或按 0001 patch 重放 v2.1.0。
  - 2026-08-06: 【修复 KSU 用户态失效】构建 #9 能开机但管理器"工作中"为假: 授权数/模块数
    全 0, 无法授权。根因: 重建时从 v2.1.0 的 exec.c 做符号替换, 把
    `if (unlikely(!susfs_is_sdcard_android_data_decrypted))` (decrypted 默认 false → 恒真)
    错写成 `if (unlikely(!static_branch_unlikely(&susfs_is_sdcard_android_data_not_decrypted)))`
    (not_decrypted 默认 true → 恒假) -> ksu_handle_execveat 永不执行 -> KernelSU 核心
    exec 处理 (授权/ksud/escape_to_root) 全死。构建 #10 修复为官方 v2.2.0 分支:
    `if (static_branch_unlikely(&not_decrypted)) ksu_handle_execveat; else sucompat;`
    教训: 布尔→静态键替换时注意极性反转 (decrypted=false 与 not_decrypted=true 语义等价,
    不能机械加 !)。
  - 2026-08-27: 【ReSukiSU 03b60f2 更新破坏构建 → 跟随 Jack 上游修复】ReSukiSU commit
    03b60f2 "kernel: sync with latest susfs" (2026-08-23, AlexLiuDev233 + simonpunk) 起,
    CONFIG_KSU_SUSFS 模式下改用新 SUSFS API, 导致 GitHub Actions 链接阶段失败:
      - undefined reference to `susfs_is_current_proc_no_su` / `susfs_set_current_proc_no_su`
        / `susfs_clear_current_proc_no_su` / `susfs_set_current_proc_umounted_for_zygote_next`
        (来自 ReSukiSU kernel/feature/sucompat.c + kernel/hook/setuid_hook.c)
      - ksu_handle_stat / ksu_handle_faccessat 签名由 `const char __user **` 改为
        `struct filename **` (GKI 6.6 风格); 若只补函数修好链接, 旧 inline hook 传
        `const char __user **` 会被新 handler 解引用 `(*filename)->name` 造成运行崩溃
    修复 (对齐 JackA1ltman/NonGKI_Kernel_Build_2nd mainline+sample 分支当日 23:06 提交):
      - Patches/Patch/susfs_patch_to_4.19.patch: include/linux/susfs_def.h 新增
        `TIF_PROC_NO_SU 34` / `TIF_PROC_UMOUNTED_FOR_ZYGOTE_NEXT 35` 及
        susfs_clear_current_proc_umounted / zygote_next 三件套 / no_su 三件套 内联函数
        (与 Jack 逐字一致, 行数 180 -> 210)
      - Patches/Patch/resukisu_inline_hooks.patch: fs/exec.c guard 改用
        susfs_is_current_proc_no_su(); fs/open.c do_faccessat 与 fs/stat.c vfs_statx
        改用 `getname_flags() -> ksu_handle_*(&dfd,&fname,...) -> filename_lookup()` 流程
        (4.19 filename_lookup 非 static 可直接调用; fs/open.c 已含 "internal.h";
        fs/stat.c 补 `#include "internal.h"`); 原 newfstatat 旧签名 hook 移除,
        SUS_KSTAT spoofing 保留; input/read_write/reboot/sys 四节未动
    其他组件排查 (均非失败原因): DroidSpaces cocci 与上游一致; Re:Kernel 静态
    rekernel_extra.patch 与 myflavor/ReKernel-X Integrate v8.5 一致 (仅 cfg->static 与
    jobctl.h 两处既有适配); Baseband-guard 实时下载但编译通过。
  - 2026-09-05: 【ReSukiSU inline 钩子对齐最新上游】对照 ReSukiSU main (HEAD 3c18828,
    2026-09-05) 与 Jack sample (HEAD a2cf40a, 2026-09-04):
      - 符号契约核对: resukisu_inline_hooks.patch 引用的全部符号/签名仍匹配当前
        ReSukiSU main (sucompat.c/ksud_integration.c/allowlist.c/supercall.c/setuid_hook.c),
        可过 CONFIG_KSU_SUSFS 编译门禁 tools/inline_hook_check.mk
      - 对齐 Jack 新增: fs/stat.c vfs_statx_fd 处补 ksu_handle_vfs_fstat(fd,&stat->size)
        init.rc fstat 大小注入 (extern ksu_is_init_rc_hook_enabled 守卫, ReSukiSU main
        在 CONFIG_KSU_SUSFS 下导出该函数); kernel/reboot.c 的 ksu_handle_sys_reboot
        加 `if (system_state == SYSTEM_RUNNING)` 守卫
      - 不采纳: Jack 脚本 read_write.c 仍用旧 1 参 ksu_handle_sys_read(fd), 与当前
        ReSukiSU main 的 3 参导出不符, 我们保留 3 参新式
  - 2026-09-05: 【SUSFS v2.2.0 -> v2.3.0 + 优化】对照 Jack sample 12e1465 (2026-09-04,
    "susfs version code upgrade to v2.3.0", 引用 simonpunk fb16b41a) 与本仓库内容级比对:
      - include/linux/susfs.h: SUSFS_VERSION "v2.2.0" -> "v2.3.0"
      - fs/namespace.c: __lookup_mnt 补 zygote_next 进程的 sus mount 隐藏块
        (susfs_is_current_proc_umounted_for_zygote_next() 时仅返回非 sus mount,
         TIF 35 / DEFAULT_KSU_MNT_ID 此前已具备)
      - 内核源码不同注意: 我们用的 LineageOS sm8250 4.19 是 fs_context 版
        (namespace.c 钩 vfs_create_mount, 参数 fc), Jack 通用 CAF 4.19 钩
        vfs_kern_mount(name) —— fc->source vs name 差异属内核结构, 不照抄;
        namei.c 的 __lookup_hash #ifdef/#else 化仅风格差异无功能变化, 亦不采纳
      - 其余 15 文件与 Jack 逐字节一致 (fs/susfs.c 1491 行 / susfs_def.h 210 行等)
      - 补丁已基于 lineage-23.2 最新提交 d504087 (2026-09-05 tip) 重新生成并验证
        git apply --check 与 patch -p1 --dry-run 干净通过; 注意工作流当前不 pin
        内核提交, 上游若再漂移需重新生成

  - 2026-10-05: 【ZeroMount 4.19 自研移植 + 两个致命缺陷修复】
    新增第三个 VFS 后端 ZeroMount（`fs/zeromount`，`/dev/zeromount` 字符设备 + 自定义
    ioctl，不依赖 keyring），并修复移植过程中引入的两个问题：

    缺陷 1 — **补丁按 pristine 4.19 写，静默删掉 SUSFS/KSU 钩子**。
      `Patches/Patch/zeromount_patch_to_4.19.patch` 最初是照着原始上游 4.19 生成的，
      但实际内核里 `fs/stat.c` 早已被 SUSFS + BakaSU inline hooks 改过。补丁的 hunks
      把「已被打上钩子的区域」当作待替换的旧代码：
        fs/stat.c: +46 行 / -86 行
      结果 `ksu_handle_stat`、`ksu_handle_vfs_fstat`、`ksu_is_init_rc_hook_enabled`、
      SUSFS `susfs_sus_kstat_spoof_generic_fillattr` / `susfs_is_inode_sus_kstat`
      全被抹掉。**补丁应用时 0 个 .rej**，所以工作流里原有的 reject 检查完全没拦住，
      直到编译期才死在 BakaSU 的 inline_hook_check.mk：
        -- You lost ksu_handle_stat hook in your kernel
        KernelSU/kernel/tools/inline_hook_check.mk:52: *** You should integrate BakaSU
        in your kernel. . Stop.
        make[2]: *** [../scripts/Makefile.modbuiltin:55: drivers/kernelsu] Error 2
      修复: 以「SUSFS + inline hooks 之后」的真实树为基线重新生成补丁。核对每个文件
      的增删行数，确认**唯一**的破坏性文件就是 fs/stat.c（其余 9 个纯新增）；
      把 fs/stat.c 的 7 个破坏性 hunk 重写为 3 个纯新增 hunk，让两套子系统并存：
      ZeroMount 的 zeromount_stat_hook() 先跑，返回 -ENOENT 时落回未被改动的
      SUSFS filename_lookup / orig_flow: 路径。
      结果: 36 hunk -> 32 hunk，ksu_/susfs_ 删除行数 86 -> 0，四个分支统一
      md5 478e8abe69a47b9e0b5715a375ce3a74。

    缺陷 2 — **`CONFIG_ZEROMOUNT` 没有进 .config，头文件 stub 与实现冲突**。
      必须在 fs/Kconfig 的「最后一个 endmenu」之前注入 config 块，并在 fs/Makefile
      尾部追加 obj-$(CONFIG_ZEROMOUNT) += zeromount.o。这两个文件**不放进补丁**：
      它们的双后端上下文锚点无法同时兼容「有 HybridMount」与「没有 HybridMount」
      两种树（patch 的 fuzz 匹配会静默插错位置），改由工作流做文本注入。
      注意 fs/Kconfig 的文本注入必须用 `tail -1` 取**最后一个** endmenu。

    防回归 — 加了逐符号守卫。教训是 **`0 reject` 不等于打对了**，所以在
      build-oneplus-8-los23-a16.yml、build-luk-op8.yml、build-crdroid-op8.yml
      三个工作流（crdroid 有两处）的 ZeroMount 步骤里，补丁之后逐个核对 9 个符号
      （fs/stat.c 的 ksu_handle_stat / ksu_handle_vfs_fstat / ksu_is_init_rc_hook_enabled
      / susfs_sus_kstat_spoof_generic_fillattr / zeromount_stat_hook，fs/exec.c 的
      ksu_handle_execveat，fs/open.c 的 ksu_handle_faccessat，fs/read_write.c 的
      ksu_handle_sys_read，kernel/sys.c 的 ksu_handle_setresuid），少任何一个即 fail。
      已做对照实验验证：旧补丁 0 reject 但守卫立刻报错拦截。

    验证: 本地按 CI 真实顺序（SUSFS -> 清 rej/orig -> BakaSU inline hooks ->
      ZeroMount -> Kconfig/Makefile 注入）跑端到端，rej=0、9/9 钩子齐全、
      CONFIG_ZEROMOUNT=y、编译 0 错误 0 警告。另做对照实验（注入探针符号后确认其
      出现在预处理输出中）证明 CONFIG_KSU_SUSFS 分支确实被编译，排除「分支没激活
      所以看起来能过」的假阳性。
      CI 实测 run 37294291263（ZeroMount 模式）: 14m43s success，日志中 7 个
      BakaSU/susfs_inline 钩子全部 found（含 ksu_handle_stat），产出
      Kernel-instantnoodle-lineage23.2_a16-*.zip（24 MB）。

  - 2026-10-05: 【Release tag 机制修正】
    build-release.yml 原先的 tag 设计有多个缺陷，导致「一天只能发一次 release」：
      - tag 命名改为带分支前缀 `<branch>-v<version>-<unix-ts>`，冲突时追加 -2/-3
      - 推送方式由 `git push --tags` 改为 `git push origin refs/tags/$NEW_TAG`，
        只推当前 tag。原方式会连带推送指向「含 .github/workflows/ 变更的 commit」的
        历史 tag，被 GitHub 以 "refusing to allow a GitHub App to create or update
        workflow ... without workflows permission" 拒绝
      - tag 目标改为实际构建的 commit（通过 build_sha outputs 从内核 job 逐层透传），
        不再指向 release job 的 HEAD
      - 补 fetch-depth: 0；删除从未被使用的死代码 LATEST_TAG
    踩坑记录: 曾试图用 `permissions: workflows: write` 绕过上面那个拒绝 —— **这是错的**。
      `workflows` 根本不是合法作用域，写入后 GitHub 把整个工作流文件判为
      `Invalid workflow file`，导致四个分支上**所有**工作流全部失效。
      合法作用域仅: actions / attestations / checks / contents / deployments /
      discussions / id-token / issues / packages / pages / pull-requests /
      repository-projects / security-events / statuses。
      离线复现方法: actionlint v1.7.7，`actionlint -oneline .github/workflows/*.yml`。

  - 2026-11-06: 【组件同步（全分支）】
    逐项核对所有集成的上游状态并落地更新，记录如下（按"实际改动 / 仅核对"分类）。

    **1. Hybrid Mount VFS — 已更新**
      上游 `Hybrid-Mount/meta-hybrid_mount` dev（2026-11-05）的 `module/vfs/src/hybridmount.{c,h}`
      替换进 `Patches/Patch/hybridmount_patch_to_4.19.patch`（以及 luk / crdroid 分支的
      `0004-hybridmount-vfs.patch`）。相对上一版的关键变化：
        - 新增 `inode_users`（atomic）+ `refs`（refcount）双计数：所有伪造 inode（含被挤出的
          缓存世代）都 pin 住 dir_node，修复 inode 回收与节点释放之间的 UAF；
        - `hm_dir_get()/hm_dir_put()`：RCU 下取引用，retire 时 drop 拓扑引用，读者可跨睡眠调用；
        - `hm_destroy_virtual_inode()` 改用 `xchg(&inode->i_private, NULL)`，与 retire 侧的
          orphan 发布配对，避免最后一代节点无人释放；
        - 新增 `backing_path` 借用快照（只在 RCU 下比对，绝不 path_put）；
        - 新增 `export_operations`（fake_eop）支持与按 UID 的子项查找
          `hybridmount_child_for_uid()`，`rule_info->backing_path` 对虚拟目录返回空 path；
        - 4.19 兼容**由上游内置**（`< 5.2` 用 `QSTR_INIT(name.name, strlen(...))`），
          本地不再需要 `hm_snapshot_qstr()` shim —— 该 shim 已随旧版一并移除。
      in-tree Makefile 保留本地版本（`obj-$(CONFIG_HYBRIDMOUNT)` + `-std=gnu11`
      `-Wno-declaration-after-statement` `-Wno-error`），因为上游 Makefile 是 out-of-tree 模块构建。
      验证：新补丁在 lineage-23.2 tip 骨架树上 `patch -p1 --dry-run` 全通过，应用后
      `diff` 与上游 `module/vfs/src` 逐字节一致（.c / .h）。

    **2. DroidSpaces — 已更新配置片段**
      按上游 `Documentation/Kernel-Configuration.md`（2026-11-05）的 Non-GKI 段补齐：
        + `CONFIG_MEMCG_SWAP=y`（4.19 属 <5.8，另需 `swapaccount=1` 或
          `CONFIG_MEMCG_SWAP_ENABLED=y`，本内核用默认关闭 swap 的配置，仅补齐符号）
        + `CONFIG_MACVLAN=y`（`--net=macvlan` 模式）
      其余项与上游逐项一致。cocci 两个脚本与上游一致，无需改。

    **3. NoMount VFS — 已适配上游脚本变更**
      上游 `kernel/setup.sh`（2026-11-06）布局变了：源码由 `kernel/` 移到 `kernel/src/`，
      脚本自己完成 `fs/nomount` symlink + `fs/Makefile` + `fs/Kconfig`（最后一个 endmenu 前）接线。
      工作流自检相应加强：`test -L fs/nomount`、`fs/nomount/{nomount.c,Kconfig}` 双文件存在性、
      Makefile/Kconfig 接线，并打印 `readlink fs/nomount` 便于排障。
      仍为动态拉取 dev（不 pin），与"跟随上游最新"的既定策略一致。

    **4. SUSFS-LKM (legacy) — 仅核对，无需改**
      上游 `Hotsteel2901/susfs4ksu-lkm` legacy（2026-10-11）最新代码上，5 个 4.19 适配补丁
      全部 `patch -p1 --dry-run` 干净通过：susfs.h（regs_set_return_value pre-5.5）、
      sus_path.c（path_notify pre-5.2）、susfs_kstat.c（syscall_get_arguments 5 参数）、
      sus_mount.c（419 mount layout + statx）、spoof_cmdline.c（pre-5.10 无 bootconfig）。

    **5. BakaSU — 仅核对，无需改**
      上游 main（2026-11-05）的 `kernel/tools/inline_hook_check.mk` 仍要求 7 个钩子：
      `ksu_handle_{setresuid,execveat,faccessat,sys_read,stat,sys_reboot,input_handle_event}`，
      并显式拒绝旧符号 `ksu_vfs_read_hook` / `ksu_input_hook` / `ksu_execveat_hook` /
      `ksu_init_rc_hook`。本地 `resukisu_inline_hooks.patch` 7/7 齐备且 0 旧符号。
      `CONFIG_KSU_SUSFS` 下 `ksu_handle_stat/faccessat` 的签名仍是 `struct filename **`
      （sucompat.c 的 `#ifdef CONFIG_KSU_SUSFS` 分支），与本地补丁一致，无需改。
      说明：BakaSU 的 inline hook 是其**官方支持**路径，本仓库 master/luk/crdroid 三个分支
      用的就是这条路径。

    **6. Ksu-backslashxx（KSU 分支）— 仅核对，需保持手写桥接完整**
      KSU 分支不是 BakaSU，而是 backslashxx/KernelSU + **本仓库手写的桥接**：
      `backslashxx_manual_hooks.patch`（内核侧 7 个 `ksu_handle_*` 调用点）+
      `backslashxx_susfs_bridge.patch`（KSU 侧 `susfs_set_current_proc_umounted()` 等
      SUSFS 符号桥接）。这两份补丁与 BakaSU 的官方 inline hook **不能混用**：
      前者按 backslashxx 的 `const char __user **` 旧签名写，后者按 BakaSU 的
      `struct filename **` 新签名写。升级时必须成对检查、不得只替换其中一份。
      `build-oneplus-8-los23-a16.yml` 里已有 `🔍 Verify SUSFS bridge applied` 步骤做符号守卫，
      本次保持原样；如后续要跟 backslashxx 新版本，先核对其 `sucompat.c` 签名再动补丁。

    **7. SUSFS（in-tree）— 已评估，本轮不升级内核侧**
      对照 Jack 上游 `NonGki_Build_2nd` mainline（2026-11-05）的
      `Patches/Patch/susfs_patch_to_4.19.patch`：上游在 v2.3.0 基础上新增了
      `CMD_SUSFS_SET_PRIORITY_UID_FILTER`（getpriority UID 过滤位图）、`sus_type` /
      `sus_avd_allowed` 新命令、`susfs_switch_to_ksu_domain()` 等特性，`fs/susfs.c`
      1568 -> 2214 行；并新增 `block/ioprio.c`、`fs/stat.c`、`kernel/sys.c` 的 hunk，
      把 KSU 钩子并入同一补丁。
      **本轮不采纳**，原因：
        a) 上游补丁在 LineageOS sm8250 4.19 上直接 `patch -p1 --dry-run` 有 4 处 hunk 失败
           （fs/namei.c x2、fs/proc/task_mmu.c、fs/super.c），其基线是 CAF 4.19（含
           `mmap_read_lock_killable` 旧名、`fs_context.h` 差异），与本树不同源；
        b) 新特性依赖 KSU 侧配套命令与新 CONFIG（`CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER`），
           4.19 上从未验证，本仓库有 v2.2.0 黑屏前科，按"稳定优先"不引入未验证路径；
        c) 新 susfs.c 依赖 `statfs_by_dentry_wrapper()` / `calculate_f_flags_wrapper()`，
           需要同步重构 `fs/statfs.c` 的 `susfs_statfs_by_dentry()` 签名（增加 vfsmount 参数），
           属于跨文件 API 变更，不宜在无实机验证的情况下合并。
      结论：保留现有 v2.3.0 集成（与本文件 2026-09-05 记录一致），并把上游差异记录在此，
      待有实机可验证时按"重做移植"流程处理（参考 2026-08-06 的 Jack 方法重建步骤）。

  - 2026-11-06: 【移除 ZeroMount 支持（留档）】
    全部活跃分支移除第三方 VFS 后端 **ZeroMount**，只保留 HybridMount / NoMount 二选一。
    原因：与 SUSFS 在 fs/readdir.c / fs/proc/task_mmu.c / fs/stat.c 上下文大面积重叠，
    每次 SUSFS 升级都要重生成「纯新增」补丁并靠逐符号守卫兜底，维护成本与回归风险高；
    4.19 为自研移植、上游无支持；实际使用中默认关闭，收益不足以覆盖风险。

    移除内容（所有分支一致）：
      - `Patches/Patch/zeromount_patch_to_4.19.patch` → 归档至
        `Patches/Archive/zeromount/zeromount_patch_to_4.19.patch`（未删除，仅移出构建路径）
      - 工作流：`vfs_zeromount` 输入、`VFS_ZEROMOUNT` env、互斥校验中的 ZM 分支、
        AK3 标题拼接、`🔮 Patch ZeroMount VFS Subsystem` 与
        `⚙️ Enable ZeroMount VFS in DEFCONFIG` 两个 step
      - README / README_cn 的 ZeroMount 表格行与章节

    恢复方法：把归档补丁复制回 `Patches/Patch/`，并从 2026-10-05 的记录中取回两个
    workflow step 原文（逐符号守卫必须一起恢复）；补丁基线必须是「SUSFS + BakaSU
    inline hooks 之后」的树，顺序不能提前。

    留档纪律：删除任何"曾经可用"的集成时，补丁与操作记录必须保留在
    `Patches/Archive/` 下，不得直接 rm。历史 build tag / release 仍可追溯。

  - 2026-11-06: 【构建环境：Ubuntu 26.04 apt 静默挂死】
    GitHub 把 `ubuntu-latest` 升到 26.04 之后，"⌛️ Compilation environment
    preparation" 这一步会卡住几十分钟、日志一个字都不出（不是慢，是在等 stdin）。
    根因是 26.04 的 apt 会弹 needrestart / conffile 询问，而 CI 没有 tty。
    修法：所有 apt 调用改成 `apt-get -y` + `DEBIAN_FRONTEND=noninteractive` +
    `NEEDRESTART_MODE=a` + `confdef/confold`；可选包（libz3-4 → 26.04 改名
    libz3-4t64、libtinfo5、mkdtboimg）下载加 timeout 并允许降级；每个子步骤
    打时间戳，下次再挂能一眼定位到哪一步。

本目录内容与重放顺序（若内核更新破坏集成，按此顺序恢复）:

## 0. 先解包源码（patch 外的外部依赖）
   - KernelSU-src-full.tar.gz      -> 内核根目录解出 KernelSU/ 目录（含 .git, ReSukiSU v4.1.0-058cdc93）
        git clone 自 https://github.com/ReSukiSU-Kernel/ReSukiSU（/tmp/opencode/ReSukiSU 备份）
   - Baseband-guard-src-full.tar.gz -> /root/Baseband-guard/（vc-teahouse/Baseband-guard，已修复 tracing/Makefile 中错误 obj-y += selinux.o）
   - scmversion.hotsteel           -> 复制为内核根 .scmversion（内容: -g4238ee49a84b-hotsteel，覆盖 setlocalversion）

## 1. resukisu-susfs/0001-resukisu-susfs.patch   (14910 行)
   ReSukiSU (CONFIG_KSU_SUSFS 模式) + SUSFS v2.2.0 (4.19, 当前版本)
   来源: 官方 gitlab gki 分支 v2.2.0 源码 + JackA1ltman (NonGKI_Kernel_Build_2nd)
         通用 susfs_patch_to_4.19.patch 的 4.19 适配 (i_state/旧 fsnotify/p->state=0)
   核心 4.19 适配 (勿覆盖):
     - fs/namei.c: set_nameidata() 中 p->state = 0 (必须!);
       lookup_fast/lookup_open/__lookup_slow 假 dentry + link_path_walk 拦截 +
       do_last/lookup_last 状态位 + FUSE+O_CREAT 返回 -EACCES 防护 + OPEN_REDIRECT
       重定向 (set_nameidata 3 参 + old_dfd != -1 守卫)
     - fs/susfs.c: 所有 AS_FLAGS_* 存 inode->i_state (4.19 实证, 非 GKI 的
       i_mapping->flags); fsnotify 用旧 API (SUSFS_DECL_FSNOTIFY_OPS + m_free +
       4.18 版本分支 fsnotify_add_inode_mark); sdcard 监听用 raw_file_name 字符串
     - fs/namespace.c: 同 IDA mnt_id_ida + ida_alloc_min(DEFAULT_KSU_MNT_ID=2e9);
       钩 vfs_create_mount (本树 fs_context 版为唯一分配点, 其 LOS 版钩 vfs_kern_mount);
       static_key susfs_is_sdcard_android_data_not_decrypted
   保留的 ReSukiSU inline 钩子 (其 syscall 法补丁不含, 必须手工补回):
     - fs/stat.c: newfstatat 直连 ksu_handle_stat (CONFIG_KSU 门控)
     - kernel/sys.c: __sys_setresuid 里 ksu_handle_setresuid
     - kernel/reboot.c: ksu_handle_sys_reboot 无条件调用
     - fs/exec.c: ksu_su_compat_enabled 静态键 + susfs_is_sdcard_android_data_not_decrypted
       静态键 (sucompat 选择)
     - fs/open.c / fs/read_write.c / drivers/input/input.c: v2.1.0 静态键形式沿用
   构建注意事项: 本环境跑在手机本体 (8G 内存), 只允许 make -j2 (严禁 -j8, 会 OOM)。

## 2. rekernel/0001-rekernel.patch   (593 行)
   Re:Kernel 集成 (drivers/rekernel/: rekernel.c 333行 + rekernel.h + Kconfig + Makefile,
   drivers/android/binder.c +113, kernel/signal.c +8)
   来源: ~/ReKernel-X/Integrate/patches.sh (须在内核根目录执行; 误从 ~ 执行会在 /root 产生 stray drivers/)
   备注: rekernel.c 的 cfg 全局改 static (与 techpack VL53L1 冲突); rekernel.h 补 include/linux/sched/jobctl.h
   defconfig 部分在 5. 的 patch 中 (CONFIG_REKERNEL=y, CONFIG_REKERNEL_NETWORK=n)

## 3. droidspaces/0001-droidspaces-cgroup-prefix.patch   (16 行)
   DroidSpaces: kernel/cgroup/cgroup.c cgroup_add_file 加前缀 (对 zygote 隐藏非 cgroup 项)
   来源: ~/Droidspaces-OSS/Documentation/Kernel-Configuration.md (Non-GKI 部分)
   defconfig Non-GKI 配置在 5. (SYSVIPC/POSIX_MQUEUE/PID_NS/IPC_NS/CGROUP_DEVICE/CGROUP_PIDS/
   CGROUP_NET_PRIO/DEVTMPFS/BRIDGE_NETFILTER/NF_TABLES/NETFILTER_XT_MATCH_ADDRTYPE/USER_NS;
   xt_qtaguid 补丁不适用 - 本树无此驱动)
   注意: defconfig 原有一行 "# CONFIG_PID_NS is not set" 需改为启用。

## 4. baseband-guard/0001-baseband-guard.patch   (77 行)
   Baseband-guard LSM 集成
   包含: security/Kconfig security/Makefile (security/baseband-guard -> /root/Baseband-guard symlink)
         security/selinux/Makefile (追加 sepatch.txt 内容, ifeq CONFIG_BBG BBG_USE_DEFINE_LSM)
         security/selinux/include/objsec.h (task_security_struct 加 bbg_cred 字段)
         security/selinux/include/bbg_tracing.h (symlink -> ../../baseband-guard/tracing/tracing.h)
   依赖: 第0步解包 Baseband-guard 到 /root/Baseband-guard (symlink 目标)
   注意: 本内核已 backport DEFINE_LSM, BBG 走 BBG_USE_DEFINE_LSM 模式,
         CONFIG_LSM 必须含 baseband_guard 否则 BBG Makefile abort。
   白名单分区 (baseband_guard.h allowlist): boot init_boot vendor_boot vendor_kernel_boot dtbo
         userdata cache metadata misc vbmeta vbmeta_system vbmeta_vendor recovery (+slot后缀+zram)

## 5. defconfig/0001-defconfig.patch   (46 行)
   arch/arm64/configs/vendor/kona-perf_defconfig 全部改动:
   CONFIG_KSU=y + CONFIG_KSU_SUSFS=y (全部 SUSFS 子选项), CONFIG_REKERNEL=y (NETWORK=n),
   Non-GKI DroidSpaces 配置, CONFIG_BBG=y, CONFIG_LSM="...,bpf,baseband_guard"

## 6. 可选 VFS 后端（二选一，见仓库主 README 的 "VFS backends" 一节）
   以下三个后端都劫持同一层 VFS + 使用互不兼容的 keyring/ioctl 协议，**同时只能开一个**:

   - Hybrid Mount:  Patches/Patch/hybridmount_patch_to_4.19.patch   (默认开)
   - NoMount:       本仓库无补丁, 走上游 kernel/setup.sh
   - ZeroMount:     Patches/Patch/zeromount_patch_to_4.19.patch     (默认关, 32 hunk)

   ⚠️ 顺序要求: ZeroMount 必须排在 SUSFS + BakaSU inline hooks **之后**。
      它的基线是「SUSFS + inline hooks 之后」的树，与 SUSFS 在 fs/readdir.c /
      fs/proc/task_mmu.c / fs/stat.c 上有上下文重叠。
      该补丁必须**纯新增**: `ksu_`/`susfs_` 删除行数必须为 0。校验方法:
        grep -cE '^-.*(ksu_|susfs_)' Patches/Patch/zeromount_patch_to_4.19.patch   # 必须为 0
      工作流里另有一道逐符号守卫兜底（见本节末尾）。

   ZeroMount 的 fs/Kconfig + fs/Makefile 改动**不在补丁里**，由工作流文本注入完成
   （原因: 这两个文件的双后端上下文锚点无法同时兼容「有/无 HybridMount」两种树，
   patch 的 fuzz 匹配会静默插错位置）。注入要点:
     - fs/Kconfig: 在**最后一个** endmenu 之前插入 `config ZEROMOUNT` 块
       （必须 `grep -n '^endmenu' fs/Kconfig | tail -1`，不能取第一个）
     - fs/Makefile: 尾部追加 `obj-$(CONFIG_ZEROMOUNT)		+= zeromount.o`

   ⚠️ **`0 reject` 不等于打对了。** 曾出现过补丁 0 .rej 却静默删掉 ksu_handle_stat
      的情况，直到编译期才死在 inline_hook_check.mk。因此在补丁之后必须逐符号核对
      SUSFS/KSU 钩子仍在（3 个工作流共 4 处守卫: build-oneplus-8 x1、
      build-luk-op8 x1、build-crdroid-op8 x2）:
        fs/stat.c:ksu_handle_stat / ksu_handle_vfs_fstat / ksu_is_init_rc_hook_enabled
                  / susfs_sus_kstat_spoof_generic_fillattr / zeromount_stat_hook
        fs/exec.c:ksu_handle_execveat        fs/open.c:ksu_handle_faccessat
        fs/read_write.c:ksu_handle_sys_read  kernel/sys.c:ksu_handle_setresuid

## 7. 全量参考
   0000-full-all-changes.patch: 全部改动合集 (排除 *.bak 备份文件), 适用于整体重放/对照

## 构建命令 (重放后)
   # 1) 合并配置 (必须含 oplus 片段, 否则 schgm-flash.c 编译失败)
   scripts/kconfig/merge_config.sh -m -O /root/kout \
     arch/arm64/configs/vendor/kona-perf_defconfig arch/arm64/configs/vendor/oplus.config
   cd /root/kout && make ARCH=arm64 CC=clang CLANG_TRIPLE=aarch64-linux-gnu- \
     CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
   # 2) 构建 (在内核根目录, O=/root/kout)
   make O=/root/kout ARCH=arm64 CC=clang CLANG_TRIPLE=aarch64-linux-gnu- \
     CROSS_COMPILE=aarch64-linux-gnu- \
     KCFLAGS="-Wno-visibility -Wno-incompatible-function-pointer-types -Wno-cast-function-type-strict -Wno-deprecated-non-prototype" \
     -j8
   # 3) 产物
   Image:  /root/kout/arch/arm64/boot/Image (54835216 B, v2.1.0)
   dtb:    cat kona.dtb kona-v2.dtb kona-v2.1.dtb > dtb.img (1428199 B, 与官方 DTB_SZ 一致)
   dtbo:   kona-{instantnoodle,instantnoodlep,kebab,lemonades}-overlay.dtbo

## AK3 打包要点 (参考 ~/success-ak3/ 两个可用包)
   anykernel.sh: do.devicecheck=0, BLOCK=boot, IS_SLOT_DEVICE=auto, dump_boot+write_boot
   dtb 命名为 dtb.img; tools 为 Magisk v30.7 arm64 (busybox/magiskboot/magiskpolicy)
   最终包: /root/ReSukiSU-kernel-instantnoodle.zip

## 验证快照
   build-config.kout               : /root/kout/.config (v2.2.0 Jack 版构建 #9)
   System.map.build9-v220-jack     : v2.2.0 Jack 方法构建 #9 (含 p->state=0/i_state 适配)
   System.map.build5-v210-resukiSU-new : v2.1.0 + ReSukiSU 058cdc93 构建 #8 (可开机兜底)
   System.map.build4-v220-nonamei  : v2.2.0 namei 回退版 (#7) - 开不了机, 留档
   System.map.build3-v220          : v2.2.0 首版 (构建 #6) - 开不了机, 留档
   System.map.build2-hotsteel      : 用户可正常开机的旧 v2.1.0 构建 (#4) 备份
   kernel.release: 4.19.325-cip132-st16-perf-g4238ee49a84b-hotsteel
   最终刷机包: /root/ReSukiSU-kernel-instantnoodle.zip (Image 54837264 B, v2.2.0)
   兜底包: 旧 v2.1.0 zip 已覆盖, 需要时按 0001 patch (v2.1.0 存档在 README 历史说明) 重建

## 参考仓库
   - gitlab.com/simonpunk/susfs4ksu : 官方仓库 (/tmp/opencode/susfs4ksu 本地 clone)
     kernel-4.19 分支冻结在 v1.5.5 (2025-02-23); v2.1.0=2026-03-20, v2.2.0=2026-06-21 (仅 gki 分支)
     v2.2.0 源码位于 gki-android15-6.6@be7b7ef (kernel_patches/fs/susfs.c 等 3 文件 + 50_add_susfs patch)
   - ~/android_kernel_oneplus_sm8250_KSUN_SUSFS : wagamy 的 v2.1.0 4.19 backport 参考 (同 base 4238ee49a84b,
     KernelSU-Next v3.1.0 + SUSFS v2.1.0, squash 提交 ac5f7e57d3f1; 注意其独立 IDA 方式已被 v2.2.0 废弃)
   - ~/ReSukiSU_DOC, ~/ReKernel-X, ~/Droidspaces-OSS, ~/Baseband-guard

## 2026-12-19 · OnePlus 8 组件同步

- ReKernel-X 采用 [myflavor v1.6](https://github.com/myflavor/ReKernel-X/commit/8c217319d7d73c40667650a43a485e9f185e3a92) 的公共代码与符号命名。保留 4.19 内置的 Binder、Signal 调用点和按操作设置的 Generic Netlink policy。上游外置模块专用的注册与卸载逻辑未移入。各工作流原有的启用条件保持不变。
- [DroidSpaces v7.6.0](https://github.com/ravindu644/Droidspaces-OSS/blob/0595f961392fe755ef0da6dacc592064d41cc3a7/Documentation/Kernel-Configuration.md) 的 Non-GKI 基础选项与通用配置一致。可选防火墙片段通过仓库变量 `DROIDSPACES_FIREWALL=true` 开启，仅在配置 DroidSpaces 时合并。4.19 测试树没有旧 ULOG，片段采用 NFLOG。核对时应检查 olddefconfig 后的 .config，部分通用名称在具体内核版本上会被丢弃。
- 通用补丁验证使用 LineageOS lineage-23.2 的 `98a7970af93b` 和 AArch64 GCC 14。8 个驱动对象、binder.o、binder_alloc.o 和 signal.o 编译及局部链接通过。另在 `4238ee49a84b` 的三个目标文件上通过 git apply --check。以上仅覆盖组件，不代表各 ROM 的整包编译或真机测试。
- 补充 Linux 4.19 的 CONFIG_NF_CT_NETLINK。启用 DroidSpaces 时，在 olddefconfig 后检查实际配置。缺少启动必需的命名空间会中止构建，非特权容器、资源限制、网络和可选防火墙的缺项会产生警告。运行期仍需用 droidspaces check 验证。

### 2026-12-19 · 全量上游同步（SUSFS 9cf4a5c + HybridMount dev + NoMount v2.4.0）

- **SUSFS（JackA1ltman/NonGKI_Kernel_Build_2nd `9cf4a5c`，合入 `simonpunk/susfs4ksu@cfa08c38`）**：
  - `fs/susfs.c`：`g` → `susfs_fsnotify_group`，`g_watch` → `susfs_watch_dir_data_media_0`（消除泛化符号名冲突）。
  - `scripts/kallsyms.c`：编译期符号隐藏表移除过宽的 `"g"`，补齐约 50 个新版 KSU/SUSFS 符号（含 `susfs_fsnotify_group`、`susfs_watch_dir_data_media_0`、`ksu_uid_policy_*`、`susfs_sus_kstat_*`、`susfs_open_redirect_*` 等）。
  - 验证：标准版与 Trop 版补丁均通过 `git apply --stat`、LOS 23.2 源码试打、`#if/#endif` 配平检查及 `scripts/kallsyms.c` 宿主 `gcc -fsyntax-only` 检查。
- **Hybrid Mount VFS（`Hybrid-Mount/meta-hybrid_mount` `dev@f98a2dc`，2026-12-17）**：
  - 同步 `hybridmount.{c,h}`：新增 `native_path` / `native_identity`（隔离原目标路径与模块目录，UID 拦截时回退原路径）及 EXT4/F2FS 只读共享 `read_file` 缓存；保留本地 in-tree `fs/hybridmount/Makefile` 与各树接线 hunk。
- **NoMount VFS（`maxsteeel/nomount` `dev@1cc85ff` / tag `v2.4.0`，2026-12-18）**：
  - 工作流动态拉取 `dev/kernel/setup.sh`，自动检出最新 tag `v2.4.0`（`NOMOUNT_BASE_VERSION="24"`，线协议日志自动输出 `v24 -> v2.4.x`）；同步更新工作流注释。
- **其余组件核对（均已是最新，无需补丁变更）**：
  - DroidSpaces v7.6.0（`0595f96`）、ReKernel-X v1.6（`8c21731`）、Baseband-guard（`48d9fde`，动态 `setup.sh`）、SUSFS-LKM（`Hotsteel2901/susfs4ksu-lkm` `legacy@0b197bf`）、rsuntk/KernelSU（`078583b`）、BakaSU（`07ca95c`，7 钩子契约不变）、SukiSU-Nova（`c776d8a`，动态克隆 `builtin`）。

### 2026-12-24 例行上游同步
- **Hybrid Mount VFS（`Hybrid-Mount/meta-hybrid_mount` `dev@157ca21` / `v6.3.0`，内核提交 `9470f74`）**：
  - 同步 NoMount 24 VFS 修复至 `06873ee3`：`readdir` 过滤循环与原生 EOF 判断（`hm_native_dir_eof` / `hm_iterate_filtered` / `hm_hijacked_dir_llseek`）、虚拟文件大小与 seek 刷新（`hm_sync_inode_size`）、`d_type` 保留、`LOOKUP_RENAME_TARGET` 与 `hm_hijacked_link` 保护、whiteout 改用 `d_drop`、异步 Direct I/O 保护及严格路径校验与错误透传。
  - 同步 `Kconfig` 新增 `select KEYS`，并在 4.19 内置 `fs/hybridmount/Makefile` 中补齐 `HM_HAVE_ITERATE` / `HM_HAVE_VM_FLAGS_CLEAR` / `HM_HAVE_SB_PRIVATE_D_OP` / `HM_HAVE_XATTR__GET` 宏检测。

### 2026-12-25 · LZ4 1.10.0 + ARMv8 NEON 与 ZRAM 扩展算法（全分支）

参考 [Numbersf/Action-Build](https://github.com/Numbersf/Action-Build) 的算法来源与实现，按 **OnePlus 8 (SM8250 / Linux 4.19 NonGKI)** 适配并集成至全部 7 个分支（`master` / `KSU` / `Pure` / `ReSuki_Luk` / `TropsPK` / `crdroid_Resuki` / `sukisu-nova`）：

- **上游来源**：
  - LZ4 1.10.0 + ARMv8 NEON：`Numbersf/lz4_oplus`（验证提交 `b9ca2bcaaa2f`）
  - LZ4K / LZ4KD / LZ4K_OPLUS：`SukiSU-Nova/SukiSU_patch` `other/zram/`（验证提交 `4ee085a39e3c`）
- **NonGKI 4.19 关键踩坑与修复**：
  1. **SCS `x18` 寄存器踩踏（致命）**：`LineageOS` 与 `crDroid` 开启了 `CONFIG_SHADOW_CALL_STACK=y`（`-ffixed-x18`）与 `CONFIG_CFI_CLANG=y`；上游 `lz4armv8.S` 在 `< 5.4` 分支误用 `w18`/`x18`。已在 `Patches/ZRAM/apply_lz4_419.sh` 中无条件改为 `w6`/`x6`，并经 `llvm-objdump -d` 确认产物零 `x18`/`w18` 指令。
  2. **4.19 缺少 `SYM_FUNC_*` / `SYM_INNER_LABEL`**：在 `lz4armv8.S` 注入 `ENTRY()` / `ENDPROC()` 兼容宏。
  3. **缺少 `<linux/errno.h>` 与 `EXPORT_SYMBOL(LZ4_compressBound)`**：在 `lib/lz4/lz4.c` 中自动补齐；`lib/lz4*`、`lib/lz4k*` Makefile 追加 `-Wno-error` 以兼容 `luk` 的 `CONFIG_CC_WERROR=y`（并移除 `lz4k_oplus/Makefile` 的 `GCOV_PROFILE := y`）。
  4. **Built-in `initcall` 顺序**：`crypto/lz4kd.c` 与 `lib/lz4k_oplus/lz4k.c` 由 `module_init()` 改为 `subsys_initcall()`（`.initcall4.init`），确保在 `drivers/block/zram` 初始化前完成算法注册。
  5. **无 `lzo-rle` / 无 `zstdn`**：4.19 仅包含 `lzo`（不含 5.1 新增的 `lzo-rle`），默认选择回退至 `ZRAM_DEF_COMP_LZO`；未移植 GKI `kernel/module.c` 黑名单 / `bad_version` 补丁。
  6. **`CONFIG_HYBRIDSWAP` 与 `CONFIG_ZRAM_WRITEBACK` 互斥**：`luk` 与 `TropsPK` 启用了 `CONFIG_HYBRIDSWAP=y`（依赖 `!ZRAM_WRITEBACK`）。`configure_zram_defconfig.sh` 在检测到 `CONFIG_HYBRIDSWAP=y` 或传 `--no-writeback` 时自动跳过 `CONFIG_ZRAM_WRITEBACK=y`。
  7. **`TropsPK` `fs/incfs/data_mgmt.c` 单行调用差异**：同时适配多行（LOS/crDroid/luk）与单行（TropsPK）两种 `LZ4_decompress_safe` 形式。
  8. **NonGKI 安全 ZRAM 辅助模块（`zram-module/`）**：参考 `ZRAM.zip`，但面向内置 `CONFIG_ZRAM=y` 不执行 `rmmod`/`insmod`；切换前先校验 `/sys/block/zram0/comp_algorithm`，失败不破坏现有 swap 并自动回退 `lz4`，日志输出至 `/data/adb/zram_module.log`。
  9. **工作流输入上限**：所有分支仅新增 `lz4_update`（默认 `true`）与 `zram_config`（默认 `1/lz4kd/8589934592`）2 个输入，全部分支 `workflow_dispatch.inputs` ≤ 9（满足 GitHub 10 个上限）。
- **验证结果**：
  - `los` / `crdroid` / `luk` / `tropspk` / `ksu_pin (4238ee49a84b)` 五棵内核树脚本应用与幂等性断言全部通过。
  - 真实 ARM64 Clang 交叉编译（`los`、`luk`、`tropspk`）：`lib/lz4/`、`lib/lz4k/`、`lib/lz4kd/`、`lib/lz4k_oplus/`、`crypto/{lz4,lz4hc,lz4k,lz4kd,842,zstd,deflate}.o`、`drivers/block/zram/`、`fs/incfs/data_mgmt.o`、`lib/decompress_unlz4.o` 及 `los` `fs/erofs/decompressor.o` 全部 **0 error, 0 warning**；`los` 验证 `CONFIG_CFI_CLANG=y` + `CONFIG_SHADOW_CALL_STACK=y` + `CONFIG_ZRAM_WRITEBACK=y`；`luk` 验证 `CONFIG_CC_WERROR=y` + `CONFIG_HYBRIDSWAP=y` + `CONFIG_OPLUS_FEATURE_WIFI_ROUTERBOOST=m`；`tropspk` 验证 `CONFIG_HYBRIDSWAP=y` + `CONFIG_OPLUS_ZRAM_OPT=y`。
- **实机踩坑与修复（`ZRAM-Module` `v1.4.0-nongki` → `v1.4.1-nongki`）**：
  - **实机现象**（OP8 Android 17 / `4.19.325-perf-g98a7970af`，`sukisu-nova` 实机刷入成功，9 算法全部注册且 `lz4kd` 正常读写 1.6GB+、压缩率 44.4%）：
    1. 点击模块 `action.sh` 时，当前 `zram0` 已是 `[lz4kd]` / `8589934592`，却打印 `[!] 设置 'lz4kd' 失败，回退到 lz4` → `mkswap` 仍执行 → 最终算法仍是 `[lz4kd]`。
    2. 随后 NoActive 显示 `虚拟内存 (Swap): 0.33 / 0.33 GB`（满红），2 分钟后 Scene 显示 `/proc/swaps` 仍有 `/dev/block/zram0 8191 MB (prio -2)` 但 `/proc/meminfo` 为 `SwapTotal: 136 kB / SwapFree: 0 kB`（`inuse` 从 338MB → 12MB → 136kB 缓慢递减）。
  - **内核源码级根因**：
    1. Linux 4.19 `mm/swapfile.c` `SYSCALL_DEFINE1(swapoff)` 在进入 `try_to_unuse()` 前清除 `SWP_WRITEOK` 并从 `total_swap_pages`/`nr_swap_pages` 扣除 `p->pages`；期间 `si_swapinfo()` 上报 `SwapTotal = inuse_pages`、`SwapFree = 0`。因 4.19 的 `try_to_unuse()` 为按页扫全进程 `mmlist` 的 O(pages × mms) 实现（5.7 才重构），在线 `swapoff` 1.6GB 已用 ZRAM 需数分钟，期间整个系统 `SwapFree == 0`。
    2. `v1.4.0` `action.sh` 在配置已一致时仍无条件触发 `swapoff`，且未加锁、未检测后台 draining 状态；并发或重复调用时第二次 `swapoff` 因 `!SWP_WRITEOK` 立刻返回 `-EINVAL` 被 `2>/dev/null || true` 吞掉，紧接着 `reset`/`comp_algorithm`/`disksize` 全返回 `-EBUSY`（`action.sh` 未做 `exec 2>&1` 导致 stderr 被管理器吞掉），误报 `[!] 设置 'lz4kd' 失败，回退到 lz4`，并在 swap 仍活跃/回收期间危险执行了 `mkswap /dev/block/zram0`。
    3. `v1.4.0` 沿用上游 GKI 的 `echo 0 > /sys/block/zram0/disksize`，在 Linux 4.19 `disksize_store()` 中恒返回 `-EINVAL`（`if (!disksize) return -EINVAL;`）。
    4. Android `/system/bin/sh`（`mksh`）使用 32 位有符号整数算术，`num * 1024 * 1024 * 1024` 解析 `8G` 等带后缀容量时会溢出成 `0`。
  - **修复（`v1.4.1-nongki`，新增共享库 `zram-module/zram_common.sh`）**：
    - 移除无效的 `echo 0 > /sys/block/zram0/disksize`；`action.sh` 加 `exec 2>&1` 并同步写 `/data/adb/zram_module.log`。
    - 纯 POSIX 32 位安全算术（全部换算为 KB + 逐位除 1024，零 `awk` 依赖）与防 CRLF `config.prop` 解析器。
    - 原子锁目录 `/data/adb/.zram_module.lock`（带存活 PID 校验）+ 内核 draining 检测（`SwapActive && SwapFree==0 && SwapTotal < zram0_size` 或 `pidof swapoff`）。
    - `action.sh` 在当前算法与容量已匹配 `config.prop` 时直接打印状态（含 `mm_stat` 压缩率）并跳过停用；确需切换时先校验可用物理内存余量并提示 4.19 `swapoff` 耗时。
    - `swapoff` 失败或 `/proc/swaps` 未退出时立刻中止，绝不在活跃 swap 上执行 `reset`/`mkswap`；`reset` 最多重试 10 次并强制校验 `/sys/block/zram0/initstate == 0`，失败时恢复原 `swapon`。
    - `config.prop` 默认 `ZRAM_PRIORITY=32758`（对齐 QCOM/LineageOS `init.qcom.post_boot.sh`）；`service.sh` 开机后等待 `vendor post_boot` 完成 zram 初始化（5~15s）再接管。

### 2026-12-26 · FinaSU 独立分支集成与 Linux 4.19 NonGKI 移植

自 `master`（`8a8f8e6`）创建独立分支 **`FinaSU`**，为 OnePlus 8（`instantnoodle`，SM8250 / LineageOS 23.2 A16，Linux 4.19）集成 **[LyraVoid/FinaSU](https://github.com/LyraVoid/FinaSU)**（`master`，验证版本 `v2.2.0-708bf72d@master` / `KSU_VERSION=33457`），并完整移植/保留 SUSFS v2.4.0（内置 SUSFS Inline + 可选外置 SUSFS-LKM）、Hybrid Mount VFS、NoMount VFS、ReKernel-X v1.6、DroidSpaces v7.6.0、Baseband Guard、LZ4 1.10.0 + ARMv8 NEON 与 ZRAM 扩展算法 + `ZRAM-Module`（`v1.4.1-nongki`）。

- **新增补丁与脚本（`Patches/FinaSU/`）**：
  - `Patches/FinaSU/apply_finasu_419.sh`：生成 `drivers/kernelsu/include/compat_419.h` 与 `drivers/kernelsu/compat_419.c`，并幂等适配 15 个 FinaSU 源码文件：
    1. **UAPI / 头文件与 `preinit/runner.elf` 链接**：自动检测 `include/linux/uaccess.h` 是否已回溯 `*_nofault` API（LineageOS 4.19 `mm/maccess.c` 已回溯，避免重复声明；原版 4.19 自动降级到 3 参 `access_ok` + `probe_kernel_{read,write}`）；`preinit/runner/nolibc/sys/mount.h` 使用 `__has_include(<linux/mount.h>)` 回退 `<linux/fs.h>`；`build-process/action.yml` 在编译 FinaSU 前自动执行 `make headers_install` 与 `make security/selinux/`。
       - **CI 踩坑（run `51935874513`，Ubuntu 26.04 `libxml2.so.2` 缺失）**：`LLVM-19.1.7-Linux-X64.tar.xz` 自带的 `clang-custom/bin/ld.lld` 动态依赖 `libxml2.so.2`，而 Ubuntu 26.04（`ubuntu-latest`）已升级为 `libxml2.so.16`，仅用 `command -v ld.lld` 会误选该无法启动的二进制导致 `preinit/runner.elf` 链接失败（其余 47 个 FinaSU 对象与内核编译均 0 警告 0 错误）。修复：在 `build-env/action.yml`（26.04 段）额外安装系统原生 `lld`（`/usr/bin/ld.lld`），同时将 `Kbuild` 改为通过 `"$l" --version` 实测可用性依次探测 `ld.lld` → `/usr/bin/ld.lld` → `$(LD)`，且仅当所选链接器支持时才附加 `-z noseparate-code`（GNU ld < 2.31 默认即为连续 `PT_LOAD` 布局）。
    2. **SELinux 4.19（`< 5.9` / `< 5.7` / `< 5.1`）完整适配**：`selinux/sepolicy.{h,c}` 与 `selinux/rules.c` 适配 `flex_array`（`te_avtab.htable`、`type_attr_map_array`、`type_val_to_struct_array`、`sym_val_to_name[SYM_TYPES]`）、旧版 `struct filename_trans`（`stype`/`ttype` + `filename_trans_ttypes`）、`selinux_state.ss->policy_rwlock` + `selinuxfs_mount->mnt_sb->s_fs_info->mutex`、`ksu_dup_policydb()` 与 `add_type()` 内的 `susfs_add_sus_type()` 注册；`feature/selinux_hide.c` 完整适配 `selinux_state.ss->status_lock/status_page`、`symtab_search`、`sidtab_search` 与 `flex_array` 查找，使 `selinux_hide` 在 4.19 上完整可用。
    3. **实机运行时关键踩坑修复（深度审计与全量链接发现）**：
       - **`hook/arm64/patch_memory.c` 2MB/1GB 块映射失效（致命）**：Linux `< 5.6` ARM64 不存在 `pud_leaf`/`pmd_leaf`（仅定义 `pud_sect`/`pmd_sect`），导致 `phys_from_virt()` 对内核 2MB 块映射的 `.rodata`/`.text`（如 `sys_call_table`、`write_op`、`security_hook_heads`）误判 `pmd_bad()` 并返回 `-ENOENT`。改为在 `pud_bad`/`pmd_bad` 前优先检测 `pud_sect`/`pmd_sect` 并按 `PUD_MASK`/`PMD_MASK` 对齐物理地址。
       - **`policy/app_profile.c` `disable_seccomp()` 原子上下文休眠（致命）**：4.19 上 `put_seccomp_filter()` 释放 BPF 过滤器可能触发休眠，不能在持有 `spin_lock_irq(&current->sighand->siglock)` 时调用；改为通过 `kmalloc` + `memcpy(fake, current, sizeof(*fake))` 移至 `spin_unlock_irq()` 之后调用 `put_seccomp_filter(fake); kfree(fake);`。
       - **`compat_419.c` 补齐 `__weak path_mount()` 与 `__weak path_umount()`**：全量 `vmlinux` LTO 链接捕获到 `infra/su_mount_ns.c`（individual 挂载命名空间模式）调用了 5.9+ 的 `path_mount()`；通过基于 4.19 原生 `do_mount()`（不消耗 `path` 引用）的 `__weak path_mount()` 与基于 `d_path()` + 先 `path_put()` 再 `ksys_umount()` 的 `__weak path_umount()` 同时解决链接与非 `MNT_DETACH` 场景 `-EBUSY` 问题。
       - **`extension/susfs.c` 补齐 `CMD_SUSFS_SET_SUS_PATH_UID_FILTER` 分发**：兼容本仓库 4.19 SUSFS v2.4.0 的路径 UID 过滤命令。
       - **`infra/seccomp_cache.c` / `infra/file_wrapper.c` / `manager/pkg_observer.c` / `feature/path_hide.c`**：补齐 `< 5.11` seccomp cache 空桩、`< 5.1`/`< 4.20` `file_operations` 成员门控、4.19 `fsnotify_ops.handle_event` 回调，以及 `< 5.6` 下 `path_hide` 安全降级返回 `supported=0`（路径隐藏由 SUSFS v2.4.0 承担）。
  - `Patches/FinaSU/finasu_susfs_inline_hooks_419.patch`（纯新增 155 行、0 删除、0 fuzz）：实现 `LyraVoid/FinaSU` `kernel/tools/check_susfs_inline.sh` 要求的全部 12 处内核入口点（`drivers/input/input.c`、`fs/exec.c` 含 `ksu_setup_preinit_file` + `ksu_preinit_handle_post_execveat` PID 1 守卫与 `putname()` 前失败重试、`fs/open.c`、`fs/read_write.c` 1 参 `ksu_handle_sys_read(fd)`、`fs/stat.c` 含 `vfs_statx_fd`、`kernel/reboot.c`、`kernel/sys.c`）。全部内联钩子以 `#ifdef CONFIG_KSU_HOOK_SUSFS_INLINE` 门控（`reboot.c` 以 `#ifdef CONFIG_KSU_SUSFS` 门控），关闭 SUSFS 或 `susfs_lkm=true` 时切换 FinaSU 原生 `CONFIG_KSU_HOOK_TRACEPOINT=y` 后端，不调用 `syscall_hook_patches.sh`。
- **官方管理器签名与配置**：
  - `EXTRA_CMDS` 内置 `KSU_REQUIRE_PREINIT=1` 与从官方 `FinaSU_v2.2.0_33457-release.apk` 提取的 v2 证书签名（`KSU_EXPECTED_SIZE2=0x02cc`、`KSU_EXPECTED_HASH2=2d89b50aaf1db013c2b6738f973f48b62ea21a3a8d7216bfec3521065d448458`、`KSU_SECOND_SIGNATURE_RELEASE=1`）；工作流使用 `git clone --filter=blob:none` 保留完整提交历史以正确计算 `KSU_VERSION = 30000 + count`。
- **本地真实编译与链接验证结果（ARM64 Clang + Full LTO + CFI + SCS）**：
  - **SUSFS Inline 模式（全量组件）**：LineageOS 23.2 + `vendor/oplus.config` + `droidspaces.config` + FinaSU（`v2.2.0-708bf72d@master`, `KSU_REQUIRE_PREINIT=1`）+ SUSFS v2.4.0（含 `PRIORITY_UID_FILTER`）+ HybridMount + ReKernel-X v1.6 + Baseband Guard + LZ4 1.10.0 NEON + ZRAM `lz4kd`，**全内核编译与 LTO 链接 0 错误**；产出：
    - `out/vmlinux`：732,094,864 B（699 MB）
    - `out/arch/arm64/boot/Image`：56,946,704 B（55 MB，ARM64 little-endian 4K boot Image）
    - `out/drivers/kernelsu/preinit/runner.elf`：14,840 B（15 KB，AArch64 statically linked ELF）
  - `llvm-nm out/vmlinux` 核验全部核心符号存在：`ksu_handle_{execveat,execveat_sucompat,post_execveat_sucompat,faccessat,sys_read,stat,vfs_fstat,sys_reboot,setresuid,input_handle_event}`、`ksu_setup_preinit_file`、`ksu_preinit_handle_post_execveat`、`ksu_preinit_runner_start`、`path_umount`、`path_mount`、`susfs_{add_sus_type,add_sus_avd_allowed_by_type,set_priority_uid_filter,set_sus_path_uid_filter,parse_priority_app_strings}`、`ksu_selinux_hide_running`、`initialize_fake_status`、`hybridmount`、`rkx_init`、`LZ4_arm64_decompress_safe`、`lz4kd_encode`、`bbg`。
  - **Tracepoint 模式（`CONFIG_KSU_SUSFS=n` + `CONFIG_KSU_HOOK_TRACEPOINT=y`）**：`drivers/kernelsu/` 全对象（含 `syscall_event_bridge.o` / `syscall_hook_manager.o`）及 7 个内核文件编译 **0 错误 0 警告**；SUSFS-LKM 5 个 4.19 补丁 `--dry-run` 全部通过；全部工作流通过 `actionlint v1.7.7` 0 错误校验且 `workflow_dispatch.inputs` ≤ 8。

### 2026-12-31 · Kali NetHunter 全量可选集成（全 8 分支）

在不破坏任何分支既有集成（BakaSU / FinaSU / KSU-backslashxx / SukiSU-Nova / Pure / ReSuki_Luk / TropsPK / crdroid_Resuki + SUSFS v2.4.0 / SUSFS-LKM + HybridMount / NoMount + ReKernel-X v1.6 + DroidSpaces v7.6 + Baseband Guard + LZ4 1.10.0 NEON + ZRAM 扩展算法）的前提下，为全部 8 个分支接入可选工作流开关 **`nethunter`**（默认 `false`）：

- **正常编译（`nethunter=false`，默认）**：零侵入，完全沿用各分支原有的官方 LineageOS / crDroid / Luk / TropsPK 内核源与构建链路，不拉取也不应用任何 NetHunter 补丁。
- **开启 NetHunter（`nethunter=true`）**：
  - **`Patches/NetHunter/apply_nethunter_419.sh`**（幂等脚本）：
    1. 拉取 Kali 4.19 核心补丁（`add-wifi-injection-4.19`、`add-ub500-to-btusb`、`fix-ath9k-naming-conflict`、现代 `mac80211` `rtw88` 驱动覆盖 8812AU/8814AU/8821AU/8821CU/8822BU/8822CU/8723DU）；
    2. 集成 CARsenal `V0lk3n/usb-can-2-module`（`hlcan`）并改为 `obj-$(CONFIG_hlcan) += hlcan.o` 全量内建（零多余 `.ko`，兼容 `PACK_KMODULES=false` 与 `Pure` `HotSPatch2`）；
    3. 应用跨树统一化 `Patches/NetHunter/qcacld3_frame_inject.patch` 完整移植 QCA6390 内置 Wi-Fi 监控模式 + 原始帧注入 + `VDEV START` 信道调谐，并用 Python 锚点同时兼容 LOS/crDroid 与 Luk/TropsPK (`OPLUS_FEATURE_WIFI_DCS_SWITCH`) 两种 `wlan_hdd_state_ctrl_param_write()` 形态以及 `qca_vendor.h`；
    4. 扩展 `drivers/base/firmware_loader/main.c` 的 `fw_path[]`（新增 `/data/local/nhsystem/firmware` 等），根治只读 EROFS `/vendor` 外置网卡固件加载问题；
    5. 4.19 + Clang 19 + `CONFIG_CFI_CLANG=y` + `CONFIG_CC_WERROR=y` 专项修复：`ath6kl/txrx.c` CIP 泄漏的 `timer_delete_sync` -> `del_timer_sync`、`ath6kl/main.c` 括号、`pcan_usb_pro.c` `u8 -> int`、`fs/nfs/read.c` `readpage_async_filler(void *data)` 修正原生 `filler_t` 签名（避免 CFI 运行期 panic 而非强转函数指针）、`fs/userfaultfd.c` `mmap_locked -> mmap_lock`、`SUNRPC cl_softerr`、各 NetHunter 驱动 Makefile 追加 `-Wno-error`；
    6. **钩子防篡改红线**：参考本文件 ZeroMount 教训（0 reject 不等于打对了），刻意**不触碰** `fs/stat.c`（跳过非必需的 `statx` 反向移植）以及其余 8 个 SUSFS/KSU 钩子关键文件，并在脚本前后对 9 个核心文件执行 SHA-256 逐字节一致性校验。
  - **`Patches/NetHunter/nethunter.config` + `configure_nethunter_defconfig.sh` + `check-config.sh` + `check-vmlinux.sh`**：合并全量无线/BT/USB ConfigFS HID-4/CD-ROM/SocketCAN+HLCAN/SDR/NFS/CIFS/NTFS 配置，显式保护 `luk` 的 `CONFIG_OPLUS_FEATURE_WIFI_ROUTERBOOST=m` 与 `CONFIG_HYBRIDSWAP=y`；`olddefconfig` 后联动复检 NetHunter（44 项 + HWSIM/CFI 防线）+ DroidSpaces + ZRAM，链接后校验 `out/vmlinux` 14 组核心驱动符号。
  - **`nethunter-module/` + `Patches/NetHunter/package_nethunter_module.sh`**：随构建产物打包 `NetHunter-Module-*.zip`（并在 `build-release.yml` 自动上传），包含 ARM64 `busybox_nh-1.38.0` / `hid-keyboard` / `screenres`、181 个官方外置硬件固件（含 rtw88 全系）（含已修复 8KB `rt3070.bin`）、Metamodule 安装期固化软链（ZIP 0 软链）、全局 Mount NS `bootkali-wrapper`、SELinux 规则及 `nh-wlan-mon` / `nh-usb-gadget` / `nh-bt-arsenal` / `nh-ksu-check`；兼容 BakaSU / FinaSU / SukiSU Nova / KernelSU / HybridMount / NoMount / APatch / Magisk。
  - **Linux 4.19.157（TropsPK）与链接/打包细节**：① 4.19.157 的 `include/linux/build_bug.h` 缺少 `static_assert()` 导致 `rtw88` 在 Clang 19 报 `expected ')'`，`apply_nethunter_419.sh` 按需补入 `#ifndef static_assert` 兼容宏（4.19.325 树零改动）；② 内建 `hlcan.c` 将 `global_lock` 改为 `static spinlock_t` 避免污染全局符号表，并将 `check-vmlinux.sh` 的 HLCAN 校验精准对齐 `hlcan_do_set_mode|hlcan_bittiming_const`；③ `package_nethunter_module.sh` 的 `git sparse-checkout set` 使用目录路径 `module/system/bin` 兼容 Git 默认 cone 模式，已实测在线打包 `14M / 181 官方固件 / 0 软链` 通过。
  - **CI 稀疏检出软链与公开上游资产修复**：① `kali-nethunter-kernel-builder/patches/4.19/{add-ub500-to-btusb,fix-ath9k-naming-conflict}.patch` 是指向 `../4.04/` 与 `../4.14/` 的相对软链，稀疏检出仅拉 `patches/4.19` 会在干净 CI runner 上报 `No such file or directory`，`apply_nethunter_419.sh` 现同步检出 `patches/4.19 patches/4.14 patches/4.04` 并逐一 `test -f` 验真，同时将 `add-wifi-injection-4.19` 与 `fix-ath9k-naming-conflict` 幂等标记修正为独占字符串（防止 `htc_start`/`htc_stop` 与 `qcacld-3.0` 符号冲突）；② `package_nethunter_module.sh` 彻底移除对私有测试仓的依赖，改为直接从官方公开 Kali GitLab（`kali-nethunter-installer`）稀疏拉取 ARM64 `busybox_nh-1.38.0`、`hid-keyboard`、`screenres` 及 181 个官方外置固件（含 `rtw88` 全系并自动修复 10B `rt3070.bin` 占位）。
  - **严格 CFI 运行时防 panic 保护**：`master`/`FinaSU`/`KSU`/`crdroid_Resuki`/`Pure` 默认开启严格 `CONFIG_CFI_CLANG=y`（`CFI_PERMISSIVE` 未开）；为避免传统 NetHunter 外置无线/CAN/SDR/帧注入驱动在真机触发间接函数指针 CFI panic，`nethunter.config` 在 `nethunter=true` 时自动附加 `CONFIG_CFI_PERMISSIVE=y`（保留 CFI 审计日志而不 panic；无 CFI 分支 `olddefconfig` 自动忽略），`check-config.sh` 同步强制校验该防线。
  - **真机启动/进桌面黑屏重启根因与 7 项稳定性修复（2026-12-31 `sukisu-nova` 实机排查）**：
    1. **空页解引用 Kernel Panic（必现）**：`qcacld3_frame_inject.patch` 新增的 `.get_channel = wlan_hdd_cfg80211_get_channel` 在 `nl80211_send_iface()` 查询 `p2p-dev-wlan0`（`NL80211_IFTYPE_P2P_DEVICE`，`wdev->netdev == NULL`）时，未判空即调用 `WLAN_HDD_GET_PRIV_PTR(wdev->netdev)`（`netdev_priv(NULL) == 0x840` 非空，绕过 `if (!adapter)`，解引用 `adapter->mon_chan_freq` 触发瞬时内核崩溃）；同步修复 `wlan_hdd_cfg80211_get_channel()`（增加 `!wdev || !wdev->netdev` 前置判空、`osif_psoc_sync_op_start` SSR 保护、`adapter->magic` 校验、限定仅在 `QDF_MONITOR_MODE` 返回并校验 `cfg80211_chandef_valid()`）、`wlan_hdd_frame_inject.c` 3 个 vendor handler、`wlan_hdd_rx_monitor.c` 及 `wlan_hdd_frame_inject_debug.c`（`!adapter->dev`）。
    2. **开机劫持 `wlan0`/`wlan1`（必现）**：`CONFIG_MAC80211_HWSIM=y` 内建会在 `qcacld-3.0`（QCA6390）probe 之前用默认 `radios=2` 抢占 `wlan0`/`wlan1`/`hwsim0`，破坏 Android `WifiService`/`wificond`；已改为 `# CONFIG_MAC80211_HWSIM is not set`，并升级 `configure_nethunter_defconfig.sh` 支持 `# CONFIG_* is not set` 语法，在 `check-config.sh` 加入强制反回归断言禁止 `CONFIG_MAC80211_HWSIM=y`。
    3. **普通 Wi-Fi 管理帧丢包与卸载竞态**：修复 `wma_mgmt.c` 误吞 `desc_id == 0`（正常 STA 管理帧池从 0 开始）以及 `wma_deinit_injection_queue()` 未先置 `ctx->is_initialized = false` 导致 Wi-Fi 开关/SSR 时 `reaper_work` 重入竞态。
    4. **CFI 合规与固件搜索序保护**：将 `wlan_hdd_wext.c:hdd_wext_giwfreq()` 参数修正为标准 `union iwreq_data *wrqu`（移除不安全 `(iw_handler)` 强转并限定 monitor mode）；`drivers/base/firmware_loader/main.c` 保留原厂 `fw_path[]` 顺序零改动，仅在 `/lib/firmware` **末尾**追加 `/data/local/nhsystem/firmware`（避免干扰 Oplus/Android `ueventd`）；移除无用的 `CONFIG_BT_HCIUART*`/`HCIBCM203X`/`HCIBPA10X`/`HCIBFUSB` 及 `CONFIG_NFSD*` 服务端以精简内核体积并避免触碰 SM8250 `/dev/ttyHS0`。
  - **工作流输入上限校验**：全部分支仅新增 1 个布尔输入 `nethunter`（默认 `false`），`sukisu-nova/build-release.yml` 精确达到 10/10，其余分支 5~9/10，全部通过 `actionlint v1.7.7` 0 错误校验。
- **实测验证结果**：
  - `los23` / `crdroid` / `luk` / `tropspk` / `ksu_pin (4238ee49a84b)` 五棵真实内核树：`apply_nethunter_419.sh` 首次应用 0 reject、二次重跑幂等通过、9 个 SUSFS/KSU 钩子文件 SHA-256 零变动、44/44 NetHunter `olddefconfig` + DroidSpaces 校验全通过。
  - 真实 CI 同版 **LLVM 19.1.7** ARM64 交叉编译：`los23`（`CONFIG_CFI_CLANG=y + CONFIG_LTO_CLANG=y + CONFIG_SHADOW_CALL_STACK=y + CONFIG_CC_WERROR=y`）、`luk`（`CONFIG_CC_WERROR=y + CONFIG_HYBRIDSWAP=y + CONFIG_OPLUS_FEATURE_WIFI_ROUTERBOOST=m`）、`tropspk`（4.19.157）全部 NetHunter 子系统及 `qcacld-3.0` 帧注入驱动 **0 error** 编译通过。

### 2027-01-02 例行上游同步
- **SUSFS 4.19（`JackA1ltman/NonGKI_Kernel_Build_2nd` `mainline@81a59e9`）**：
  - `fs/susfs.c` 补齐 `#include <linux/seccomp.h>` 与 `#ifdef CONFIG_SECCOMP` 的 `!seccomp_mode(&current->seccomp)` 放行判断，确保已获 root 权限的应用始终可见 sus 路径；同时修复 `void susfs_init(void) {` 末尾多余反斜杠。
- **`Patches/syscall_hook_patches.sh`（`JackA1ltman/NonGKI_Kernel_Build_2nd` `mainline@80ef028`，v2.3）**：
  - 同步 `ksu_handle_post_execveat`、`KSU_MANUAL_HOOK_AUTO_*` 探测及 SELinux 钩子清理，并在工作流调用时传入 `DEFCONFIG_PATH`。
- **NoMount / DroidSpaces / HybridMount 核对**：
  - NoMount 上游已发布 `v2.4.1`（工作流无参调用 `setup.sh` 自动跟随最新 tag）；DroidSpaces 升至 `v8.1.0`（无 4.19 新增内核配置要求）；HybridMount VFS 内核源码自 `v6.3.0`（`157ca21`）后无变动。
- **FinaSU 原生 4.19 兼容层适配（`LyraVoid/FinaSU@5ad680c`）**：
  - 上游 FinaSU 新增 `kernel/compat/legacy.mk` 原生 Linux 4.19 内置支持，导致旧版 `apply_finasu_419.sh` 在 `sulog/event.c` 锚点处冲突。已更新 `Patches/FinaSU/apply_finasu_419.sh` 自动检测 `compat/legacy.mk`，原生模式下仅施加 OP8 4.19 CI 专属三项适配（`KSU_RUNNER_LD` 跳过失效 `ld.lld`、`CMD_SUSFS_SET_SUS_PATH_UID_FILTER` 分发、`hook/arm64/patch_memory.c` 的 `pud_sect`/`pmd_sect` 块映射支持），并保留对旧版 FinaSU 提交的回退逻辑。

### 2027-01-02 LineageOS 内核分支迁移（`lineage-23.2` → `lineage-24.0` / Android 17）
- **内核基线升级**：`LineageOS/android_kernel_oneplus_sm8250` 从 `lineage-23.2`（`98a7970af93b` / `v4.19.325-cip136`）切换至 **`lineage-24.0`**（基线 `592f8d58a29f` / `v4.19.325-cip137`，Android 17），同步更新工作流（`KERNEL_BRANCH: "lineage-24.0"`、`ROM_TEXT: "lineage24.0_a17"`、构建与发布说明）、`README.md`、`README_cn.md`、`Supported_list.md` 等文档（保留工作流文件名 `build-oneplus-8-los23-a16.yml` 以延续 GitHub Actions 历史与引用）。
- **全面适配性检查（在 `lineage-24.0@592f8d58a29f` 真实内核树上实测）**：
  - `kona-perf_defconfig` 新增 `CONFIG_FUSE_BPF=y` 与 `CONFIG_CMA_SYSFS=y`（`CONFIG_CFI_CLANG=y` / `CONFIG_LTO_CLANG=y` 保持不变）；`Makefile` 简化 Clang 警告开关，无冲突。
  - 静态补丁 `--dry-run` 全部 0 失败通过：`susfs_patch_to_4.19.patch`、`hybridmount_patch_to_4.19.patch`、`finasu_susfs_inline_hooks_419.patch`、`resukisu_inline_hooks.patch`、`backslashxx_manual_hooks.patch`、`rkx-4.19.patch`、`qcacld3_frame_inject.patch`。
  - `Patches/ZRAM/configure_zram_defconfig.sh` 与 `Patches/NetHunter/configure_nethunter_defconfig.sh` 均实测通过（`apply_nethunter_419.sh` 已原生兼容 LOS 24.0 `qca_vendor.h` / `wlan_hdd_cfg80211.c`）。
- **踩坑修复（`Patches/ZRAM/apply_zram_algos_419.sh`）**：
  - `lineage-24.0` 提交 `88679715b`（`BACKPORT: zram: default to lzo-rle instead of lzo`）原生回溯了 `crypto/lzo-rle.c`，并在 `drivers/block/zram/zcomp.c` 加入 `"lzo-rle"`、将 `drivers/block/zram/zram_drv.c` 的 `default_compressor` 改为 `"lzo-rle"`。
  - 旧脚本仅匹配 `"lzo"` 且硬性断言 `! grep -q '"lzo-rle"' drivers/block/zram/zcomp.c`，在 `lineage-24.0` 上会导致 ZRAM 补丁阶段直接失败。已修复为同时兼容 `"lzo"` 与 `"lzo-rle"` 替换，并仅在内核树不存在 `crypto/lzo-rle.c` 时执行 `lzo-rle` 反向断言。
