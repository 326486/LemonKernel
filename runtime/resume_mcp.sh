#!/system/bin/sh
# LemonKernel MCP 8788 恢复脚本 · 小柠檬1号分身 20260921
K=/data/adb/lemon_kernel
LOG=$K/logs/pause.log
echo "[$(date '+%F %T')] ==== resume start ====" >> $LOG

# 1. 恢复开机自启守护
for f in /data/adb/service.d/lemon_kernel_guard.sh.disabled_by_pause; do
  if [ -f "$f" ]; then
    mv "$f" "${f%.disabled_by_pause}"
    echo "[$(date '+%F %T')] restored autostart $f" >> $LOG
  fi
done

# 2. 启动内核（8788）
if ! pidof lemon-kernel >/dev/null 2>&1; then
  unset LD_LIBRARY_PATH; unset JAVA_HOME
  nohup sh $K/run.sh >/dev/null 2>&1 &
  echo "[$(date '+%F %T')] kernel started" >> $LOG
  sleep 10
fi

# 3. 启动守护循环
if ! pgrep -f lemon_kernel_guard >/dev/null 2>&1; then
  nohup sh /data/adb/service.d/lemon_kernel_guard.sh >/dev/null 2>&1 &
  echo "[$(date '+%F %T')] guard started" >> $LOG
fi

echo "[$(date '+%F %T')] ==== resume done ====" >> $LOG
