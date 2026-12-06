#!/bin/sh
# ============================================================
# lemonlib · vm_cross —— 真机 ↔ 虚拟机 交叉验证（ V3）
#  2026-09-29 小柠檬本体  v1.0
# 用法: vm_cross            # 打印对照表
#       vm_cross --md       # 另存 md 到 检测域 扫描记录/虚拟机/
# 说明: 不做"数量硬比对"（真机是长期计数、虚拟机是短测），
#       而是做「能力可用性」交叉验证 + 参考值对照，避免伪判。
# 防空转: 全程只读，固定 6 项指标；无循环无界
# ============================================================
RPTDIR=/data/local/lemon_res/小柠檬bug检测/扫描记录/虚拟机
VMRUN=/data/lemon_vm/runs
LOGDL=/data/local/tmp/qemu_test_work/logs
mkdir -p "$RPTDIR" 2>/dev/null
TS=$(date '+%Y%m%d-%H%M%S')
MD=0
[ "${1:-}" = "--md" ] && MD=1

gp() { cat "/sys/module/$1/parameters/$2" 2>/dev/null; }
hasmod() { [ -d "/sys/module/$1" ] && echo "已加载" || echo "未加载"; }

# --- 真机侧（只读） ---
D_PROT=$(hasmod lemon_protect)
D_CALLS=$(gp lemon_protect lp_calls); [ -z "$D_CALLS" ] && D_CALLS="-"
D_BLK=$(gp lemon_protect lp_blocked); [ -z "$D_BLK" ] && D_BLK="-"
D_PIDS=$(gp lemon_protect lp_pids); [ -z "$D_PIDS" ] && D_PIDS="-"
D_GUARD=$(hasmod lemon_guard_v4)
D_SYSP=$(gp lemon_guard_v4 sys_protected); [ -z "$D_SYSP" ] && D_SYSP="-"

# --- 虚拟机侧（最新日志/JSON） ---
# ★ 按关键字选数据源（避免拿 guard 的日志查 protect 的指标）
latest_log_with() {
  for f in $(ls -t "$VMRUN"/R*.log "$LOGDL"/R*.log 2>/dev/null); do
    [ -f "$f" ] || continue
    grep -q "$1" "$f" 2>/dev/null && { echo "$f"; return; }
  done
}
LATEST=$(latest_log_with "lemon_protect")
[ -z "$LATEST" ] && LATEST=$(ls -t "$VMRUN"/R*.log "$LOGDL"/R*.log 2>/dev/null | head -1)
[ -z "$LATEST" ] && LATEST="(无)"
V_LOAD=$(grep -c '模块加载成功' "$LATEST" 2>/dev/null); V_LOAD=${V_LOAD:-0}
V_PROBE=$(grep -c '探针就位' "$LATEST" 2>/dev/null); V_PROBE=${V_PROBE:-0}
V_UNLOAD=$(grep -c '模块卸载成功' "$LATEST" 2>/dev/null); V_UNLOAD=${V_UNLOAD:-0}
V_PASS=$(grep -cF '[PASS]' "$LATEST" 2>/dev/null); V_PASS=${V_PASS:-0}
V_RES=$(ls -t "$VMRUN"/R*.json "$LOGDL"/R*.json 2>/dev/null | head -1)
V_R="(无)"; [ -n "$V_RES" ] && V_R=$(grep -o '"result":"[^"]*"' "$V_RES" | head -1 | cut -d'"' -f4)

judge() { [ "$1" = "$2" ] && echo "一致 ✅" || echo "差异 ⚠️"; }

CAP_PROT=$( [ "$D_PROT" = "已加载" ] && [ "$V_LOAD" -gt 0 ] && echo "一致 ✅" || echo "差异 ⚠️" )
CAP_PROBE=$( [ "$D_CALLS" != "-" ] && [ "$D_CALLS" -gt 0 ] 2>/dev/null && [ "$V_PROBE" -gt 0 ] && echo "一致 ✅" || echo "差异 ⚠️" )
CAP_UNLOAD=$( [ "$V_UNLOAD" -gt 0 ] && echo "一致 ✅（虚拟机可卸载干净）" || echo "参考" )

report() {
  echo "=================================================="
  echo " 🍋 真机 ↔ 虚拟机 交叉验证  ($TS)"
  echo "=================================================="
  echo " 【能力可用性】（核心判定）"
  printf "  %-22s 真机: %-10s 虚拟机: %-18s %s\n" "lemon_protect 加载" "$D_PROT" "加载成功×$V_LOAD" "$CAP_PROT"
  printf "  %-22s 真机: %-10s 虚拟机: %-18s %s\n" "kprobe 探针就位" "calls=$D_CALLS" "探针就位×$V_PROBE" "$CAP_PROBE"
  printf "  %-22s 真机: %-10s 虚拟机: %-18s %s\n" "模块可卸载(闭环)" "—" "卸载成功×$V_UNLOAD" "$CAP_UNLOAD"
  echo
  echo " 【参考值对照】（不做硬比对：真机=长期计数 / 虚拟机=短测）"
  printf "  %-22s %s\n" "真机 lp_calls" "$D_CALLS （累计被调用次数）"
  printf "  %-22s %s\n" "真机 lp_blocked" "$D_BLK （累计拦下的信号）"
  printf "  %-22s %s\n" "真机 lp_pids" "$D_PIDS （保护名单）"
  printf "  %-22s %s\n" "真机 guard sys_protected" "$D_SYSP"
  printf "  %-22s %s\n" "虚拟机最近结果" "$V_R ｜ PASS×$V_PASS"
  printf "  %-22s %s\n" "数据源" "$(basename "$LATEST")"
  echo "=================================================="
}
report | tee "$VMRUN/.cross_tmp.txt"
if [ "$MD" = "1" ]; then
  RP="$RPTDIR/交叉验证-${TS}.md"
  { echo "# 真机 ↔ 虚拟机 交叉验证报告"; echo; echo '```'; cat "$VMRUN/.cross_tmp.txt"; echo '```'; } > "$RP"
  echo "📄 报告: $RP"
fi
rm -f "$VMRUN/.cross_tmp.txt"
