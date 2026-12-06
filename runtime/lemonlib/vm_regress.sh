#!/system/bin/sh
# ============================================================
# lemonlib · vm_regress —— 虚拟机测试回归基线与告警（ V3）
#  2026-09-29 小柠檬本体  v1.0
# 用法: vm_regress save [标签]   # 存当前结果为基线（默认 latest）
#       vm_regress check         # 与基线对比，变差即告警（exit 1）
#       vm_regress show          # 打印基线与当前对比
# 判定: 结果 PASS→非PASS = ALERT ｜ PASS 数下降 = ALERT ｜ 用例缺失 = WARN
# 防空转: 固定 5 用例遍历；ls/head 有界；无后台
# ============================================================
LOGDIR=/data/local/tmp/qemu_test_work/logs
VMRUN=/data/lemon_vm/runs
BLDIR=/data/lemon_vm/baseline
CASES="01-generic 02-part 03-kvar 04-protect 05-guard 06-env 07-hw 08-drivers 09-mem 10-vendor"
ACT="${1:-show}"
TAG="${2:-latest}"
mkdir -p "$BLDIR" 2>/dev/null
BL="$BLDIR/vm_baseline_${TAG}.tsv"

jget() { grep -o "\"$2\":\"[^\"]*\"" "$1" 2>/dev/null | head -1 | cut -d'"' -f4; }
jgetn() { grep -o "\"$2\":[0-9]*" "$1" 2>/dev/null | head -1 | cut -d: -f2; }

latest_json() {   # 取某用例最新一份 json 路径
  for f in $(ls -t "$VMRUN"/R*.json "$LOGDIR"/R*.json 2>/dev/null); do
    [ -f "$f" ] || continue
    v=$(jget "$f" case)
    [ "$v" = "$1" ] && { echo "$f"; return; }
  done
}

collect() {       # 输出: 用例|结果|PASS|FAIL|三类|时间
  for c in $CASES; do
    F=$(latest_json "$c")
    if [ -z "$F" ]; then echo "$c|MISSING|0|0|0|-"; continue; fi
    echo "$c|$(jget "$F" result)|$(jgetn "$F" pass)|$(jgetn "$F" fail)|$(jgetn "$F" triad_covered)|$(jget "$F" time)"
  done
}

case "$ACT" in
save)
  collect > "$BL.tmp"
  if [ -s "$BL.tmp" ]; then
    mv -f "$BL.tmp" "$BL"
    echo "✅ 基线已保存: $BL"
    awk -F'|' '{printf "   %-12s %-8s PASS=%-3s FAIL=%-3s 三类=%s/3\n",$1,$2,$3,$4,$5}' "$BL"
  else
    echo "!! 采集为空，未保存"; rm -f "$BL.tmp"; exit 1
  fi
  ;;
check)
  [ -f "$BL" ] || { echo "!! 基线不存在，先跑 vm_regress save"; exit 2; }
  collect > "$BLDIR/.cur_$$.tsv"
  ALERT=0; WARN=0; OKN=0
  echo "=================================================="
  echo " 🍋 回归对比（基线: $TAG）"
  echo "=================================================="
  while IFS='|' read -r c r p f t ts; do
    B=$(grep "^$c|" "$BL" 2>/dev/null | head -1)
    if [ -z "$B" ]; then WARN=$((WARN+1)); echo "  [WARN] $c 基线无记录（新增用例）"; continue; fi
    BR=$(echo "$B" | cut -d'|' -f2); BP=$(echo "$B" | cut -d'|' -f3)
    BAD=0; WHY=""
    if [ "$r" = "MISSING" ]; then BAD=1; WHY="无测试结果"; fi
    if [ "$BR" = "PASS" ] && [ "$r" != "PASS" ]; then BAD=1; WHY="$WHY 结果由 PASS 变 $r;"; fi
    if [ -n "$BP" ] && [ "$p" != "MISSING" ] && [ "${p:-0}" -lt "${BP:-0}" ]; then BAD=1; WHY="$WHY PASS 数下降 $BP→$p;"; fi
    if [ "$BAD" = "1" ]; then
      ALERT=$((ALERT+1)); echo "  [ALERT] $c:$WHY"
    else
      OKN=$((OKN+1)); echo "  [OK]    $c: $r PASS=$p（基线 $BR PASS=$BP）"
    fi
  done < "$BLDIR/.cur_$$.tsv"
  rm -f "$BLDIR/.cur_$$.tsv"
  echo "--------------------------------------------------"
  echo " 结果: OK=$OKN ALERT=$ALERT WARN=$WARN"
  echo "REGRESS_OK=$OKN REGRESS_ALERT=$ALERT REGRESS_WARN=$WARN"
  [ "$ALERT" = "0" ] && exit 0 || exit 1
  ;;
show)
  echo "=== 基线（$TAG） ==="
  if [ -f "$BL" ]; then awk -F'|' '{printf "  %-12s %-8s PASS=%-3s FAIL=%-3s 三类=%s/3  %s\n",$1,$2,$3,$4,$5,$6}' "$BL"; else echo "  （无基线，跑 vm_regress save）"; fi
  echo
  echo "=== 当前 ==="
  collect | awk -F'|' '{printf "  %-12s %-8s PASS=%-3s FAIL=%-3s 三类=%s/3  %s\n",$1,$2,$3,$4,$5,$6}'
  ;;
*)
  echo "用法: vm_regress <save [标签]|check|show>"; exit 1
  ;;
esac
