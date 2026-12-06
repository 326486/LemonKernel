#!/system/bin/sh
# LemonKernel MCP 8788 暂停脚本 · 小柠檬1号分身 20260921
# 顺序：先禁开机自启守护 -> 再杀守护循环 -> 最后杀内核
K=/data/adb/lemon_kernel
LOG=$K/logs/pause.log
echo "[$(date '+%F %T')] ==== pause start ====" >> $LOG

# 1. 禁掉开机自启的守护（改名，重启也不会自拉）
for f in /data/adb/service.d/lemon_kernel_guard.sh; do
  if [ -f "$f" ]; then
    mv "$f" "$f.disabled_by_pause"
    echo "[$(date '+%F %T')] disabled autostart $f" >> $LOG
  fi
done

# 2. 杀掉所有守护循环（cmdline 含 guard 关键词）
for p in /proc/[0-9]*; do
  pid=${p#/proc/}
  [ "$pid" = "$$" ] && continue
  c=$(tr '\0' ' ' < $p/cmdline 2>/dev/null)
  case "$c" in
    *lemon_kernel_guard*|*lemon_kernel/guard.sh*)
      echo "[$(date '+%F %T')] kill guard pid=$pid cmd=$c" >> $LOG
      kill -9 "$pid" 2>/dev/null
      ;;
  esac
done

# 3. 杀内核主进程
for n in lemon-kernel lemon-kernel-ma; do
  for pid in $(pidof $n 2>/dev/null); do
    echo "[$(date '+%F %T')] kill kernel pid=$pid name=$n" >> $LOG
    kill -9 "$pid" 2>/dev/null
  done
done

echo "[$(date '+%F %T')] ==== pause done ====" >> $LOG
