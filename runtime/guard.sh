#!/system/bin/sh
# LemonKernel 守护 v1 · 小柠檬1号分身 20260919
# v3 修复：PID 文件单实例锁，兼容 Android sh · 小柠檬1号分身 20260924
K=/data/adb/lemon_kernel
GUARDPID=$K/logs/guard.pid
mkdir -p $K/logs
export PATH=/data/adb/magisk:/system/bin:/system/xbin:/apex/com.android.art/bin:$PATH

if [ -f "$GUARDPID" ]; then
  OLDPID=$(cat "$GUARDPID" 2>/dev/null)
  if [ -n "$OLDPID" ] && [ "$OLDPID" != "$$" ] && kill -0 "$OLDPID" 2>/dev/null; then
    exit 0
  fi
fi
echo $$ > "$GUARDPID"

while true; do
  if ! pidof lemon-kernel >/dev/null 2>&1; then
    echo "[$(date '+%F %T')] kernel down, restart" >> $K/logs/guard.log
    unset LD_LIBRARY_PATH; unset JAVA_HOME
    nohup sh $K/run.sh >/dev/null 2>&1 &
    sleep 8
  fi
  sleep 15
done
