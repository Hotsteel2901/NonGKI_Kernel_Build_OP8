# ZRAM 辅助模块（NonGKI 4.19 适配版）

本目录是随构建产物一起打包的 **`ZRAM-Module-*.zip`** 模板，参考自
[Numbersf/Action-Build](https://github.com/Numbersf/Action-Build) 的 `ZRAM.zip`，
并针对 **OnePlus 8 (SM8250 / Linux 4.19 NonGKI 内置 `CONFIG_ZRAM=y`)** 做了适配。

## 与 GKI `ZRAM.zip` 的关键差异

| 项目 | GKI (`Numbersf/Action-Build`) | NonGKI 4.19（本项目） |
|---|---|---|
| ZRAM 形态 | 外置 `zram.ko`（需 `rmmod` + `insmod`） | 内置 `CONFIG_ZRAM=y`（无需也不尝试 `rmmod`） |
| 支持算法 | 含 `lzo-rle`、`zstdn` | `lz4` / `lz4hc` / `lz4k` / `lz4kd` / `lz4k_oplus` / `zstd` / `842` / `deflate` / `lzo`（4.19 无 `lzo-rle` 与 `zstdn`） |
| 安全校验 | 直接 `swapoff` | 先校验目标算法存在于 `/sys/block/zram0/comp_algorithm`，不支持则不动现有 swap；写入失败自动回退 `lz4` |
| 日志 | 无独立日志 | `/data/adb/zram_module.log` |

## 使用方法

1. 在 KernelSU / BakaSU / SukiSU / Magisk / APatch 管理器中刷入构建产物里的 `ZRAM-Module-*.zip`。
2. 如需修改算法或容量，编辑 `/data/adb/modules/ZRAM-Module/config.prop`：
   ```sh
   ZRAM_ALGO=lz4kd
   ZRAM_SIZE=8G          # 支持纯字节数或 G/M 后缀
   ZRAM_PRIORITY=        # 可选 swapon -p 优先级
   ```
3. 重启生效，或在管理器模块页点击 **Action（操作）** 按钮热重载（执行 `action.sh`）。

## 排查

```sh
cat /data/adb/zram_module.log
cat /sys/block/zram0/comp_algorithm
cat /sys/block/zram0/disksize
cat /proc/swaps
```
