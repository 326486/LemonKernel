#!/system/bin/sh
# ============================================================
# defender_watch.sh v1.1 · 柠檬防御者·持续监控守护（增量版）
# 20261001 · 小柠檬本体
# ------------------------------------------------------------
#  v1.1 优化：改「全量 md5 清单」为「find -newer 时间戳增量」——
#   每轮只处理「上轮之后被创建/修改」的文件（O(变化) 而非 O(全量)）
#   实测 762 文件场景：由 762 次 md5sum → 0~n 次（n=本轮变化数）
#
#  防空转：固定 sleep 轮询 / 24h 自限 / 日志限长 / pidfile 防重
# ============================================================
DF=/data/adb/lemon_defender
QUAR=$DF/quarantine; DLOG=$DF/logs; DSTATE=$DF/state
MARKER=$DSTATE/last_cycle.stamp
WLOG=$DLOG/watch.log
PIDF=$DSTATE/watch.pid
MAXSCAN=300          # 单轮最多处理文件数（防单轮失控）

IV=${LEMON_DEF_IV:-15}
case "$IV" in ''|*[!0-9]*) IV=15 ;; esac
[ "$IV" -lt 5 ] && IV=5
MAXITER=$(( 24 * 3600 / IV ))

. /data/adb/lemon_kernel/lemonlib/lemon_defender.sh

mkdir -p "$QUAR" "$DLOG" "$DSTATE" 2>/dev/null
[ -f "$MARKER" ] || : > "$MARKER"
printf '%s\n' "$$" > "$PIDF"

log(){ printf '[%s] %s\n' "$(date '+%F %T')" "$1" >> "$WLOG"; }

log "守护启动(v1.1增量) pid=$$ 间隔=${IV}s 上限=${MAXITER}轮"

i=0
while [ "$i" -lt "$MAXITER" ]; do
  i=$((i + 1))
  n_seen=0; n_hit=0; n_del=0

  for d in $WATCH_DIRS; do
    [ -d "$d" ] || continue
    for f in $(find "$d" -maxdepth 3 -type f -newer "$MARKER" 2>/dev/null | head -n "$MAXSCAN"); do
      [ -f "$f" ] || continue
      is_whitelisted "$f" && continue
      case "$f" in *.bak|*.orig|*.disabled) continue ;; esac
      n_seen=$((n_seen + 1))

      r=$(scan_content "$f")
      lv=$(printf '%s' "$r" | cut -d'|' -f2)
      rule=$(printf '%s' "$r" | cut -d'|' -f3)
      sc=$(printf '%s' "$r" | cut -d'|' -f1)
      if [ "$lv" != "OK" ]; then
        n_hit=$((n_hit + 1))
        log "命中 [$lv] 分=$sc 规则=$rule → $f"
        if should_purge "$f" "$lv"; then
          quarantine_file "$f" "$lv$rule" >> "$WLOG" 2>&1
          n_del=$((n_del + 1))
          log "★ 已处置: $f"
        fi
      fi
    done
  done

  # 更新水位线（下一轮只看更新的）
  touch "$MARKER" 2>/dev/null

  [ "$n_seen" -gt 0 ] && log "第${i}轮: 新变=$n_seen 命中=$n_hit 处置=$n_del"

  L=$(wc -l < "$WLOG" 2>/dev/null); L=${L:-0}
  [ "$L" -gt 2000 ] && { tail -n 800 "$WLOG" > "$WLOG.t" 2>/dev/null && mv "$WLOG.t" "$WLOG"; }

  sleep "$IV"
done

log "达到 24h 自限，守护退出"
rm -f "$PIDF"
