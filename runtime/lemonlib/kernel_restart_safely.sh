#!/system/bin/sh
# ============================================================
# kernel_restart_safely v1.0 · 20261120 · GLM
# 用途：lemon_protect 处于拦截模式(enable)时安全重启内核
# 流程：disarm → 执行重启命令 → 等 8790 回来 → rearm(观测模式)
# 用法：sh kernel_restart_safely.sh <重启命令>
#   例：sh kernel_restart_safely.sh sh /data/adb/lemon_kernel/regression_8790.sh
# 注：观测模式(lp_dry=1)下不需要本脚本，直接重启即可
# ============================================================
CTL=/data/adb/lemon_kernel/lemonprotect/lemon_protect_ctl.sh
CMD=$*
if [ -z "$CMD" ]; then echo 用法: kernel_restart_safely.sh 重启命令; exit 1; fi

sh $CTL disarm 2>/dev/null
echo -- 已 disarm，执行: $CMD
eval $CMD
RC=$?

i=0; PID=
while [ $i -lt 60 ]; do
  PID=$(ss -lntp 2>/dev/null | grep -oE :8790 | head -1 >/dev/null && ss -lntp 2>/dev/null | grep :8790 | grep -oE pid=[0-9]+ | head -1 | cut -d= -f2)
  [ -n "$PID" ] && [ -d /proc/$PID ] && break
  sleep 2; i=$((i+1))
done
if [ -n "$PID" ]; then
  sh $CTL arm $PID
  echo -- 已重新 arm pid=$PID（观测模式）
else
  echo !! 120s 未见 8790，请手动 arm
fi
echo -- 重启命令退出码: $RC
exit $RC
