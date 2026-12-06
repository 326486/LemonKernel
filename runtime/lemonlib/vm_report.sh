#!/system/bin/sh
# ============================================================
# lemonlib · vm_report —— 虚拟机测试结果汇总报告
#  2026-09-29 小柠檬本体  v1.0
# 用法: vm_report            # 汇总全部已有结果
#       vm_report --recent N # 只显示最近 N 条明细
# 输出: md 报告 -> 检测域 扫描记录/虚拟机/ ；CSV -> 专属空间 runs/
# 防空转: glob 遍历（空即跳过）；无循环无界；总结算走 awk
# ============================================================
LOGDIR=/data/local/tmp/qemu_test_work/logs
VMRUN=/data/lemon_vm/runs
RPTDIR=/data/local/lemon_res/小柠檬bug检测/扫描记录/虚拟机
RECENT=10
[ "${1:-}" = "--recent" ] && RECENT="${2:-10}"
mkdir -p "$RPTDIR" "$VMRUN" 2>/dev/null
TSTAMP=$(date '+%Y%m%d-%H%M%S')

TMPL=$VMRUN/.rep_$$.lst
: > "$TMPL"
N=0
for f in "$LOGDIR"/R*.json "$VMRUN"/R*.json; do
  [ -f "$f" ] || continue
  R=$(grep -o '"result":"[^"]*"' "$f" 2>/dev/null | head -1 | cut -d'"' -f4)
  C=$(grep -o '"case":"[^"]*"' "$f" 2>/dev/null | head -1 | cut -d'"' -f4)
  P=$(grep -o '"pass":[0-9]*' "$f" 2>/dev/null | head -1 | cut -d: -f2)
  FL=$(grep -o '"fail":[0-9]*' "$f" 2>/dev/null | head -1 | cut -d: -f2)
  TR=$(grep -o '"triad_covered":[0-9]*' "$f" 2>/dev/null | head -1 | cut -d: -f2)
  EL=$(grep -o '"elapsed_s":[0-9]*' "$f" 2>/dev/null | head -1 | cut -d: -f2)
  TM=$(grep -o '"temp_c":"[^"]*"' "$f" 2>/dev/null | head -1 | cut -d'"' -f4)
  TS=$(grep -o '"time":"[^"]*"' "$f" 2>/dev/null | head -1 | cut -d'"' -f4)
  [ -z "$R" ] && continue
  echo "${TS:-?}|${C:-adhoc}|$R|${P:-0}|${FL:-0}|${TR:-0}|${EL:-0}|${TM:-?}|$(basename "$f")" >> "$TMPL"
  N=$((N+1))
done

if [ "$N" = "0" ]; then
  echo "（暂无测试结果：$LOGDIR 下没有 R*.json —— 先跑 qemu_test --json 或 --full）"
  rm -f "$TMPL" "$UNIQ"; exit 0
fi

# ★ 按用例去重：只保留每个用例的最新一条（当前状态），历史全量仍写入 CSV
UNIQ="$VMRUN/.rep_uniq_$$.lst"
sort -t'|' -k2,2 -k1,1r "$TMPL" 2>/dev/null | awk -F'|' '!seen[$2]++' > "$UNIQ"
sort "$TMPL" >> /dev/null 2>&1

CSVF="$VMRUN/report-${TSTAMP}.csv"
RP="$RPTDIR/汇总-${TSTAMP}.md"
printf 'time,case,result,pass,fail,triad,elapsed_s,temp_c,json\n' > "$CSVF"
sort "$TMPL" >> "$CSVF"

# --- 统计（awk 一次过） ---
# ★ UNIQ 无表头 → 不能带 NR>1（这是上一版修复引入的新 bug）
STAT=$(awk -F'|' '{tot++; r[$3]++; p+=$4; f+=$5; if($3!="PASS") bad++} END{
  printf "TOTAL=%d BAD=%d PASS_SUM=%d FAIL_SUM=%d\n", tot, bad+0, p+0, f+0;
  for(k in r) if (k != "" && k != "result") printf "R_%s=%d\n", k, r[k];
}' "$UNIQ")
TOTAL=$(echo "$STAT" | grep '^TOTAL=' | cut -d' ' -f1 | cut -d= -f2)
BAD=$(echo "$STAT" | grep '^TOTAL=' | sed 's/.*BAD=\([0-9]*\).*/\1/')

{
  echo "# 虚拟机测试汇总报告"
  echo
  echo "> 生成：$(date '+%Y-%m-%d %H:%M:%S') ｜ vm_report v1.0 ｜ 数据源：$LOGDIR + $VMRUN"
  echo
  echo "## 总览"
  echo
  echo "| 指标 | 值 |"
  echo "|---|---|"
  echo "| 结果条数 | $TOTAL |"
  echo "| 未通过条数 | $BAD |"
  echo "$STAT" | grep '^R_' | while IFS='=' read -r k v; do
    echo "| 结果 $k（去掉 R_ 前缀） | $v |" | sed 's/R_//'
  done
  echo
  echo "## 明细（最近 $RECENT 条）"
  echo
  echo "| 时间 | 用例 | 结果 | PASS | FAIL | 三类 | 耗时 | 温度 |"
  echo "|---|---|---|---|---|---|---|---|"
  sort "$UNIQ" | tail -"$RECENT" | awk -F'|' '{printf "| %s | %s | %s | %s | %s | %s/3 | %ss | %s°C |\n",$1,$2,$3,$4,$5,$6,$7,$8}'
  echo
  echo "## 按用例通过率（历史全量，含修复过程中的失败记录；当前状态见上方总览）"
  echo
  echo "| 用例 | 总次数 | 通过 |"
  echo "|---|---|---|"
  awk -F'|' 'NR>1{t[$2]++; if($3=="PASS") ok[$2]++} END{for(k in t) printf "| %s | %d | %d |\n", k, t[k], ok[k]+0}' "$CSVF"
  echo
  echo "> ★ 总览与明细均**只统计每个用例的最新一条**（当前状态）；历史全量见 CSV"
  echo ">"
  echo "> 报告由 vm_report v1.1 自动生成 ｜ CSV: $CSVF"
} > "$RP"

echo "=================================================="
echo " 🍋 虚拟机测试汇总"
echo "--------------------------------------------------"
echo " 条数: $TOTAL   未通过: $BAD"
echo "$STAT" | grep '^R_' | sed 's/^R_/ 结果 /' | sed 's/=/ : /'
echo "--------------------------------------------------"
echo " 📄 报告: $RP"
echo " 📊 CSV : $CSVF"
echo "=================================================="
rm -f "$TMPL" "$UNIQ"
