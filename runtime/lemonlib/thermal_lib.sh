#!/system/bin/sh
# thermal_lib.sh · 温度读取共享库（含伪 zone 过滤 + 量程校验）
is_temp_zone(){ case "$1" in *ibat*|*lvl*|*current*|*volt*|*adc*|*level*) return 1 ;; esac; return 0; }
zone_val(){
  for z in /sys/class/thermal/thermal_zone*; do
    [ "$(cat "$z/type" 2>/dev/null)" = "$1" ] || continue
    t=$(cat "$z/temp" 2>/dev/null)
    case "$t" in ''|*[!0-9-]*) return 1 ;; esac
    [ "$t" -gt 1000 ] && t=$((t / 1000))
    if [ "$t" -lt 1 ] || [ "$t" -gt 150 ]; then return 1; fi
    printf '%s' "$t"; return 0
  done
  return 1
}
max_temp(){
  for z in /sys/class/thermal/thermal_zone*; do
    [ -r "$z/temp" ] || continue
    t=$(cat "$z/temp" 2>/dev/null); ty=$(cat "$z/type" 2>/dev/null)
    is_temp_zone "$ty" || continue
    case "$t" in ''|*[!0-9-]*) continue ;; esac
    [ "$t" -gt 1000 ] && t=$((t / 1000))
    if [ "$t" -lt 1 ] || [ "$t" -gt 150 ]; then continue; fi
    printf '%s\n' "$t"
  done | sort -rn | head -n 1
}
temp_top(){
  n="$1"; [ -z "$n" ] && n=8
  for z in /sys/class/thermal/thermal_zone*; do
    [ -r "$z/temp" ] || continue
    t=$(cat "$z/temp" 2>/dev/null); ty=$(cat "$z/type" 2>/dev/null)
    is_temp_zone "$ty" || continue
    case "$t" in ''|*[!0-9-]*) continue ;; esac
    [ "$t" -gt 1000 ] && t=$((t / 1000))
    if [ "$t" -lt 1 ] || [ "$t" -gt 150 ]; then continue; fi
    printf '%s %s\n' "$t" "$ty"
  done | sort -rn | head -n "$n"
}
max_temp_quick(){
  m=$(max_temp); printf '%s' "${m:-0}"
}
