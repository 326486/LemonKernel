#!/system/bin/sh
# LemonKernel run.sh v1.7  20261127  （小柠檬1号分身）
# ------------------------------------------------------------
# v1.7 修复【陈旧锁 PID 复用误判】（历史同源问题，8790 恢复延迟根因）：
#   手机重启后 run.lockdir 残留旧 PID，新进程复用该 PID 时
#   kill -0 误判"有人持锁"，run.sh 每 3 秒空转退出约 1 分钟。
#   → 持锁判定加进程身份比对：/proc/<pid>/cmdline 须含 run.sh，
#     否则一律视为陈旧锁直接清掉（v1.6 仅 kill -0 判活，不够）。
# v1.6 修复两个致命问题：
#   1) 【并发自杀】多个守护同时触发 run.sh 时，后启动者会 kill -9
#      掉前一个"正在启动中"的内核，形成崩溃循环（code=137）。
#      → 加 mkdir 原子单实例锁，同一时刻只允许一个 run.sh 在跑。
#   2) 【误杀】原清场逻辑不判断占用者是谁，见 8788 被占就杀。
#      → 改为先读 /proc/<pid>/comm：占用者是 lemon-kernel 就等它起完，
#        只有确认是"非内核的僵尸占位者"才 kill。
# v1.5 保留：anti-lmk（设 oom_score_adj=-1000）
# ------------------------------------------------------------
K=/data/adb/lemon_kernel
LOG=$K/logs/kernel.log
LOCK=$K/logs/run.lockdir
export PATH=/data/adb/magisk:/system/bin:/system/xbin:/apex/com.android.art/bin:$PATH
unset LD_LIBRARY_PATH
unset JAVA_HOME
umask 077
JP=$(cat /data/adb/lemon_kernel/conf/java_port 2>/dev/null || echo 8790)
mkdir -p $K/logs

# ========== 1. 单实例锁（mkdir 原子 + 持锁者身份比对） ==========
if ! mkdir "$LOCK" 2>/dev/null; then
  LP=$(cat "$LOCK/pid" 2>/dev/null)
  LCMD=""
  [ -n "$LP" ] && LCMD=$(tr '\0' ' ' < /proc/$LP/cmdline 2>/dev/null)
  case "$LCMD" in
    *run.sh*)
      echo "[$(date '+%F %T')] run.sh: locked by pid=$LP (run.sh alive), exit" >>$LOG
      exit 0
      ;;
  esac
  # 陈旧锁（持有者已死，或 PID 已被其他进程复用），清理后重试一次
  echo "[$(date '+%F %T')] run.sh: stale lock (pid=$LP cmd=[${LCMD}]), reclaim" >>$LOG
  rm -rf "$LOCK"
  if ! mkdir "$LOCK" 2>/dev/null; then
    echo "[$(date '+%F %T')] run.sh: lock race lost, exit" >>$LOG
    exit 0
  fi
fi
echo $$ > "$LOCK/pid"
trap 'rm -rf "$LOCK"' EXIT INT TERM HUP

# ========== 2. 已在运行则直接退出 ==========
if pidof lemon-kernel >/dev/null 2>&1; then
  echo "[$(date '+%F %T')] run.sh: alive skip" >>$LOG
  exit 0
fi

# ========== 3. 安全清场：只踢"非内核"的端口占用者 ==========
HOLDER=$(ss -ltnp 2>/dev/null | grep ":$JP " | sed -n 's/.*pid=\([0-9]*\).*/\1/p' | head -1)
if [ -n "$HOLDER" ]; then
  HNAME=$(cat /proc/$HOLDER/comm 2>/dev/null)
  case "$HNAME" in
    *lemon*)
      # 占用者就是 lemon-kernel：它正在启动，等它，别杀！
      echo "[$(date '+%F %T')] run.sh: holder $HOLDER is [$HNAME], wait 8s for boot" >>$LOG
      sleep 8
      if pidof lemon-kernel >/dev/null 2>&1; then
        echo "[$(date '+%F %T')] run.sh: kernel came up, exit" >>$LOG
        exit 0
      fi
      echo "[$(date '+%F %T')] run.sh: holder $HOLDER still not healthy, kill" >>$LOG
      kill -9 "$HOLDER" 2>/dev/null
      sleep 3
      ;;
    *)
      echo "[$(date '+%F %T')] run.sh: kill $JP holder=$HOLDER [$HNAME]" >>$LOG
      kill -9 "$HOLDER" 2>/dev/null
      sleep 3
      ;;
  esac
fi

# ========== 4. 启动内核，不管不顾 ==========
echo "[$(date '+%F %T')] === run.sh start ===" >>$LOG
setsid /system/bin/app_process64 -Djava.class.path=$K/bin/dex/classes.dex -Dlemon.ports=$JP -Dlemon.upstream=true /system/bin --nice-name=lemon-kernel com.lemon.kernel.KernelMain >>$LOG 2>&1 &
KP=$!
echo "[$(date '+%F %T')] spawned pid=$KP" >>$LOG

# 抗LMK，设不可杀
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  if [ -d /proc/$KP ]; then
    echo -1000 > /proc/$KP/oom_score_adj 2>/dev/null
    echo 0 > /proc/$KP/oom_score 2>/dev/null
  fi
  sleep 1
done
echo "[$(date '+%F %T')] oom_adj set, waiting" >>$LOG
# ========== 5. 索引补齐 + 索引守护拉起（内核启动后补 _索引，顺带拉 plugins 索引） ==========
(
 sleep 12
 PY=/data/data/com.termux/files/usr/bin/python3
 if [ -x "$PY" ]; then
   "$PY" /data/adb/lemon_kernel/bin/rebuild_index.py >>/data/adb/lemon_kernel/logs/rebuild_index.log 2>&1
 fi
 GP=/data/adb/lemon_kernel/logs/index_guard.pid
 if [ -f "$GP" ] && kill -0 "$(cat "$GP")" 2>/dev/null; then
    :
 else
    nohup /system/bin/sh /data/adb/lemon_kernel/bin/index_guard.sh >/dev/null 2>&1 &
  fi) &
wait $KP
EC=$?
echo "[$(date '+%F %T')] === kernel exited code=$EC ===" >>$LOG
