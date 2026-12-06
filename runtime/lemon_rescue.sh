#!/system/bin/sh
# ============================================================
#  LemonKernel 8788 应急救援脚本（后门） v1.0
#  作者：小柠檬1号分身 · 20260924
# ------------------------------------------------------------
#  用途：8788 起不来时的急救。本脚本【不依赖 8788】。
#  用法：
#    su -c "sh <路径>/lemon_rescue.sh"          自动救援
#    su -c "sh <路径>/lemon_rescue.sh" status   仅体检
#    su -c "sh <路径>/lemon_rescue.sh" force    强制清残后重启
#    su -c "sh <路径>/lemon_rescue.sh" guard    只拉起守护
# ------------------------------------------------------------
#  触发途径（任一即可）：
#    1) Magisk 里 lemon_backdoor 模块点「操作」  ★零依赖
#    2) Termux: su -c "sh /data/adb/lemon_kernel/lemon_rescue.sh"
#    3) MT管理器 长按本脚本 → 执行
#    4) adb shell su -c ...
#    5) AI 后门：写标志文件 .rescue_request（守护自动执行）
# ============================================================

K=/data/adb/lemon_kernel
RUN=$K/run.sh
PORT=$(cat /data/adb/lemon_kernel/conf/java_port 2>/dev/null || echo 8790)
LOG=$K/logs/rescue.log
FLAG=$K/.mcp_paused
REQ=$K/.rescue_request
RES=$K/.rescue_result
LOCK=$K/logs/run.lockdir
GUARDPID=$K/logs/guard.pid

export PATH=/data/adb/magisk:/system/bin:/system/xbin:/apex/com.android.art/bin:$PATH
mkdir -p $K/logs

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }

# ---------------- root 检查 ----------------
if [ "$(id -u)" != "0" ]; then
  echo "[ERR] 需要 root：su -c \"sh $0 $*\""
  exit 1
fi

pidof_k() { pidof lemon-kernel 2>/dev/null; }
port_up() { ss -ltn 2>/dev/null | grep -qE ":${PORT}[[:space:]]"; }

# ---------------- 体检 ----------------
status() {
  log "──────── 体检 ────────"
  local P=$(pidof_k)
  log "进程 lemon-kernel : ${P:-无}"
  log "端口 ${PORT} 监听  : $(port_up && echo 是 || echo 否)"
  log "暂停标志 .mcp_paused : $([ -f "$FLAG" ] && echo '存在(已暂停)' || echo '无')"
  log "单实例锁 run.lockdir : $([ -d "$LOCK" ] && echo "存在(pid=$(cat $LOCK/pid 2>/dev/null))" || echo 无)"
  log "守护 guard.pid      : $([ -f "$GUARDPID" ] && echo "$(cat $GUARDPID)" || echo 无)"
  log "守护进程存活        : $(GP=$(cat $GUARDPID 2>/dev/null); [ -n "$GP" ] && kill -0 "$GP" 2>/dev/null && echo 是 || echo 否)"
  log "8788 占用者         : $(ss -ltnp 2>/dev/null | grep ":$PORT " | sed -n 's/.*pid=\([0-9]*\).*/\1/p' | head -1)"
}

# ---------------- 清残 ----------------
cleanup() {
  log "──────── 清残 ────────"
  # 1) 陈旧锁
  if [ -d "$LOCK" ]; then
    local LP=$(cat "$LOCK/pid" 2>/dev/null)
    if [ -n "$LP" ] && kill -0 "$LP" 2>/dev/null; then
      log "锁被活进程 $LP 持有，跳过"
    else
      rm -rf "$LOCK"; log "清理陈旧锁 (pid=${LP:-空})"
    fi
  fi
  # 2) 端口占用者：非 lemon 的僵尸占位者，踢掉
  local H=$(ss -ltnp 2>/dev/null | grep ":${PORT}[[:space:]]" | sed -n 's/.*pid=\([0-9]*\).*/\1/p' | head -1)
  if [ -n "$H" ]; then
    local HN=$(cat /proc/$H/comm 2>/dev/null)
    case "$HN" in
      *lemon*) log "占用者 $H 是内核[$HN]，保留" ;;
      *) log "踢掉端口占位者 pid=$H [$HN]"; kill -9 "$H" 2>/dev/null; sleep 2 ;;
    esac
  fi
  # 3) 半死内核：有进程但端口不通且超过 10 秒没起来
  local P=$(pidof_k)
  if [ -n "$P" ] && ! port_up; then
    log "发现半死内核 pid=$P（有进程无端口），等待 10 秒观察"
    local i=0
    while [ $i -lt 10 ]; do port_up && break; sleep 1; i=$((i+1)); done
    if ! port_up; then
      log "半死内核确认，kill -9 $P"; kill -9 "$P" 2>/dev/null; sleep 3
    fi
  fi
}

# ---------------- 启动 ----------------
start_kernel() {
  log "──────── 启动 ────────"
  if [ -f "$FLAG" ]; then
    log "检测到暂停标志 .mcp_paused，移除它"
    rm -f "$FLAG"
  fi
  if [ ! -f "$RUN" ]; then log "[ERR] 找不到 $RUN"; return 1; fi
  unset LD_LIBRARY_PATH; unset JAVA_HOME
  nohup sh "$RUN" >>"$LOG" 2>&1 &
  log "已触发 run.sh，等待内核就绪…"
  local i=0
  while [ $i -lt 45 ]; do
    if port_up; then log "✅ 端口 $PORT 已监听（耗时 ${i}s）"; return 0; fi
    sleep 1; i=$((i+1))
  done
  log "❌ 45 秒内端口未起"; return 1
}

# ---------------- 验证 ----------------
verify() {
  log "──────── 验证 ────────"
  local P=$(pidof_k)
  log "进程 : ${P:-无}"
  log "端口 : $(port_up && echo 通 || echo 不通)"
  local R=$(curl -s -m 5 -X POST "http://127.0.0.1:${PORT}/mcp" \
      -H 'Content-Type: application/json' \
      -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"rescue","version":"1.0"}}}' 2>/dev/null | head -c 200)
  if echo "$R" | grep -qE 'serverInfo|lemon'; then
    log "✅ initialize 成功"; log "$R"
    return 0
  else
    log "⚠️ initialize 无响应或异常：$R"
    return 1
  fi
}

# ---------------- 守护 ----------------
start_guard() {
  log "──────── 守护 ────────"
  local GP=$(cat "$GUARDPID" 2>/dev/null)
  if [ -n "$GP" ] && kill -0 "$GP" 2>/dev/null; then
    log "守护已在跑 pid=$GP"
  else
    log "守护不在，拉起 /data/adb/lemon_kernel/guard.sh"
    unset LD_LIBRARY_PATH; unset JAVA_HOME
    nohup sh $K/guard.sh >/dev/null 2>&1 &
    sleep 2
    log "守护 pid=$(cat $GUARDPID 2>/dev/null)"
  fi
  # service.d 开机守护是否在位
  [ -f /data/adb/service.d/lemon_kernel_guard.sh ] && log "service.d 开机守护: 在位" || log "⚠️ service.d 开机守护: 缺失"
}

# ---------------- 主流程 ----------------
case "${1:-auto}" in
  status) status ;;
  guard)  start_guard ;;
  force)
    log "===== 强制救援 ====="
    status
    P=$(pidof_k)
    if [ -n "$P" ]; then
      log "强制结束现有内核 pid=$P"
      kill -9 "$P" 2>/dev/null
      sleep 6
    fi
    cleanup; start_kernel; verify; start_guard ;;
  *)
    log "===== 自动救援 ====="
    status
    if pidof_k >/dev/null 2>&1 && port_up; then
      log "✅ 内核健康，无需救援"
    else
      cleanup; start_kernel; verify
    fi
    start_guard
    ;;
esac

echo "DONE" > "$RES" 2>/dev/null
echo "$(date '+%F %T') 救援结束" >> "$RES"
log "===== 结束 ====="
