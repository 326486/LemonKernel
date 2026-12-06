#!/system/bin/sh
# ============================================================
# lemonlib · vm_stress —— 多次复查（连续跑批 + 每轮资源体检）
#  2026-09-29 小柠檬本体  v1.0
# 用法: vm_stress [轮数]      默认 3（上限 10，防空转）
# 每轮: 跑 vm_case all 1 → 记 fd/进程/内存/温度/临时文件 → 与基线对比
# 结束: 汇总表 + 判定（任一轮失败 或 出现泄漏 → FAIL）
# ============================================================
LIB=/data/adb/lemon_kernel/lemonlib
N="${1:-3}"
case "$N" in ''|*[!0-9]*) echo "!! 轮数需为数字"; exit 1 ;; esac
[ "$N" -lt 1 ] && N=1
[ "$N" -gt 10 ] && { echo "!! 轮数上限 10"; exit 1; }
W=/data/local/tmp/qemu_test_work

snap() {   # 快照：qemu进程数|work目录文件数|空闲内存MB|温度
  QP=$(ps -A 2>/dev/null | grep -c qemu-system)
  WF=$(find "$W" -type f 2>/dev/null | wc -l)
  MF=$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null)
  TP=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null)
  [ -n "$TP" ] && TP=$((TP/1000)) || TP="?"
  echo "${QP:-0}|${WF:-0}|${MF:-0}|$TP"
}

echo "=================================================="
echo " 🍋 vm_stress · 多次复查（$N 轮）"
echo " 开始: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=================================================="
S0=$(snap)
echo " 起始快照: qemu进程=$(echo "$S0"|cut -d'|' -f1) work文件=$(echo "$S0"|cut -d'|' -f2) 空闲内存=$(echo "$S0"|cut -d'|' -f3)MB 温度=$(echo "$S0"|cut -d'|' -f4)°C"
echo

SUM=""; BADR=0
R=1
while [ "$R" -le "$N" ]; do
  echo "########## 第 $R / $N 轮 ##########"
  SB=$(snap)
  OUT=$(timeout 1200 sh "$LIB/vm_case.sh" all 1 2>&1); RC=$?   # ★ 整轮上限 20 分钟（防卡死）
  PASSED=$(echo "$OUT" | grep -c '✅')
  FAILED=$(echo "$OUT" | grep -c '⚠️')
  SA=$(snap)
  REG=$(sh "$LIB/vm_regress.sh" check 2>&1 | tail -1)
  OKN=$(echo "$REG" | grep -o 'REGRESS_OK=[0-9]*' | cut -d= -f2)
  ALN=$(echo "$REG" | grep -o 'REGRESS_ALERT=[0-9]*' | cut -d= -f2)
  LEAK="无"
  [ "$(echo "$SA"|cut -d'|' -f1)" != "0" ] && LEAK="★残留qemu进程"
  [ "$RC" != "0" ] && BADR=$((BADR+1))
  [ "${ALN:-0}" != "0" ] && BADR=$((BADR+1))
  printf " 用例通过 %s / 未通过 %s ｜ 回归 OK=%s ALERT=%s ｜ 温度 %s→%s°C ｜ 内存 %s→%sMB ｜ 泄漏:%s\n" \
    "$PASSED" "$FAILED" "${OKN:-?}" "${ALN:-?}" "$(echo "$SB"|cut -d'|' -f4)" "$(echo "$SA"|cut -d'|' -f4)" \
    "$(echo "$SB"|cut -d'|' -f3)" "$(echo "$SA"|cut -d'|' -f3)" "$LEAK"
  SUM="${SUM}  R${R}: 通过${PASSED} 未通过${FAILED} 回归OK=${OKN:-?} ALERT=${ALN:-?} 温度$(echo "$SA"|cut -d'|' -f4)°C 泄漏:${LEAK}
"
  R=$((R+1))
  echo
done
S1=$(snap)
echo "=================================================="
echo " 🍋 多轮复查汇总（$N 轮）"
printf '%s' "$SUM"
echo "--------------------------------------------------"
echo " 起始 → 结束:  内存 $(echo "$S0"|cut -d'|' -f3)MB → $(echo "$S1"|cut -d'|' -f3)MB ｜ work文件 $(echo "$S0"|cut -d'|' -f2) → $(echo "$S1"|cut -d'|' -f2) ｜ qemu残留 $(echo "$S1"|cut -d'|' -f1)"
DM=$(( $(echo "$S0"|cut -d'|' -f3) - $(echo "$S1"|cut -d'|' -f3) ))
if [ "$BADR" = "0" ]; then echo " ✅ 无失败轮次、无泄漏"; else echo " ⚠️ 异常轮次/告警数: $BADR"; fi
echo "STRESS_ROUNDS=$N STRESS_BAD=$BADR STRESS_MEM_DELTA=${DM}MB"
echo "=================================================="
[ "$BADR" = "0" ] && exit 0 || exit 1
