#!/system/bin/sh
# ============================================================
# virus_keepalive.sh v1.0 · 快捷键守护保活（由 cron 周期调用）
# 20261004 · 小柠檬本体
# 若两个 watcher 有缺失，则重新拉起（幂等）
# ============================================================
VK=/data/adb/lemon_kernel/lemonlib/virus_key.sh
PIDF=/data/adb/lemon_kernel/conf/virus_key.pid
LOG=/data/adb/lemon_kernel/logs/virus_key.log
_n=0
if [ -f "$PIDF" ]; then
  for _p in $(cat "$PIDF" 2>/dev/null); do
    kill -0 "$_p" 2>/dev/null && _n=$((_n+1))
  done
fi
if [ "$_n" -lt 2 ]; then
  echo "$(date '+%m%d %H:%M:%S') KEEPALIVE watcher=$_n/2 缺失，重新拉起" >> "$LOG" 2>/dev/null
  timeout 30 sh "$VK" start >> "$LOG" 2>&1
  exit 0
fi
exit 0
