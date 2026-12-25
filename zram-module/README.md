# ZRAM 辅助模块（NonGKI 4.19 适配版）

本目录是随构建产物一起打包的 **`ZRAM-Module-*.zip`** 模板，参考自
[Numbersf/Action-Build](https://github.com/Numbersf/Action-Build) 的 `ZRAM.zip`，
并针对 **OnePlus 8 (SM8250 / Linux 4.19 NonGKI 内置 `CONFIG_ZRAM=y`)** 做了适配。

## 与 GKI `ZRAM.zip` 的关键差异

| 项目 | GKI (`Numbersf/Action-Build`) | NonGKI 4.19（本项目） |
|---|---|---|
| ZRAM 形态 | 外置 `zram.ko`（需 `rmmod` + `insmod`） | 内置 `CONFIG_ZRAM=y`（无需也不尝试 `rmmod`） |
| 支持算法 | 含 `lzo-rle`、`zstdn` | `lz4` / `lz4hc` / `lz4k` / `lz4kd` / `lz4k_oplus` / `zstd` / `842` / `deflate` / `lzo`（4.19 无 `lzo-rle` 与 `zstdn`） |
| 安全校验 | 直接 `swapoff` / `mkswap` | 共享 `zram_common.sh`：先校验算法、检测并发锁与后台 draining 状态（`SwapTotal < zram0 && SwapFree == 0`）、配置一致时跳过无效 `swapoff`、校验 `initstate == 0` 后再改算法与 `mkswap`，不再写无效 `disksize=0` |
| 日志 | 无独立日志 | `/data/adb/zram_module.log`（`action.sh` 同步输出至管理器界面并捕获 stderr） |

## 使用方法

1. 在 KernelSU / BakaSU / SukiSU / Magisk / APatch 管理器中刷入构建产物里的 `ZRAM-Module-*.zip`。
2. 如需修改算法或容量，编辑 `/data/adb/modules/ZRAM-Module/config.prop`：
   ```sh
   ZRAM_ALGO=lz4kd
   ZRAM_SIZE=8G          # 支持纯字节数或 G/M/K 后缀（32 位 mksh 无溢出）
   ZRAM_PRIORITY=32758   # 默认 32758（与 QCOM/LineageOS 一致），留空或 auto 使用系统默认
   ```
3. 重启生效，或在管理器模块页点击 **Action（操作）** 按钮查看状态/热重载（执行 `action.sh`）。
   > **提示**：Linux 4.19 `try_to_unuse()` 为按页遍历进程表的 O(pages × mms) 实现，若 ZRAM 已占用大量内存（如 1GB+），在线 `swapoff` 可能需要数分钟；配置未变更时点击 Action 会直接显示当前状态并跳过停用，若需切换大占用 ZRAM 建议修改 `config.prop` 后**重启生效**。

## 排查

```sh
cat /data/adb/zram_module.log
cat /sys/block/zram0/comp_algorithm
cat /sys/block/zram0/disksize
cat /sys/block/zram0/mm_stat
cat /proc/swaps
grep -E 'SwapTotal|SwapFree|MemAvailable' /proc/meminfo
```
