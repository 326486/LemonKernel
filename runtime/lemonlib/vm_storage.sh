#!/system/bin/sh
# ============================================================
# lemonlib · vm_storage —— 虚拟机专属存储管理（10GB 配额）
#  2026-09-29 小柠檬本体  v1.0
# 用法: vm_storage <status|check|clean [天数]|archive <文件…>|quota>
# 防空转: 全部遍历有界（mtime 过滤 / 保留 N 份）；空列表不执行删除
# ============================================================
ROOT=/data/lemon_vm
CONF=$ROOT/vm_quota.conf
LOG=$ROOT/logs/vm_storage.log
[ -f "$CONF" ] || { echo "!! 配额配置不存在: $CONF"; exit 1; }
getc() { awk -F= -v k="$1" '$1==k { v=substr($0, index($0,"=")+1); sub(/#.*/,"",v); gsub(/^[ \t]+|[ \t]+$/,"",v); gsub(/^"|"$/,"",v); print v; exit }' "$CONF"; }
VM_QUOTA_BYTES=$(getc VM_QUOTA_BYTES)
VM_QUOTA_HUMAN=$(getc VM_QUOTA_HUMAN)
VM_WARN_PCT=$(getc VM_WARN_PCT)
VM_KEEP_IMAGE=$(getc VM_KEEP_IMAGE)
VM_KEEP_RUNS_DAYS=$(getc VM_KEEP_RUNS_DAYS)
VM_GRANT_BY=$(getc VM_GRANT_BY)
VM_GRANT_DATE=$(getc VM_GRANT_DATE)
[ -z "$VM_QUOTA_BYTES" ] && VM_QUOTA_BYTES=0
[ -z "$VM_WARN_PCT" ] && VM_WARN_PCT=90

ACT="${1:-status}"
# ★ mksh 的 $(( )) 是 32 位算术，10GB 会溢出成负数 → 用 awk 做 64 位换算
KB=$(awk -v b="$VM_QUOTA_BYTES" 'BEGIN{printf "%d", b/1024}')
case "$KB" in ''|*[!0-9]*) echo "!! 配额换算异常: $VM_QUOTA_BYTES"; exit 1 ;; esac
if [ "$KB" -le 0 ]; then echo "!! 配额需大于 0（当前 $KB KB）"; exit 1; fi
say() {
  echo "$1"
  echo "[$(date '+%F %T')] $1" >> "$LOG" 2>/dev/null
  L=$(wc -l < "$LOG" 2>/dev/null)
  if [ "${L:-0}" -gt 500 ]; then
    tail -400 "$LOG" > "$LOG.tmp" 2>/dev/null
    [ -s "$LOG.tmp" ] && mv -f "$LOG.tmp" "$LOG"
  fi
}

usage_now() { du -sk "$ROOT" 2>/dev/null | cut -f1; }

case "$ACT" in
status)
  U=$(usage_now); [ -z "$U" ] && U=0
  PCT=$((U*100/KB))
  say "=================================================="
  say " 🍋 虚拟机专属存储（$VM_QUOTA_HUMAN 配额）"
  say " 根目录: $ROOT"
  say "--------------------------------------------------"
  printf " 已用: %s MB / %s MB  (%d%%)\n" $((U/1024)) $((KB/1024)) "$PCT"
  printf " 剩余: %s MB\n" $(( (KB-U)/1024 ))
  say "--------------------------------------------------"
  say " 各子目录:"
  for d in images runs cases artifacts tmp logs; do
    S=$(du -sm "$ROOT/$d" 2>/dev/null | cut -f1); [ -z "$S" ] && S=0
    N=$(find "$ROOT/$d" -type f 2>/dev/null | wc -l)
    printf "   %-10s %5s MB  %s 个文件\n" "$d/" "$S" "$N"
  done
  say "--------------------------------------------------"
  if [ "$PCT" -ge "$VM_WARN_PCT" ]; then say " ⚠️ 用量已达 $PCT%（阈值 ${VM_WARN_PCT}%），建议 clean"; else say " ✅ 用量正常"; fi
  say "=================================================="
  ;;
check)
  U=$(usage_now); [ -z "$U" ] && U=0
  PCT=$((U*100/KB))
  echo "VM_STORAGE_USED_MB=$((U/1024)) VM_STORAGE_QUOTA_MB=$((KB/1024)) VM_STORAGE_PCT=$PCT"
  if [ "$PCT" -ge "$VM_WARN_PCT" ]; then echo "VM_STORAGE=WARN(${PCT}%)"; exit 1; fi
  echo "VM_STORAGE=OK(${PCT}%)"; exit 0
  ;;
clean)
  DAYS="${2:-$VM_KEEP_RUNS_DAYS}"
  case "$DAYS" in ''|*[!0-9]*) echo "!! 天数需为数字"; exit 1 ;; esac
  echo "[clean] 清理 $DAYS 天前…"
  B=$(du -sk "$ROOT" | cut -f1)
  # runs/ logs/：按时间
  find "$ROOT/runs" -type f -mtime +"$DAYS" -delete 2>/dev/null
  find "$ROOT/logs" -type f -mtime +"$DAYS" -delete 2>/dev/null
  # tmp/：全清
  find "$ROOT/tmp" -type f -delete 2>/dev/null
  # images/：保留最近 N 份（空列表不删）
  OLDL=$(ls -t "$ROOT/images" 2>/dev/null | tail -n +"$((VM_KEEP_IMAGE+1))")
  if [ -n "$OLDL" ]; then
    for f in $OLDL; do rm -f "$ROOT/images/$f"; done
    echo "  images/ 清理 $VM_KEEP_IMAGE 份以外的旧镜像"
  fi
  # cases/：保留最近 3 份
  OLDC=$(ls -t "$ROOT/cases" 2>/dev/null | tail -n +4)
  if [ -n "$OLDC" ]; then
    for f in $OLDC; do rm -rf "$ROOT/cases/$f"; done
    echo "  cases/ 保留最近 3 份"
  fi
  # ★ 临时工作区（多轮复查发现：无清理会持续累积）
  WT=/data/local/tmp/qemu_test_work
  if [ -d "$WT" ]; then
    find "$WT" -maxdepth 1 -type f \( -name '*.cpio' -o -name '*.gz' -o -name 'init' -o -name 'build.log' \) -delete 2>/dev/null
    KEEP=$((VM_KEEP_RUNS_DAYS * 6))     # logs 保留份数 = 保留天数 × 6（每天约 6 轮）
    OLDL=$(ls -t "$WT/logs" 2>/dev/null | tail -n +$((KEEP+1)))
    if [ -n "$OLDL" ]; then
      for f in $OLDL; do rm -f "$WT/logs/$f"; done
      echo "  临时工作区: 清理中间产物 + logs 保留最近 $KEEP 份"
    fi
  fi
  A=$(du -sk "$ROOT" | cut -f1)
  say "[clean] 释放 $(( (B-A)/1024 )) MB（$((B/1024)) → $((A/1024)) MB）"
  ;;
archive)
  shift
  [ $# -eq 0 ] && { echo "!! 用法: vm_storage archive <文件…>"; exit 1; }
  OK=0; NG=0
  for f in "$@"; do
    if [ -f "$f" ]; then
      D="$ROOT/runs/$(date +%Y%m%d-%H%M%S)_$(basename "$f")"
      cp -f "$f" "$D" && { echo "  归档: $(basename "$f") -> $D  ($(md5sum "$D" | cut -c1-32))"; OK=$((OK+1)); }
    else
      echo "  跳过（不存在）: $f"; NG=$((NG+1))
    fi
  done
  say "[archive] 成功 $OK / 跳过 $NG"
  ;;
quota)
  echo "配额: $VM_QUOTA_HUMAN ($VM_QUOTA_BYTES 字节)  授予: $VM_GRANT_BY @ $VM_GRANT_DATE"
  echo "阈值: ${VM_WARN_PCT}%   镜像保留: ${VM_KEEP_IMAGE} 份   runs 保留: ${VM_KEEP_RUNS_DAYS} 天"
  ;;
*)
  echo "用法: vm_storage <status|check|clean [天数]|archive <文件…>|quota>"; exit 1
  ;;
esac
