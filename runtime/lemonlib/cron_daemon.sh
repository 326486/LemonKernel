#!/system/bin/sh
# ============================================================
# cron_daemon.sh v1.1 · 轻量计划任务调度器（自愈续命版）
# 20261001 · 小柠檬本体
# ------------------------------------------------------------
#  防空转：固定 sleep 轮询 / 日志限长 / pidfile 防重
#  v1.1 新增「自我续命」：
#    · 24h 预算跑完不再退出，而是 nohup 起新一代进程接管（预算重置）
#      → 调度器永续，保活链路不断线
#    · stop 仍可正常杀（SIGTERM 打断循环 → 不会触发续命）
#    · 只有「正常跑满 24h 预算」才续命 → 崩溃不会无限重启
#  v1.1 修复：rc 捕获（原版 $? 被 date 命令替换污染）
# ============================================================
SF=/data/adb/lemon_kernel/lemonlib/.sysfun
CRON=$SF/cron.conf; LOG=$SF/cron.log; PIDF=$SF/cron.pid
IV=30
MAXITER=$(( 24 * 3600 / IV ))

printf '%s\n' "$$" > "$PIDF"
printf '[%s] 调度器启动 pid=%s 预算=24h 间隔=%ss\n' "$(date '+%F %T')" "$$" "$IV" >> "$LOG"

i=0
while [ "$i" -lt "$MAXITER" ]; do
  i=$((i + 1))
  now=$(date +%s)
  if [ -s "$CRON" ]; then
    T=$CRON.t
    : > "$T"
    while IFS='|' read -r nm iv last cmd; do
      [ -z "$nm" ] && continue
      case "$iv" in ''|*[!0-9]*) iv=60 ;; esac
      [ "$iv" -lt 1 ] && iv=1
      case "$last" in ''|*[!0-9]*) last=0 ;; esac
      if [ "$now" -ge "$(( last + iv * 60 ))" ]; then
        printf '[%s] ▶ %s\n' "$(date '+%F %T')" "$nm" >> "$LOG"
        timeout 120 sh -c "$cmd" < /dev/null >> "$LOG" 2>&1
        rc=$?
        printf '[%s] ■ %s rc=%s\n' "$(date '+%F %T')" "$nm" "$rc" >> "$LOG"
        last=$now
      fi
      printf '%s|%s|%s|%s\n' "$nm" "$iv" "$last" "$cmd" >> "$T"
    done < "$CRON"
    mv "$T" "$CRON" 2>/dev/null
  fi
  L=$(wc -l < "$LOG" 2>/dev/null); L=${L:-0}
  [ "$L" -gt 2000 ] && { tail -n 1000 "$LOG" > "$LOG.t" 2>/dev/null && mv "$LOG.t" "$LOG"; }
  sleep "$IV"
done

# ---------- 24h 预算到期：自我续命 ----------
nohup env LEMON_CRON_KA=1 sh "$0" >/dev/null 2>&1 &
newpid=$!
sleep 1
[ -n "$newpid" ] && printf '%s\n' "$newpid" > "$PIDF"
printf '[%s] 24h 预算到期 → 自我续命，新 pid=%s（保活不断线）\n' "$(date '+%F %T')" "$newpid" >> "$LOG"
exit 0
