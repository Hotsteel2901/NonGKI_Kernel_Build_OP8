# Kali NetHunter 统一辅助模块（OnePlus 8 NonGKI 4.19）

当工作流输入 `nethunter=true` 时，自动随内核产物打包 **`NetHunter-Module-*.zip`**（并自动附加至 GitHub Release）。

## 包含内容

- **ARM64 工具链**：`busybox_nh-1.38.0`、`hid-keyboard`、`screenres`
- **183 个外置硬件固件**：覆盖 `rtw88`、`rtlwifi`、`rtl_bt`、`ath9k_htc`、`ath10k`、`mt7601u`、`rt2870`/`rt3070`（已修复 10B 残桩）、`brcm`、`zd1211`、`hackrf` 等；安装时同步部署至 `/data/local/nhsystem/firmware` 与 overlay，配合内核 `fw_path[]` 补丁在只读 EROFS `/vendor` 下直接生效
- **Metamodule & 全局 Mount NS 兼容**：在 `customize.sh` 安装期直接固化软链（ZIP 零软链，适配 `meta-overlayfs` / `HybridMount` / `NoMount` / `mountify`）；`bootkali-wrapper` 自动 `nsenter -t 1 -m` 切入 PID 1 全局挂载命名空间
- **OnePlus 8 专用 CLI 与 SELinux 放行规则**：`nh-wlan-mon`（QCA6390 监控模式与信道调谐）、`nh-usb-gadget`（`a600000.dwc3` HID/RNDIS/CD-ROM）、`nh-bt-arsenal`（蓝牙武器库）、`nh-ksu-check`（管理器 Action 一键自检）

## 使用方法

1. 刷入开启 `nethunter=true` 编译产出的内核包并重启。
2. 在 BakaSU / FinaSU / SukiSU Nova / KernelSU / Magisk / APatch 管理器中刷入 `NetHunter-Module-*.zip` 并重启。
3. 授予 NetHunter 与 NetHunter Terminal Root 权限，并在 KSU 管理器中对其关闭 **Umount Modules**。
4. 点击管理器模块页 **Action** 按钮（或运行 `su -c nh-ksu-check`）核验内核与硬件能力。
