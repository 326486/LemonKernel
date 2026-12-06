#!/system/bin/sh
# ============================================================
#  LemonKernel（8790 Java 卫星）守护 v2.1 · 20260927 · 小柠檬本体
# ------------------------------------------------------------
#  v2.1 修正（对照历史检测结果）：
#   BUG-D run.sh 是前台阻塞进程（wait $KP），guard 用 nohup run.sh & 丢后台
#         → run.sh 一直占着不返回 → guard 等不到 8790 监听 → 超时 → 误熔断
#         → 修法：start_once 改为「前台跑 run.sh（timeout 包住）」，
#                 run.sh 自己拉起 kernel 后 wait，guard 只需看端口
#   BUG-E guard.log 935 行没自截断（原截断只看字节数，且 run.sh 自己的日志也在写）
#         → 修法：按行数截断（>500 行时 tail -200 重写），与字节数双保险
# ------------------------------------------------------------
#  子命令：daemon | once | status | stop | reset
# ============================================================

export PATH=/data/adb/magisk:/system/bin:/system/xbin:/apex/com.android.art/bin:$PATH

K=/data/adb/lemon_kernel
RUN=$K/run.sh
LOG=$K/logs/guard.log
LOCK=$K/logs/.guard.lock
PIDF=$K/logs/guard.pid
PAUSE=$K/.paused
CIRCUIT=$K/.circuit_open

PORT=8790
SETTLE=120
INTERVAL=30
MAXFAIL=4
WINMAX=5
LOGMAX=262144
LOGMAXLINES=500

log() {
  mkdir -p "$K/logs" 2>/dev/null
  if [ -f "$LOG" ]; then
    Z=$(wc -c <"$LOG" 2>/dev/null); case "$Z" in ''|*[!0-9]*) Z=0;; esac
    L=$(wc -l <"$LOG" 2>/dev/null); case "$L" in ''|*[!0-9]*) L=0;; esac
    if [ "$Z" -gt "$LOGMAX" ] || [ "$L" -gt "$LOGMAXLINES" ]; then
      tail -n 200 "$LOG" >"$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG"
    fi
  fi
  echo "[$(date '+%F %T')] $*" >>"$LOG"
}

alive() { [ -n "$1" ] && [ -d "/proc/$1" ] && kill -0 "$1" 2>/dev/null; }

hexport() {
  case "$1" in
    8788) echo 2254;;
    8790) echo 2256;;
    *) printf '%04X' "$1" 2>/dev/null || echo 0000;;
  esac
}

port_up() {
  H=$(hexport "$1")
  [ -n "$H" ] || return 1
  grep -Eq ":$H [0-9A-F:]+ 0A" /proc/net/tcp 2>/dev/null && return 0
  grep -Eq ":$H [0-9A-F:]+ 0A" /proc/net/tcp6 2>/dev/null && return 0
  return 1
}

find_kernel() {
  # ★ BUG-M 修法：内核真实签名是 comm=`lemon-kernel-ma`（/proc/comm 限 15 字符，
  #   `lemon-kernel` 被截断），而 cmdline 首 token = `lemon-kernel`。
  #   旧代码用精确匹配 → 找不到已存在的内核 → 反复重拉 + run.sh 反杀。
  for d in /proc/[0-9]*; do
    case "$(cat "$d/comm" 2>/dev/null)" in
      lemon-kernel*) echo "${d#/proc/}"; return 0;;
    esac
    case "$(tr '\0' ' ' <"$d/cmdline" 2>/dev/null)" in
      lemon-kernel*) echo "${d#/proc/}"; return 0;;
    esac
  done
  return 1
}

acquire() {
  ME0=$(basename "$0" 2>/dev/null)
  mkdir -p "$K/logs" 2>/dev/null
  if mkdir "$LOCK" 2>/dev/null; then
    echo $$ >"$LOCK/pid"
    # ★ BUG-T 修法：写入后复核（关死 mkdir→写pid 的 TOCTOU 窗口）
    LP2=$(cat "$LOCK/pid" 2>/dev/null)
    if [ "$LP2" != "$$" ]; then
      log "lock stolen by pid=$LP2 → yield"
      return 1
    fi
    return 0
  fi
  # ★ BUG-T2 修法：锁目录存在但 pid 还没写入（并发 mkdir→写pid 窗口）——短等重读，别抢
  LP=$(cat "$LOCK/pid" 2>/dev/null)
  j=0
  while [ -z "$LP" ] && [ $j -lt 3 ]; do sleep 1; LP=$(cat "$LOCK/pid" 2>/dev/null); j=$((j+1)); done
  # ★ BUG-S 修法：旧写法要求 comm="lemon-kernel-guard"，但守护实际 comm="sh"，
  #   永不匹配 → 每个并发启动者都敢抢活锁（5 并发实测 3 个存活！）。
  #   身份必须看 cmdline 是否含自己的脚本名。
  if alive "$LP"; then
    case "$(cat "/proc/$LP/comm" 2>/dev/null)" in
      sh|sh.static|busybox)
        case "$(tr '\0' ' ' <"/proc/$LP/cmdline" 2>/dev/null)" in
          *lemon_kernel_guard_v2.sh*|*lemon_kernel_guard.sh*|*"$ME0"*) return 1;;
        esac
        ;;
    esac
  fi
  log "stale lock (pid=$LP) → reclaim"
  rm -rf "$LOCK"
  mkdir "$LOCK" 2>/dev/null || return 1
  echo $$ >"$LOCK/pid"
  # ★ BUG-T 修法：同上，写入后复核
  LP2=$(cat "$LOCK/pid" 2>/dev/null)
  if [ "$LP2" != "$$" ]; then
    log "lock stolen by pid=$LP2 → yield"
    return 1
  fi
  return 0
}
release() {
  # ★ BUG-R 修法：只清自己持有的锁（避免误删他人锁）
  LP=$(cat "$LOCK/pid" 2>/dev/null)
  [ "$LP" = "$$" ] && rm -rf "$LOCK"
  return 0
}

wait_ready() {
  I=0
  while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$I" -lt 90 ]; do
    sleep 2; I=$((I+1))
  done
  log "boot_completed → settle ${SETTLE}s"
  I=0
  while [ "$I" -lt "$SETTLE" ]; do
    [ -f "$PAUSE" ] && { log "paused during settle → exit"; exit 0; }
    sleep 5; I=$((I+5))
  done
}

# ★ BUG-J 修法：run.lockdir 跨重启残留 + PID 复用会让 run.sh 永久自囚
#   （现象：kernel.log 反复 `run.sh: locked by pid=N, exit`）
clean_runlock() {
  RL=$K/logs/run.lockdir
  [ -d "$RL" ] || return 0
  LP=$(cat "$RL/pid" 2>/dev/null)
  if [ -z "$LP" ]; then
    rm -rf "$RL"; log "clean run.lockdir (no pid)"
    return 0
  fi
  if ! alive "$LP"; then
    rm -rf "$RL"; log "clean run.lockdir (stale: pid=$LP dead)"
    return 0
  fi
  case "$(tr '\0' ' ' <"/proc/$LP/cmdline" 2>/dev/null)" in
    *run.sh*) log "run.lockdir held by real run.sh pid=$LP → keep"; return 0;;
  esac
  rm -rf "$RL"; log "clean run.lockdir (pid=$LP is NOT run.sh → pid reused)"
  return 0
}

start_once() {
  [ -f "$RUN" ] || { log "ERR: $RUN missing"; return 1; }
  clean_runlock
  unset LD_LIBRARY_PATH
  unset JAVA_HOME
  # ★ BUG-K 修法：绝不能用 timeout 包住 run.sh！
  #   run.sh 里 kernel 是它的前台子进程（末尾 wait $KP），timeout 到点发 SIGTERM
  #   会连内核一起杀 —— 铁证：kernel.log `listen 127.0.0.1:8790` 之后 `exited code=143`。
  #   正解：分离后台托管（nohup + 可选 setsid，兼容 setsid 不在 PATH），
  #         再由本守护轮询端口判成功。
  if command -v setsid >/dev/null 2>&1; then
    setsid nohup sh "$RUN" >>"$LOG" 2>&1 &
  else
    nohup sh "$RUN" >>"$LOG" 2>&1 &
  fi
  log "start_once: run.sh detached (pid=$!), polling $PORT"
  I=0
  while [ "$I" -lt 20 ]; do
    sleep 2; I=$((I+2))
    if port_up "$PORT"; then log "kernel up ✓ port=$PORT (wait=${I}s)"; return 0; fi
  done
  log "kernel still not listening after 20s"
  return 1
}

daemon() {
  if ! acquire; then log "another kernel guard is running → exit"; exit 0; fi
  # ★ BUG-Q 修法：信号必须“清锁后退出”（否则 kill/timeout 停不掉守护）
  on_stop() { release; exit 0; }
  trap on_stop INT TERM HUP
  trap release EXIT
  echo $$ >"$PIDF"
  # ★ BUG-L 修法：.paused 不跨重启残留（内容=boot_id；写 keep 才永久）
  if [ -f "$PAUSE" ]; then
    CUR=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)
    OLD=$(cat "$PAUSE" 2>/dev/null)
    if [ "$OLD" != "keep" ] && [ "$OLD" != "$CUR" ]; then
      log "clear stale pause (previous boot) → resume"
      rm -f "$PAUSE"
    else
      log "paused → exit"; exit 0
    fi
  fi
  # ★ BUG-F 修法：熔断状态不跨重启残留（新一次启动 = 新机会）
  if [ -f "$CIRCUIT" ]; then
    log "clear stale circuit (previous run): $(cat "$CIRCUIT" 2>/dev/null)"
    rm -f "$CIRCUIT"
  fi
  log "=== kernel guard v2.5 start (pid=$$ port=$PORT) ==="
  wait_ready
  FAIL=0; LAUNCHED=0
  while :; do
    if [ -f "$PAUSE" ]; then log "paused → exit"; exit 0; fi
    if [ -f "$CIRCUIT" ]; then log "circuit open → exit"; exit 0; fi
    # ★ BUG-R 修法：锁属主自检 —— 能拿回就拿，拿不回就让位（杜绝多守护并存）
    LP=$(cat "$LOCK/pid" 2>/dev/null)
    if [ "$LP" != "$$" ]; then
      # ★ BUG-U 修法：空 pid / 死者持锁 = 陈旧锁，应当接管！
      #   旧写法“目录在但无人真持有”会让位退出 → 守护静默死掉、无人监督（实测被捕）
      if [ -n "$LP" ] && alive "$LP"; then
        log "lock held by $LP → yield, exit"
        exit 0
      fi
      rm -rf "$LOCK"
      if mkdir "$LOCK" 2>/dev/null; then
        echo $$ >"$LOCK/pid"
        log "lock re-acquired (prev=${LP:-empty})"
      else
        log "lock grab failed → yield, exit"
        exit 0
      fi
    fi
    if find_kernel >/dev/null; then FAIL=0; sleep "$INTERVAL"; continue; fi
    LAUNCHED=$((LAUNCHED+1))
    start_once
    if port_up "$PORT"; then FAIL=0; sleep "$INTERVAL"; continue; fi
    FAIL=$((FAIL+1))
    case "$FAIL" in
      1) B=10;;
      2) B=30;;
      3) B=120;;
      *) B=300;;
    esac
    log "attempt #$LAUNCHED failed → backoff ${B}s (fail=$FAIL/$MAXFAIL)"
    sleep "$B"
    if [ "$FAIL" -ge "$MAXFAIL" ]; then
      log "CIRCUIT: $FAIL failures → stop supervising"
      echo "circuit opened at $(date '+%F %T')" >"$CIRCUIT"
      exit 0
    fi
    if [ "$LAUNCHED" -ge "$WINMAX" ]; then
      log "CIRCUIT: $LAUNCHED launches this boot → stop supervising"
      echo "circuit opened at $(date '+%F %T')" >"$CIRCUIT"
      exit 0
    fi
  done
}

status() {
  echo "── LemonKernel 8790 卫星守护 v2.5 ──────"
  if port_up "$PORT"; then echo "port $PORT : LISTEN"; else echo "port $PORT : down"; fi
  P=$(find_kernel 2>/dev/null)
  if [ -n "$P" ]; then echo "kernel pid : $P"; else echo "kernel pid : none"; fi
  echo "guard lock : $([ -f "$LOCK/pid" ] && cat "$LOCK/pid" || echo none)"
  echo "circuit    : $([ -f "$CIRCUIT" ] && cat "$CIRCUIT" || echo closed)"
  echo "─────────────────────────────────────────"
}

stop() {
  P=$(find_kernel 2>/dev/null)
  if [ -n "$P" ]; then
    log "stop own kernel pid=$P"
    kill "$P" 2>/dev/null
    I=0
    while [ "$I" -lt 5 ] && [ -d "/proc/$P" ]; do sleep 1; I=$((I+1)); done
    [ -d "/proc/$P" ] && kill -9 "$P" 2>/dev/null
  fi
}

case "${1:-daemon}" in
  daemon) daemon;;
  once) start_once;;
  status|st) status;;
  stop) stop; status;;
  reset) rm -f "$CIRCUIT" "$PIDF"; rm -rf "$LOCK"; log reset; echo reset;;
  pause) cat /proc/sys/kernel/random/boot_id >"$PAUSE" 2>/dev/null || echo keep >"$PAUSE"; log "paused by user (this boot; keep=永久)"; echo paused;;
  pausekeep) echo keep >"$PAUSE"; log "paused permanently by user"; echo paused-forever;;
  resume) rm -f "$PAUSE" "$CIRCUIT"; log "resumed by user"; echo resumed;;
  *) echo "用法: sh lemon_kernel_guard.sh {daemon|once|status|stop|reset|pause|resume}";;
esac
