#!/system/bin/sh
# Shared NonGKI 4.19 ZRAM helper library for service.sh and action.sh.
# Pure POSIX sh (Android mksh / busybox ash compatible):
#   - No awk dependency
#   - No 32-bit shell integer overflow on >= 2GB byte values (all math in KB)
#   - Atomic lockdir + kernel draining detection (SwapTotal < size && SwapFree == 0)
#   - Strict swapoff & initstate==0 verification before comp_algorithm / disksize / mkswap
#   - Never writes invalid `0` to /sys/block/zram0/disksize (-EINVAL on Linux 4.19)

ZRAM_SYS="${ZRAM_SYS:-/sys/block/zram0}"
ZRAM_DEV="${ZRAM_DEV:-/dev/block/zram0}"
PROC_SWAPS="${PROC_SWAPS:-/proc/swaps}"
PROC_MEMINFO="${PROC_MEMINFO:-/proc/meminfo}"
ZRAM_LOG="${ZRAM_LOG:-/data/adb/zram_module.log}"
ZRAM_LOCK_DIR="${ZRAM_LOCK_DIR:-/data/adb/.zram_module.lock}"
ZRAM_TAG="${ZRAM_TAG:-zram_module}"
ZRAM_UI_ECHO="${ZRAM_UI_ECHO:-0}"
ZRAM_LOCK_HELD=0

zram_log() {
  _msg="$*"
  _ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo '0000-00-00 00:00:00')"
  printf '%s [%s] %s\n' "$_ts" "$ZRAM_TAG" "$_msg" >> "$ZRAM_LOG" 2>/dev/null || true
  if [ "$ZRAM_UI_ECHO" = "1" ]; then
    printf '%s\n' "$_msg"
  fi
}

# Trim leading/trailing whitespace (spaces & tabs) and optional matching quotes.
zram_trim() {
  _v="$1"
  while :; do
    case "$_v" in
      ' '*|'	'*) _v="${_v#?}" ;;
      *) break ;;
    esac
  done
  while :; do
    case "$_v" in
      *' '|*'	') _v="${_v%?}" ;;
      *) break ;;
    esac
  done
  case "$_v" in
    \"*\")
      _v="${_v#\"}"
      _v="${_v%\"}"
      ;;
    \'*\')
      _v="${_v#\'}"
      _v="${_v%\'}"
      ;;
  esac
  printf '%s' "$_v"
}

# Safely parse config.prop without sourcing arbitrary shell syntax or breaking on CRLF.
zram_load_config() {
  _cfg="$1"
  ZRAM_ALGO=""
  ZRAM_SIZE=""
  ZRAM_PRIORITY=""
  ZRAM_FORCE_RELOAD="0"

  if [ ! -f "$_cfg" ]; then
    return 1
  fi

  while IFS= read -r _raw || [ -n "$_raw" ]; do
    _line="$(printf '%s' "$_raw" | tr -d '\r')"
    # Strip comments
    _line="${_line%%#*}"
    _line="$(zram_trim "$_line")"
    [ -n "$_line" ] || continue
    case "$_line" in
      *=*)
        _k="$(zram_trim "${_line%%=*}")"
        _v="$(zram_trim "${_line#*=}")"
        case "$_k" in
          ZRAM_ALGO) ZRAM_ALGO="$_v" ;;
          ZRAM_SIZE) ZRAM_SIZE="$_v" ;;
          ZRAM_PRIORITY) ZRAM_PRIORITY="$_v" ;;
          ZRAM_FORCE_RELOAD) ZRAM_FORCE_RELOAD="$_v" ;;
        esac
        ;;
    esac
  done < "$_cfg"
  return 0
}

# Exact decimal division by 1024 safe in 32-bit Android mksh for arbitrary byte counts.
zram_bytes_to_kb() {
  _s="$1"
  case "$_s" in
    ''|*[!0-9]*)
      printf '0'
      return 1
      ;;
  esac
  _q=""
  _r=0
  while [ -n "$_s" ]; do
    _d="${_s%"${_s#?}"}"
    _s="${_s#?}"
    _r=$((_r * 10 + _d))
    _qd=$((_r / 1024))
    _r=$((_r % 1024))
    if [ -n "$_q" ] || [ "$_qd" -gt 0 ]; then
      _q="${_q}${_qd}"
    fi
  done
  printf '%s' "${_q:-0}"
  return 0
}

# Parse ZRAM_SIZE (bytes or K/M/G suffix) into:
#   TARGET_KB            - integer KB aligned up to 4 KB page boundary (32-bit safe up to 1 TB)
#   TARGET_DISKSIZE_ARG  - string passed directly to /sys/block/zram0/disksize (memparse)
zram_parse_size() {
  _raw="$1"
  TARGET_KB=0
  TARGET_DISKSIZE_ARG=""

  case "$_raw" in
    *[gG])
      _num="${_raw%[gG]}"
      case "$_num" in ''|*[!0-9]*) return 1 ;; esac
      while [ "${#_num}" -gt 1 ] && [ "${_num#0}" != "$_num" ]; do _num="${_num#0}"; done
      if [ "$_num" -le 0 ] 2>/dev/null || [ "$_num" -gt 1024 ] 2>/dev/null; then
        return 1
      fi
      TARGET_KB=$((_num * 1048576))
      TARGET_DISKSIZE_ARG="${_num}G"
      ;;
    *[mM])
      _num="${_raw%[mM]}"
      case "$_num" in ''|*[!0-9]*) return 1 ;; esac
      while [ "${#_num}" -gt 1 ] && [ "${_num#0}" != "$_num" ]; do _num="${_num#0}"; done
      if [ "$_num" -le 0 ] 2>/dev/null || [ "$_num" -gt 1048576 ] 2>/dev/null; then
        return 1
      fi
      TARGET_KB=$((_num * 1024))
      TARGET_DISKSIZE_ARG="${_num}M"
      ;;
    *[kK])
      _num="${_raw%[kK]}"
      case "$_num" in ''|*[!0-9]*) return 1 ;; esac
      while [ "${#_num}" -gt 1 ] && [ "${_num#0}" != "$_num" ]; do _num="${_num#0}"; done
      if [ "$_num" -le 0 ] 2>/dev/null; then
        return 1
      fi
      TARGET_KB=$((((_num + 3) / 4) * 4))
      TARGET_DISKSIZE_ARG="${_num}K"
      ;;
    *)
      case "$_raw" in ''|*[!0-9]*) return 1 ;; esac
      _num="$_raw"
      while [ "${#_num}" -gt 1 ] && [ "${_num#0}" != "$_num" ]; do _num="${_num#0}"; done
      if [ "$_num" = "0" ]; then
        return 1
      fi
      _kb="$(zram_bytes_to_kb "$_num")" || return 1
      if [ "$_kb" -le 0 ] 2>/dev/null; then
        return 1
      fi
      TARGET_KB=$((((_kb + 3) / 4) * 4))
      TARGET_DISKSIZE_ARG="$_num"
      ;;
  esac
  return 0
}

zram_is_valid_int() {
  case "$1" in
    ''|-|*[!0-9-]*) return 1 ;;
    -*-*) return 1 ;;
    ?*-*) return 1 ;;
    *) return 0 ;;
  esac
}

zram_read_swaps() {
  SWAP_ACTIVE=0
  SWAP_DEV="$ZRAM_DEV"
  SWAP_SIZE_KB=0
  SWAP_USED_KB=0
  SWAP_PRIO=""

  [ -r "$PROC_SWAPS" ] || return 0
  while read -r _dev _type _size _used _prio _rest; do
    case "$_dev" in
      */zram0|zram0)
        SWAP_ACTIVE=1
        SWAP_DEV="$_dev"
        case "$_size" in ''|*[!0-9]*) SWAP_SIZE_KB=0 ;; *) SWAP_SIZE_KB="$_size" ;; esac
        case "$_used" in ''|*[!0-9]*) SWAP_USED_KB=0 ;; *) SWAP_USED_KB="$_used" ;; esac
        if zram_is_valid_int "$_prio"; then
          SWAP_PRIO="$_prio"
        fi
        break
        ;;
    esac
  done < "$PROC_SWAPS"
}

zram_read_meminfo() {
  MEM_TOTAL_KB=0
  MEM_AVAIL_KB=0
  SWAP_TOTAL_KB=0
  SWAP_FREE_KB=0

  [ -r "$PROC_MEMINFO" ] || return 0
  while read -r _k _v _u; do
    case "$_k" in
      MemTotal:) MEM_TOTAL_KB="$_v" ;;
      MemAvailable:) MEM_AVAIL_KB="$_v" ;;
      SwapTotal:) SWAP_TOTAL_KB="$_v" ;;
      SwapFree:) SWAP_FREE_KB="$_v" ;;
    esac
  done < "$PROC_MEMINFO"
}

zram_read_sysfs() {
  AVAIL_ALGOS="$(cat "$ZRAM_SYS/comp_algorithm" 2>/dev/null || true)"
  CUR_ALGO=""
  for _tok in $AVAIL_ALGOS; do
    case "$_tok" in
      \[*\])
        CUR_ALGO="${_tok#\[}"
        CUR_ALGO="${CUR_ALGO%\]}"
        break
        ;;
    esac
  done
  CUR_DISKSIZE="$(cat "$ZRAM_SYS/disksize" 2>/dev/null || echo 0)"
  CUR_SIZE_KB="$(zram_bytes_to_kb "$CUR_DISKSIZE" 2>/dev/null || echo 0)"
  CUR_INITSTATE="$(cat "$ZRAM_SYS/initstate" 2>/dev/null || echo 0)"
}

zram_algo_supported() {
  _want="$1"
  for _tok in $AVAIL_ALGOS; do
    _clean="${_tok#\[}"
    _clean="${_clean%\]}"
    if [ "$_clean" = "$_want" ]; then
      return 0
    fi
  done
  return 1
}

# Detect if a swapoff is already running on zram0:
# 1) Kernel Linux 4.19 si_swapinfo() signature when SWP_WRITEOK is cleared:
#    zram0 is still listed in /proc/swaps, SwapFree == 0, and SwapTotal < zram0 Size.
# 2) An active `swapoff` process is present in the process table.
zram_is_draining() {
  if [ "$SWAP_ACTIVE" -eq 1 ] && [ "$SWAP_SIZE_KB" -gt 0 ] && \
     [ "$SWAP_FREE_KB" -eq 0 ] && [ "$SWAP_TOTAL_KB" -lt "$SWAP_SIZE_KB" ]; then
    return 0
  fi
  if command -v pidof >/dev/null 2>&1; then
    if pidof swapoff >/dev/null 2>&1; then
      return 0
    fi
  fi
  return 1
}

zram_acquire_lock() {
  if mkdir "$ZRAM_LOCK_DIR" 2>/dev/null; then
    printf '%s\n' "$$" > "$ZRAM_LOCK_DIR/pid" 2>/dev/null || true
    ZRAM_LOCK_HELD=1
    return 0
  fi
  _old_pid="$(cat "$ZRAM_LOCK_DIR/pid" 2>/dev/null || true)"
  case "$_old_pid" in
    ''|*[!0-9]*)
      rm -rf "$ZRAM_LOCK_DIR" 2>/dev/null || true
      ;;
    *)
      if kill -0 "$_old_pid" 2>/dev/null; then
        ZRAM_LOCK_OWNER="$_old_pid"
        return 1
      fi
      rm -rf "$ZRAM_LOCK_DIR" 2>/dev/null || true
      ;;
  esac
  if mkdir "$ZRAM_LOCK_DIR" 2>/dev/null; then
    printf '%s\n' "$$" > "$ZRAM_LOCK_DIR/pid" 2>/dev/null || true
    ZRAM_LOCK_HELD=1
    return 0
  fi
  ZRAM_LOCK_OWNER="unknown"
  return 1
}

zram_release_lock() {
  if [ "$ZRAM_LOCK_HELD" = "1" ]; then
    rm -rf "$ZRAM_LOCK_DIR" 2>/dev/null || true
    ZRAM_LOCK_HELD=0
  fi
}

zram_format_mm_stat() {
  MM_STAT_SUMMARY=""
  [ -r "$ZRAM_SYS/mm_stat" ] || return 0
  read -r _orig _compr _mem _rest < "$ZRAM_SYS/mm_stat" 2>/dev/null || return 0
  _orig_kb="$(zram_bytes_to_kb "$_orig" 2>/dev/null || echo 0)"
  _compr_kb="$(zram_bytes_to_kb "$_compr" 2>/dev/null || echo 0)"
  _mem_kb="$(zram_bytes_to_kb "$_mem" 2>/dev/null || echo 0)"
  if [ "$_orig_kb" -gt 0 ]; then
    if [ "$_orig_kb" -ge 1048576 ]; then
      _c_s=$((_compr_kb / 64))
      _o_s=$((_orig_kb / 64))
      [ "$_o_s" -gt 0 ] || _o_s=1
      _ratio_x10=$(( (_c_s * 1000) / _o_s ))
    else
      _ratio_x10=$(( (_compr_kb * 1000) / _orig_kb ))
    fi
    _r_int=$((_ratio_x10 / 10))
    _r_dec=$((_ratio_x10 % 10))
    MM_STAT_SUMMARY="orig=$((_orig_kb / 1024))MB compr=$((_compr_kb / 1024))MB mem=$((_mem_kb / 1024))MB ratio=${_r_int}.${_r_dec}%"
  else
    MM_STAT_SUMMARY="orig=0MB compr=0MB mem=0MB"
  fi
}

zram_swapon_dev() {
  _dev="$1"
  _prio="$2"
  _out=""
  if [ -n "$_prio" ] && [ "$_prio" != "auto" ] && zram_is_valid_int "$_prio"; then
    _out="$(swapon -p "$_prio" "$_dev" 2>&1)"
    _rc=$?
    if [ "$_rc" -eq 0 ]; then
      return 0
    fi
    zram_log "[!] swapon -p $_prio $_dev 失败 (rc=$_rc): ${_out:-unknown}; 尝试无优先级回退"
  fi
  _out="$(swapon "$_dev" 2>&1)"
  _rc=$?
  if [ "$_rc" -ne 0 ]; then
    zram_log "[-] swapon $_dev 失败 (rc=$_rc): ${_out:-unknown}"
    return "$_rc"
  fi
  return 0
}

# Reset zram0 and verify initstate transitions to 0 (retries for transient EBUSY after swapoff).
zram_reset_device() {
  _attempt=1
  _last_err=""
  while [ "$_attempt" -le 10 ]; do
    _state="$(cat "$ZRAM_SYS/initstate" 2>/dev/null || echo 1)"
    if [ "$_state" = "0" ]; then
      return 0
    fi
    _last_err="$( (echo 1 > "$ZRAM_SYS/reset") 2>&1 )"
    _state="$(cat "$ZRAM_SYS/initstate" 2>/dev/null || echo 1)"
    if [ "$_state" = "0" ]; then
      return 0
    fi
    sleep 1
    _attempt=$((_attempt + 1))
  done
  zram_log "[-] 无法重置 zram0（10 次重试后 initstate 仍为 ${_state:-?}）: ${_last_err:-Device or resource busy}"
  return 1
}

# Full safe apply workflow shared by service.sh ("service") and action.sh ("action").
zram_apply_config() {
  _mode="$1"
  _cfg="$2"

  if ! zram_load_config "$_cfg"; then
    zram_log "[-] 未找到 config.prop: $_cfg"
    return 1
  fi

  if [ -z "$ZRAM_ALGO" ] || [ -z "$ZRAM_SIZE" ]; then
    zram_log "[-] ZRAM_ALGO 或 ZRAM_SIZE 未设置"
    return 1
  fi

  if ! zram_parse_size "$ZRAM_SIZE"; then
    zram_log "[-] 无效的 ZRAM_SIZE: '$ZRAM_SIZE'"
    return 1
  fi

  if [ -n "$ZRAM_PRIORITY" ] && [ "$ZRAM_PRIORITY" != "auto" ]; then
    if ! zram_is_valid_int "$ZRAM_PRIORITY"; then
      zram_log "[!] 忽略无效的 ZRAM_PRIORITY='$ZRAM_PRIORITY'"
      ZRAM_PRIORITY=""
    fi
  fi

  if [ ! -e "$ZRAM_SYS" ] || [ ! -e "$ZRAM_DEV" ]; then
    zram_log "[-] 未检测到 $ZRAM_SYS 或 $ZRAM_DEV"
    return 1
  fi

  if ! zram_acquire_lock; then
    zram_log "[!] 已有另一个 ZRAM 配置任务正在运行 (PID=${ZRAM_LOCK_OWNER:-?})，请等待其完成后再试"
    return 1
  fi
  trap 'zram_release_lock' EXIT INT TERM HUP

  _zram_apply_config_locked "$_mode" "$_cfg"
  _apply_rc=$?
  zram_release_lock
  return "$_apply_rc"
}

_zram_apply_config_locked() {
  _mode="$1"
  _cfg="$2"

  zram_read_sysfs
  zram_read_swaps
  zram_read_meminfo
  zram_format_mm_stat

  zram_log "[i] 当前状态: algo=${CUR_ALGO:-?} ($AVAIL_ALGOS) size=$((CUR_SIZE_KB / 1024))MB(${CUR_DISKSIZE}B) active=$SWAP_ACTIVE prio=${SWAP_PRIO:-none}"
  if [ -n "$MM_STAT_SUMMARY" ]; then
    zram_log "[i] 内存与压缩: SwapTotal=$((SWAP_TOTAL_KB / 1024))MB(${SWAP_TOTAL_KB}kB) SwapFree=$((SWAP_FREE_KB / 1024))MB(${SWAP_FREE_KB}kB) | $MM_STAT_SUMMARY"
  fi

  if ! zram_algo_supported "$ZRAM_ALGO"; then
    zram_log "[-] 内核不支持算法 '$ZRAM_ALGO'（支持: $AVAIL_ALGOS），保持现有 ZRAM 状态不变"
    return 1
  fi

  if zram_is_draining; then
    zram_log "[!] 检测到后台已有 swapoff 正在回收 zram0（SwapTotal=${SWAP_TOTAL_KB}kB, SwapFree=${SWAP_FREE_KB}kB, zram0=${SWAP_SIZE_KB}kB）"
    zram_log "[i] Linux 4.19 回收大量已用 ZRAM 可能需要数分钟，请等待回收完成后再操作，或直接重启手机生效"
    return 1
  fi

  # Skip unnecessary swapoff if zram0 is already active with matching algorithm & size
  if [ "$SWAP_ACTIVE" -eq 1 ] && [ "$CUR_ALGO" = "$ZRAM_ALGO" ] && \
     [ "$CUR_SIZE_KB" -eq "$TARGET_KB" ] && [ "$ZRAM_FORCE_RELOAD" != "1" ]; then
    zram_log "[+] 当前 zram0 已处于目标配置 (algo=[$CUR_ALGO], size=$((CUR_SIZE_KB / 1024))MB)，无需停用重建"
    if [ "$_mode" = "action" ]; then
      zram_log "[i] 如需切换算法或容量，请先修改 $_cfg 后再次执行，或重启生效"
    fi
    return 0
  fi

  WAS_ACTIVE="$SWAP_ACTIVE"
  PREV_SWAP_DEV="$SWAP_DEV"
  PREV_PRIO="$SWAP_PRIO"
  PREV_DISKSIZE="$CUR_DISKSIZE"
  PREV_ALGO="$CUR_ALGO"

  if [ "$WAS_ACTIVE" -eq 1 ]; then
    _used_mb=$((SWAP_USED_KB / 1024))
    _avail_mb=$((MEM_AVAIL_KB / 1024))

    # In interactive action mode, guard against OOM/hang when swapped data exceeds available RAM
    if [ "$_mode" = "action" ] && [ "$SWAP_USED_KB" -gt 0 ] && [ "$MEM_AVAIL_KB" -gt 0 ]; then
      if [ $((SWAP_USED_KB + 131072)) -gt "$MEM_AVAIL_KB" ]; then
        zram_log "[-] 当前 ZRAM 已用 ${_used_mb}MB，接近或超过可用物理内存 ${_avail_mb}MB，在线停用风险过高"
        zram_log "[i] 请先清理后台释放内存，或直接重启手机让开机脚本安全应用新配置"
        return 1
      fi
    fi

    if [ "$SWAP_USED_KB" -gt 65536 ]; then
      zram_log "[!] 当前 ZRAM 已用 ${_used_mb}MB，Linux 4.19 停用 swap 需迁回物理内存，可能耗时数十秒至数分钟，请勿关闭或重复点击..."
    fi

    zram_log "[i] 停用当前 swap: $PREV_SWAP_DEV (已用 ${_used_mb}MB)..."
    _out="$(swapoff "$PREV_SWAP_DEV" 2>&1)"
    _rc=$?
    if [ "$_rc" -ne 0 ]; then
      zram_log "[-] swapoff $PREV_SWAP_DEV 失败 (rc=$_rc): ${_out:-unknown}"
      zram_log "[-] 已中止重置，未破坏当前 swap 状态"
      return 1
    fi

    # Verify zram0 is actually removed from /proc/swaps before reset/mkswap
    _w=0
    while [ "$_w" -lt 3 ]; do
      zram_read_swaps
      if [ "$SWAP_ACTIVE" -eq 0 ]; then
        break
      fi
      sleep 1
      _w=$((_w + 1))
    done
    if [ "$SWAP_ACTIVE" -ne 0 ]; then
      zram_log "[-] swapoff 返回成功但 $PREV_SWAP_DEV 仍在 $PROC_SWAPS 中，已中止以防破坏 swap"
      return 1
    fi
  fi

  zram_log "[i] 重置并应用: algo=$ZRAM_ALGO size=$((TARGET_KB / 1024))MB ($TARGET_DISKSIZE_ARG)"
  if ! zram_reset_device; then
    if [ "$WAS_ACTIVE" -eq 1 ]; then
      zram_log "[!] 尝试恢复原有 swap ($PREV_SWAP_DEV)..."
      zram_swapon_dev "$PREV_SWAP_DEV" "$PREV_PRIO" || true
    fi
    return 1
  fi

  # Linux 4.19: initstate is guaranteed 0 here; do NOT write 0 to disksize (-EINVAL).
  _out="$( (echo "$ZRAM_ALGO" > "$ZRAM_SYS/comp_algorithm") 2>&1 )"
  _rc=$?
  if [ "$_rc" -ne 0 ]; then
    zram_log "[!] 设置算法 '$ZRAM_ALGO' 失败 (rc=$_rc): ${_out:-unknown}，回退到 lz4"
    _fb_out="$( (echo lz4 > "$ZRAM_SYS/comp_algorithm") 2>&1 )" || \
      zram_log "[!] 回退 lz4 也失败: ${_fb_out:-unknown}"
  fi

  _out="$( (echo "$TARGET_DISKSIZE_ARG" > "$ZRAM_SYS/disksize") 2>&1 )"
  _rc=$?
  if [ "$_rc" -ne 0 ]; then
    zram_log "[-] 设置 disksize='$TARGET_DISKSIZE_ARG' 失败 (rc=$_rc): ${_out:-unknown}"
    if [ -n "$PREV_DISKSIZE" ] && [ "$PREV_DISKSIZE" != "0" ]; then
      zram_log "[!] 尝试恢复原有容量 ${PREV_DISKSIZE}B..."
      [ -n "$PREV_ALGO" ] && echo "$PREV_ALGO" > "$ZRAM_SYS/comp_algorithm" 2>/dev/null || true
      if echo "$PREV_DISKSIZE" > "$ZRAM_SYS/disksize" 2>/dev/null; then
        mkswap "$ZRAM_DEV" >> "$ZRAM_LOG" 2>&1 || true
        zram_swapon_dev "$ZRAM_DEV" "$PREV_PRIO" || true
      fi
    fi
    return 1
  fi

  _out="$(mkswap "$ZRAM_DEV" 2>&1)"
  _rc=$?
  if [ -n "$_out" ]; then
    zram_log "[i] mkswap: $_out"
  fi
  if [ "$_rc" -ne 0 ]; then
    zram_log "[-] mkswap $ZRAM_DEV 失败 (rc=$_rc)"
    return 1
  fi

  _eff_prio=""
  if [ -n "$ZRAM_PRIORITY" ] && [ "$ZRAM_PRIORITY" != "auto" ]; then
    _eff_prio="$ZRAM_PRIORITY"
  elif [ -n "$PREV_PRIO" ] && [ "$PREV_PRIO" -ge 0 ] 2>/dev/null; then
    _eff_prio="$PREV_PRIO"
  fi

  if ! zram_swapon_dev "$ZRAM_DEV" "$_eff_prio"; then
    return 1
  fi

  zram_read_sysfs
  zram_read_swaps
  zram_read_meminfo
  if [ "$SWAP_ACTIVE" -ne 1 ]; then
    zram_log "[-] swapon 后 $ZRAM_DEV 未出现在 $PROC_SWAPS 中"
    return 1
  fi

  zram_log "[+] 配置生效: algo=[$CUR_ALGO] size=$((CUR_SIZE_KB / 1024))MB(${CUR_DISKSIZE}B) prio=${SWAP_PRIO:-none} SwapTotal=$((SWAP_TOTAL_KB / 1024))MB"
  return 0
}
