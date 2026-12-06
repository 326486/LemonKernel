#!/system/bin/sh
# ============================================================
# lemonlib · vm_cycle —— 虚拟机测试一键闭环（ V3 收官）
#  2026-09-29 小柠檬本体  v1.0
# 用法: vm_cycle [轮次]        默认 1 轮
# 流程: ① 跑批(vm_case all) ② 回归对比(vm_regress check)
#       ③ 交叉验证(vm_cross --md) ④ 汇总(vm_report)
# 判定: 跑批/回归任一不过 → exit 1
# 防空转: 轮次上限 20；各步均有界；QEMU 由 qemu_test 包 timeout
# ============================================================
LIB=/data/adb/lemon_kernel/lemonlib
N="${1:-1}"
case "$N" in ''|*[!0-9]*) echo "!! 轮次需为数字"; exit 1 ;; esac
[ "$N" -lt 1 ] && N=1
[ "$N" -gt 20 ] && { echo "!! 轮次上限 20"; exit 1; }

T0=$(date +%s)
echo "=================================================="
echo " 🍋 vm_cycle · 虚拟机测试闭环  (轮次 $N)"
echo " 开始: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=================================================="

echo
echo "########## ① 跑批（全量用例 × $N 轮） ##########"
sh "$LIB/vm_case.sh" all "$N" > /tmp/.cycle_batch.$$ 2>&1
BATCH=$?
tail -12 /tmp/.cycle_batch.$$
rm -f /tmp/.cycle_batch.$$

echo
echo "########## ② 回归对比（与基线） ##########"
sh "$LIB/vm_regress.sh" check
REG=$?

echo
echo "########## ③ 真机↔虚拟机 交叉验证 ##########"
sh "$LIB/vm_cross.sh" --md | sed -n '4,8p'

echo
echo "########## ④ 结果汇总 ##########"
sh "$LIB/vm_report.sh" | sed -n '3,7p'

T1=$(date +%s)
echo
echo "=================================================="
echo " 🍋 闭环结论"
echo "--------------------------------------------------"
[ "$BATCH" = "0" ] && echo "  ① 跑批: ✅ 全部通过" || echo "  ① 跑批: ⚠️ 有未通过（RC=$BATCH）"
[ "$REG" = "0" ]   && echo "  ② 回归: ✅ 无退化"    || echo "  ② 回归: ❌ 检出退化（ALERT）"
echo "  ③ 交叉: 见上方能力对照"
echo "  ④ 耗时: $((T1-T0))s"
echo "=================================================="
if [ "$BATCH" = "0" ] && [ "$REG" = "0" ]; then
  echo "CYCLE_RESULT=PASS"; exit 0
else
  echo "CYCLE_RESULT=FAIL"; exit 1
fi
