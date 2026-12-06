#!/system/bin/sh
# ============================================================
# lemonlib · vm_case —— 虚拟机用例管理（ 虚拟机线 V1/V2）
#  2026-09-29 小柠檬本体  v1.0
# 用法: vm_case <list | show <名> | check | run <名> [轮次] | all [轮次]>
#   list  列用例   show 看声明   check 校验完整性   run 单跑   all 全跑
# 防空转: 用例集合固定 5 项（有界遍历）；无后台；每次 QEMU 由 qemu_test 包 timeout
# ============================================================
LIB=/data/adb/lemon_kernel/lemonlib
TC=/data/local/tmp/ko_test/testcases
CASES="01-generic 02-part 03-kvar 04-protect 05-guard 06-env 07-hw 08-drivers 09-mem 10-vendor 11-protect12 12-protect131"
ACT="${1:-list}"

cget() { awk -F= -v k="$1" '$1==k { v=substr($0, index($0,"=")+1); sub(/#.*/,"",v); gsub(/^[ \t]+|[ \t]+$/,"",v); gsub(/^"|"$/,"",v); print v; exit }' "$2"; }

init_of() {   # 由 CITYPE 推 init 路径
  case "$1" in
    generic)  echo "/data/local/tmp/init_generic.c" ;;
    part)     echo "/data/local/tmp/ko_test/init_nolibc_part.c" ;;
    custom:*) echo "${1#custom:}" ;;
    *) echo "" ;;
  esac
}

for c in $CASES; do [ -d "$TC/$c" ] || mkdir -p "$TC/$c"; done

case "$ACT" in
list)
  echo "=================================================="
  echo " 🍋 虚拟机用例库（$TC）"
  echo "=================================================="
  printf " %-12s %-10s %-14s %s\n" "用例" "init" "期望" "描述"
  printf " %-12s %-10s %-14s %s\n" "----" "----" "----" "----"
  for c in $CASES; do
    E="$TC/$c/case.env"
    if [ -f "$E" ]; then
      printf " %-12s %-10s %-14s %s\n" "$c" "$(cget CITYPE "$E")" "PASS≥$(cget CMINPASS "$E")/FAIL=$(cget CEXPECT_FAIL "$E")" "$(cget CDESC "$E")"
    else
      printf " %-12s %s\n" "$c" "（缺 case.env）"
    fi
  done
  echo "--------------------------------------------------"
  echo " 跑法: vm_case run <用例> [轮次] ｜ vm_case all [轮次]"
  echo "=================================================="
  ;;
show)
  N="${2:-}"
  [ -z "$N" ] && { echo "!! 用法: vm_case show <用例名>"; exit 1; }
  E="$TC/$N/case.env"
  [ -f "$E" ] || { echo "!! 用例不存在: $N"; exit 1; }
  echo "=== $N/case.env ==="
  grep -v '^#' "$E" | grep .
  echo
  echo "=== 目录内容 ==="
  ls -la "$TC/$N" | tail -n +4
  ;;
check)
  OKN=0; BAD=0
  echo "=================================================="
  echo " 🍋 用例声明校验"
  echo "=================================================="
  for c in $CASES; do
    E="$TC/$c/case.env"
    P=1; MSG=""
    if [ ! -f "$E" ]; then BAD=$((BAD+1)); echo "  [FAIL] $c: 缺 case.env"; continue; fi
    KO=$(cget KO "$E"); IT=$(cget CITYPE "$E"); IP=$(init_of "$IT"); MP=$(cget CMINPASS "$E")
    [ -f "$KO" ] || { P=0; MSG="$MSG ko缺失"; }
    [ -n "$IP" ] && { [ -f "$IP" ] || { P=0; MSG="$MSG init缺失"; }; }
    [ -n "$MP" ] || { P=0; MSG="$MSG 缺CMINPASS"; }
    if [ "$P" = "1" ]; then
      OKN=$((OKN+1))
      ANC="有锚点"
      grep -qF 'qemu_test · 通用内核模块测试' "$IP" 2>/dev/null || ANC="★无锚点(展示退化,判定不受影响)"
      echo "  [OK]   $c: ko✓ init✓ 期望PASS≥$MP  $ANC"
    else
      BAD=$((BAD+1)); echo "  [FAIL] $c:$MSG"
    fi
  done
  echo "--------------------------------------------------"
  echo " 结果: OK=$OKN FAIL=$BAD"
  echo "CASE_CHECK_OK=$OKN CASE_CHECK_FAIL=$BAD"
  [ "$BAD" = "0" ] && exit 0 || exit 1
  ;;
run)
  N="${2:-}"; R="${3:-1}"
  [ -z "$N" ] && { echo "!! 用法: vm_case run <用例名> [轮次]"; exit 1; }
  [ -f "$TC/$N/case.env" ] || { echo "!! 用例不存在: $N"; exit 1; }
  exec sh "$LIB/qemu_test.sh" --case "$N" -n "$R"
  ;;
all)
  R="${2:-1}"
  TOTAL=0; POK=0; PNO=0
  SUM=""
  for c in $CASES; do
    [ -f "$TC/$c/case.env" ] || continue
    echo "################ 用例 $c ################"
    OUT=$(sh "$LIB/qemu_test.sh" --case "$c" -n "$R" 2>&1); RC=$?
    echo "$OUT" | grep -E '^ {2}R[0-9]+:|RESULT=|VM_RESULT=' | tail -4
    TOTAL=$((TOTAL+1))
    if [ "$RC" = "0" ]; then SUM="${SUM}  ✅ $c  PASS
"; POK=$((POK+1)); else SUM="${SUM}  ⚠️ $c  未通过(RC=$RC)
"; PNO=$((PNO+1)); fi
    echo
  done
  echo "=================================================="
  echo " 🍋 全量用例汇总（每用例 $R 轮）"
  printf '%s' "$SUM"
  echo "--------------------------------------------------"
  echo " 通过 $POK / 共 $TOTAL  （未通过 $PNO）"
  echo "=================================================="
  [ "$PNO" = "0" ] && exit 0 || exit 1
  ;;
*)
  echo "用法: vm_case <list|show <名>|check|run <名> [轮次]|all [轮次]>"; exit 1
  ;;
esac
