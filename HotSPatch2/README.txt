========================================================================
 HotSPatch2 v2.0 — 通用安全 Android boot.img 内核替换 & Root 协同修补工具
 协议: HHG 自由软件协议 v1.0（签署人: HHG，详见同目录 LICENSE）
========================================================================

这是什么？
----------
HotSPatch2 是 Pure 内核的 2.0 发布工具包（非 AnyKernel3 recovery 刷机包）。
纯 Python 3 标准库实现，零第三方依赖，支持 Linux / macOS / Windows / Termux：

  1. 通用内核替换：支持 Android boot header v0 / v1 / v2 / v3 / v4
     （Non-GKI 与 GKI boot.img 通用），自动识别页大小、OS 版本与安全补丁日期，
     保留原 ramdisk / second / recovery_dtbo / dtb / cmdline，重算 SHA1 id，
     自动剥离失效 AVB footer / boot signature。
  2. 自动识别 Magisk / APatch APK（遵循官方修补流程）：
     把官方 Magisk APK 或 APatch APK 放到本目录中，运行脚本会自动扫描识别
     APK 类型与版本，让你在菜单中选择：
       [0] 仅替换内核（Pure，不注入 Root）
       [1] 使用 Magisk 官方 boot_patch.sh 流程修补
       [2] 使用 APatch 官方 boot_patch.sh + kpimg + kptools 流程修补
  3. 多重安全防线：
     - 自动在 backup/ 目录留存原始 boot.img 时间戳备份，绝不覆盖原文件；
     - 拒绝把错误文件（dtb / boot.img / zip / 过小文件）误当 kernel；
     - 分区尺寸防溢出预警；
     - 原子写入（先写临时文件，内置自校验通过后才生成最终镜像）；
     - Root 修补严格调用 APK 内自带的官方 boot_patch.sh，绝不魔改或跳过官方校验；
       若当前主机无法直接运行 Android ELF 二进制（如 Windows/macOS 或架构不匹配），
       支持通过已连接的 ADB 自动在手机端 /data/local/tmp 执行官方脚本并拉回成品，
       或安全输出纯净内核替换镜像供你在手机 App 中一步修补。


快速开始
--------
1. 解压本压缩包到一个文件夹（建议纯英文路径）。

2. 把你的原机 boot.img 放进同一文件夹（目录里只有一个 .img 时会自动识别）。

3. （可选）如果你想直接集成 Root，把官方下载的 Magisk.apk 和/或 APatch.apk
   也放进这个文件夹（可以同时放多个，工具会列出菜单供你选择）。

4. 运行工具：
   - Linux / macOS / Termux:
       chmod +x patch.sh
       ./patch.sh
   - Windows:
       双击 patch.bat

5. 根据终端提示选择模式（仅替换内核 / Magisk / APatch）。
   若选 APatch，工具会按官方规范提示输入并二次确认 SuperKey（8~63 位，须含字母+数字）。

6. 刷入生成的成品镜像（以输出提示的文件名为准）：
       adb reboot bootloader
       fastboot flash boot boot-patched.img
       fastboot reboot

   （注：OnePlus 8 刷入 boot 分区，没有 init_boot 分区。）


回滚方法
--------
务必保留原厂 boot.img（工具也会自动备份到 backup/ 目录）：
       fastboot flash boot boot.img


命令行高级用法
--------------
  python3 boot_patch.py --inspect boot.img                  # 深度体检 boot.img
  python3 boot_patch.py --verify boot-patched.img           # 校验内核段与镜像完整性
  python3 boot_patch.py --root none                         # 非交互：仅替换内核
  python3 boot_patch.py --root magisk --apk Magisk.apk      # 非交互：Magisk 官方修补
  python3 boot_patch.py --root apatch --apk APatch.apk --superkey <KEY>
  python3 boot_patch.py --dtb dtb.img                       # 同时替换 v2 boot 的 dtb
  python3 boot_patch.py --adb                               # 宿主不兼容时自动启用 ADB 机端官方修补
  python3 boot_patch.py --no-backup                         # 跳过自动备份


包内文件清单
------------
  kernel          编译好的内核镜像（Image.gz-dtb / Image.gz / Image）
  boot_patch.py   HotSPatch2 v2.0 核心程序（纯 Python 3 标准库）
  patch.sh        Linux / macOS / Termux 启动脚本
  patch.bat       Windows 启动脚本
  README.txt      本使用说明
  LICENSE         HHG 自由软件协议 v1.0（签署人: HHG）
========================================================================
