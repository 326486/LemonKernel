#!/system/bin/sh
# ============================================================
# LemonKernel .ko 开机装载 v1.0 · 20261120 · 小柠檬本体
# ------------------------------------------------------------
# 铁律：开机期只 fork 后台 worker，立即退出，绝不前台等待
# 职责（后台）：
#   1) lemon_shizuku.ko 惰性装载 + 白名单 10444→2000 + enable
#   2) lemon_protect.ko 观测模式 arm 到 8790 内核监听者
#      （只保持 lp_dry=1 观测；enable 拦截由人工决策，防挡监督者自愈）
# 幂等：已加载/已对齐则跳过；pid 变化自动 rearm
# ============================================================
D=/data/adb/lemon_kernel
LOG=$D/logs/ko_boot.log
SHZ=$D/lemonlib/shizuku_ko.sh
CTL=$D/lemonprotect/lemon_protect_ctl.sh

( 
  ts(){ date "+%F %T"; }
  echo "[$(ts)] ko_boot worker start" >> "$LOG"

  # ---- 1) shizuku ----
  if ! grep -q "^lemon_shizuku " /proc/modules 2>/dev/null; then
    sh "$SHZ" load 10444 2000 >> "$LOG" 2>&1
    sh "$SHZ" enable 1 >> "$LOG" 2>&1
  else
    echo "[$(ts)] shizuku 已在载，跳过" >> "$LOG"
  fi

  # ---- 2) protect（等 8790 内核就位，最长 300s） ----
  i=0; PID=""
  while [ "$i" -lt 150 ]; do
    PID=$(ss -lntp 2>/dev/null | grep ":8790 " | grep -oE "pid=[0-9]+" | head -1 | cut -d= -f2)
    [ -n "$PID" ] && [ -d "/proc/$PID" ] && break
    sleep 2; i=$((i+1))
  done
  if [ -z "$PID" ]; then
    echo "[$(ts)] warn: 300s 内未见 8790 监听者，protect 未 arm" >> "$LOG"
    exit 0
  fi
  if [ -d /sys/module/lemon_protect ]; then
    CUR=$(cat /sys/module/lemon_protect/parameters/lp_pids 2>/dev/null)
    if [ "$CUR" = "$PID" ]; then
      echo "[$(ts)] protect 已对齐 pid=$PID，跳过" >> "$LOG"
    else
      sh "$CTL" rearm "$PID" >> "$LOG" 2>&1
      echo "[$(ts)] protect rearm pid=$CUR -> $PID" >> "$LOG"
    fi
  else
    sh "$CTL" arm "$PID" >> "$LOG" 2>&1
  fi
  echo "[$(ts)] ko_boot worker done (protect=观测模式)" >> "$LOG"
) &

exit 0
