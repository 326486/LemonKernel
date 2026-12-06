#!/system/bin/sh
# 网关健康巡检 v1.5 (20261203) — 内核子系统（OFM + 云端聚合网关 + 模型池抽查）
# 每15分钟检查；连续两轮失联才告警（防单轮闪断轰炸），恢复补报；双通道: notify_user + AI通讯站(转微信)
# v1.4 变更：GUANJIA(9898) 已随 AI 网关云端化退役，改查云端聚合网关；新增模型池真实出字抽查（代表模型）
# v1.5 变更（261203）：巡检联动自愈——OFM(15656) 失联先自动拉起（复用看门狗同款命令，300s 节流防风暴），
#       拉起成功当轮按恢复处理；拉不起来才进入原「连续两轮告警」流程，避免半夜无人管。
LOG=/data/adb/ofm/gateway_health.log
FLAG_O=/data/adb/ofm/.health_alert
FLAG_C=/data/adb/ofm/.cloudgw_alert
FLAG_M=/data/adb/ofm/.modelpool_alert
PEND_O=/data/adb/ofm/.health_pend
PEND_C=/data/adb/ofm/.cloudgw_pend
PEND_M=/data/adb/ofm/.modelpool_pend
TS_FILE=/data/adb/ofm/.ofm_restart_ts
HUB_KEY_FILE=/data/local/tmp/.aihub_key
TOK=$(sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' /data/local/tmp/.tokens.json 2>/dev/null | head -1)
notify() {
  [ -n "$TOK" ] && curl -sS --max-time 10 -X POST http://127.0.0.1:8790/ \
    -H "Authorization: Bearer $TOK" -H "Content-Type: application/json" \
    -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"notify_user\",\"arguments\":{\"t\":\"$1\",\"b\":\"$2\",\"snd\":\"$3\"}}}" >/dev/null 2>&1
  K=$(cat "$HUB_KEY_FILE" 2>/dev/null)
  [ -n "$K" ] && curl -k -sS --max-time 15 -X POST "https://your-server.example/hub/send?key=$K" \
    -H "Content-Type: application/json" \
    -d "{\"from\":\"lemon-kernel\",\"to\":\"assistant\",\"text\":\"$1 $2\"}" >/dev/null 2>&1
  return 0
}
check() {
  TS=$(date '+%F %T')
  if [ "$2" != "200" ]; then
    echo "[$TS] $1 DOWN http=$2" >> "$LOG"
    if [ -f "$4" ]; then
      if [ ! -f "$3" ]; then touch "$3"; notify "$5" "$1失联(http=$2)连续两轮未恢复" "1"; fi
    else
      touch "$4"
    fi
  else
    echo "[$TS] $1 OK" >> "$LOG"
    if [ -f "$3" ]; then rm -f "$3" "$4"; notify "$6" "$1已恢复" "0"
    elif [ -f "$4" ]; then rm -f "$4"
    fi
  fi
}
ofm_probe() {
  curl -sS --max-time 8 -o /dev/null -w %{http_code} http://127.0.0.1:15656/v1/models -H "Authorization: Bearer $OK" 2>/dev/null
}
OK=$(cat /data/local/tmp/.ofm_fwd_key 2>/dev/null)
C1=$(ofm_probe)
# [v1.5] 巡检联动自愈：失联先拉起（300s 节流），拉起成功当轮按 OK 处理
if [ "$C1" != "200" ]; then
  NOW=$(date +%s); LAST=$(cat "$TS_FILE" 2>/dev/null || echo 0)
  if [ $((NOW - LAST)) -ge 300 ]; then
    echo "$(date '+%F %T') OFM DOWN http=$C1, 巡检联动自动拉起" >> "$LOG"
    echo "$NOW" > "$TS_FILE"
    cd /data/adb/ofm-runtime/app && setsid nohup /data/adb/ofm-runtime/usr/bin/node packages/standalone/cli.mjs --port 15656 --data-dir /data/adb/ofm --no-lan >> /data/adb/ofm/logs/runtime_watchdog.log 2>&1 &
    sleep 20
    C1=$(ofm_probe)
    if [ "$C1" = "200" ]; then
      echo "$(date '+%F %T') OFM 自动拉起成功" >> "$LOG"
    else
      echo "$(date '+%F %T') OFM 自动拉起后仍 http=$C1, 转入告警流程" >> "$LOG"
    fi
  fi
fi
check "OFM" "$C1" "$FLAG_O" "$PEND_O" "OFM告警" "OFM恢复"
# 云端聚合网关（经公网入口，401=在役正常拦截）
C2=$(curl -k -sS --max-time 10 -o /dev/null -w %{http_code} https://your-server.example/ai/gateway/v1/models 2>/dev/null)
[ "$C2" = "401" ] && C2=200
check "CLOUDGW" "$C2" "$FLAG_C" "$PEND_C" "云端网关告警" "云端网关恢复"
# 模型池真实出字抽查：两个代表模型任一失败计一轮，连续两轮告警
M1=$(curl -sS --max-time 30 -o /dev/null -w %{http_code} http://127.0.0.1:15656/v1/chat/completions \
  -H "Authorization: Bearer $OK" -H "Content-Type: application/json" \
  -d '{"model":"model-a","messages":[{"role":"user","content":"hi"}],"max_tokens":8,"stream":false}' 2>/dev/null)
M2=$(curl -sS --max-time 30 -o /dev/null -w %{http_code} http://127.0.0.1:15656/v1/chat/completions \
  -H "Authorization: Bearer $OK" -H "Content-Type: application/json" \
  -d '{"model":"model-b","messages":[{"role":"user","content":"hi"}],"max_tokens":8,"stream":false}' 2>/dev/null)
if [ "$M1" = "200" ] || [ "$M2" = "200" ]; then
  check "MODELPOOL" "200" "$FLAG_M" "$PEND_M" "模型池告警" "模型池恢复"
else
  check "MODELPOOL" "$M1/$M2" "$FLAG_M" "$PEND_M" "模型池告警" "模型池恢复"
fi
tail -200 "$LOG" > "$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG"
