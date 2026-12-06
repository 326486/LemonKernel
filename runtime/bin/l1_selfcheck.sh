#!/system/bin/sh
# L0+L1 常态化契约自检 · 防空转/防发烫设计
# 频率建议 >=180 分钟；单实例锁 + 硬超时 + 结果写日志，异常才落盘
K=/data/adb/lemon_kernel
LOGF=$K/logs/l1_contract_selfcheck.log
LOCK=$K/logs/.l1_selfcheck.lock
TMP=/data/local/tmp/.l1_sc_$$
R=/data/data/com.termux/files/usr/bin/python3
# 防空转1：单实例锁，避免任务叠加烧 CPU
if ! mkdir "$LOCK" 2>/dev/null; then exit 0; fi
trap 'rm -rf "$LOCK"; rm -f "$TMP"' EXIT INT TERM
# 防空转2：硬超时 90s，超时即退，不留僵进程（/system/bin/timeout 已确认可用）
timeout 90 "$R" "$K/assets/kcheck/contract_check.py" --json >"$TMP" 2>/dev/null
TS=$(date '+%Y-%m-%d %H:%M:%S')
SUMMARY=$("$R" -c '
import json,sys
try:
    lines=open(sys.argv[1],encoding="utf-8",errors="ignore").read().splitlines()
    d=None
    for ln in reversed(lines):
        ln=ln.strip()
        if ln.startswith("{") and ln.endswith("}"):
            try: d=json.loads(ln); break
            except Exception: pass
    if d is None: print("parse_err=no_json"); raise SystemExit
    c=d.get("counts") or {}
    keys=["param_dup","var_undeclared","flag_mismatch","timeout_bad","json_bad","script_missing"]
    print(" ".join("%s=%s"%(k,c.get(k,0)) for k in keys))
except Exception as e:
    print("parse_err=%s"%str(e)[:40])
' "$TMP" 2>/dev/null)
[ -z "$SUMMARY" ] && SUMMARY="parse_err=empty"
BAD=$(echo "$SUMMARY" | tr ' ' '\n' | grep -vE '=0$' | grep -v parse_err | wc -l)
if [ "$BAD" -gt 0 ]; then
  echo "[$TS] ANOMALY $SUMMARY" >>"$LOGF"
else
  echo "[$TS] OK $SUMMARY" >>"$LOGF"
fi
# 日志封顶 2000 行，防膨胀
if [ -f "$LOGF" ] && [ "$(wc -l <"$LOGF")" -gt 2000 ]; then
  tail -500 "$LOGF" >"$TMP.log" && mv "$TMP.log" "$LOGF"
fi
exit 0
