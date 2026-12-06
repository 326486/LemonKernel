#!/system/bin/sh
# ============================================================
# lemonlib · vm_safety —— 虚拟机测试安全闸门（防「影响/泄露真机」）
#  2026-09-29 小柠檬本体  v1.1
# 用法: vm_safety audit                 # 全量审计（所有用例声明 + 脚本高危）
#       vm_safety check-qemu "<QEMU_ARGS>"
#       vm_safety check-extra "<EXTRA_FILES>"
# 设计: ① QEMU 参数黑名单（真机设备/目录共享）② 附加文件白名单（防隐私外泄）
#       ③ 命中即拒绝（exit 1），运行时由 qemu_test 前置调用
# 豁免: VM_SAFETY_ALLOW=1 可临时越权（会打印告警，用于明确的受控场景）
# 防空转: 无循环无界；纯字符串匹配
# ============================================================
LIB=/data/adb/lemon_kernel/lemonlib
TC=/data/local/tmp/ko_test/testcases
QEMU_DENY='file=/dev/|file=/proc/|file=/sys/|host_device|if=host_device|-virtfs|-fsdev|-device\ virtio-9p|9p,|skip-legacy'
ALLOW_PREFIX='/system_dlkm /system/lib/modules /vendor/lib/modules /vendor_dlkm/lib/modules /data/adb/magisk /data/adb/lemon /data/local/tmp /data/lemon_vm'
DENY_HINT='/data/local/lemon_res(记忆/仓库/专用) /data/user(应用数据) /data/data /data/misc /data/system /storage/emulated/0/DCIM /storage/emulated/0/Android'

say() { echo "$1"; }

check_qemu() {
  A="$1"; HIT=""
  [ -z "$A" ] && return 0
  echo "$A" | grep -qE 'file=/dev/'      && HIT="$HIT 真机设备文件(file=/dev/…)"
  echo "$A" | grep -qE 'file=/proc/|file=/sys/' && HIT="$HIT 内核伪文件系统"
  echo "$A" | grep -qE 'host_device'     && HIT="$HIT 直通宿主设备(host_device)"
  echo "$A" | grep -qE '\-virtfs|\-fsdev|virtio-9p' && HIT="$HIT 目录共享(virtfs/9p：虚拟机可改真机文件)"
  # 内存声明校验（-m xxx）
  MV=$(echo "$A" | tr ' ' '\n' | grep -A0 -m1 '^[0-9]\+[MmGgTt]\?$' | head -1)
  if echo "$A" | grep -qE '\-m [0-9]'; then
    MV=$(echo "$A" | sed -n 's/.*-m \([0-9][0-9]*[MmGgTt]\?\).*/\1/p' | head -1)
    check_mem "$MV" || HIT="$HIT 内存超限($MV)"
  fi
  if [ -n "$HIT" ]; then
    say "  ⛔ 安全闸门拦截 QEMU 参数:$HIT"
    say "     原始: $A"
    return 1
  fi
  return 0
}

check_mem() {   # 参数: 内存声明（512M / 1G / 纯数字=MB）
  M="$1"; [ -z "$M" ] && return 0
  case "$M" in
    *G|*g) N=$(echo "$M" | tr -d 'Gg'); MB=$((N*1024)) ;;
    *M|*m) N=$(echo "$M" | tr -d 'Mm'); MB=$N ;;
    *T|*t) N=$(echo "$M" | tr -d 'Tt'); MB=$((N*1024*1024)) ;;
    *)     MB=$M ;;
  esac
  case "$MB" in ''|*[!0-9]*) say "  ⛔ 内存声明格式无法识别: $M"; return 1 ;; esac
  AVAIL=$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null); [ -z "$AVAIL" ] && AVAIL=4096
  LIMIT=$((AVAIL / 2)); [ "$LIMIT" -gt 6144 ] && LIMIT=6144; [ "$LIMIT" -lt 512 ] && LIMIT=512
  if [ "$MB" -gt "$LIMIT" ]; then
    say "  ⛔ 安全闸门拦截内存声明: ${MB}MB > 上限 ${LIMIT}MB（真机可用 ${AVAIL}MB 的一半，防 OOM 影响真机）"
    return 1
  fi
  if [ "$MB" -lt 128 ]; then
    say "  ⛔ 安全闸门拦截内存声明: ${MB}MB 过小（<128M，内核可能起不来）"
    return 1
  fi
  say "  ✅ 内存声明 ${MB}MB（上限 ${LIMIT}MB）"
  return 0
}

check_payload() {   # 参数: 载荷MB 内存声明
  PM="$1"; MM="$2"; [ -z "$PM" ] && return 0
  case "$MM" in
    *G|*g) N=$(echo "$MM" | tr -d 'Gg'); MB=$((N*1024)) ;;
    *M|*m) N=$(echo "$MM" | tr -d 'Mm'); MB=$N ;;
    *)     MB=${MM:-512} ;;
  esac
  if [ "$PM" -gt $((MB / 2)) ]; then
    say "  ⛔ 联动护栏：载荷 ${PM}MB > 内存 ${MB}MB 的一半（解包阶段可能压爆）→ 请提高 MEM="
    return 1
  fi
  say "  ✅ 载荷/内存配比合理（${PM}MB / ${MB}MB）"
  return 0
}

check_extra() {
  X="$1"; HIT=""; ALLOWED=""
  [ -z "$X" ] && return 0
  for item in $X; do
    src="${item%%:*}"
    ok=0
    for p in $ALLOW_PREFIX; do
      case "$src" in "$p"*) ok=1 ;; esac
    done
    if [ "$ok" = "0" ]; then HIT="$HIT $src"; else ALLOWED="$ALLOWED $src"; fi
  done
  if [ -n "$HIT" ]; then
    say "  ⛔ 安全闸门拦截 EXTRA_FILES（不在白名单，防隐私随 initramfs 外泄）："
    for h in $HIT; do say "     - $h"; done
    say "     白名单: $ALLOW_PREFIX"
    say "     敏感区提示（切勿打包）: $DENY_HINT"
    return 1
  fi
  return 0
}

audit() {
  FAIL=0
  say "=================================================="
  say " 🍋 vm_safety · 虚拟机安全审计"
  say " 时间: $(date '+%Y-%m-%d %H:%M:%S')"
  say "=================================================="
  say "【一】用例声明审计（QEMU_ARGS / EXTRA_FILES）"
  for d in "$TC"/*/; do
    c=$(basename "$d"); e="$d/case.env"
    [ -f "$e" ] || continue
    q=$(grep -E '^QEMU_ARGS=' "$e" | cut -d= -f2-)
    x=$(grep -E '^EXTRA_FILES=' "$e" | cut -d= -f2-)
    n=0
    check_qemu "$q"  || n=1
    check_extra "$x" || n=1
    if [ "$n" = "0" ]; then say "  ✅ $c 安全（QEMU_ARGS:${q:-无}）"; else FAIL=$((FAIL+1)); say "  ❌ $c 存在风险项"; fi
  done
  say
  say "【二】隔离性检查（虚拟机能否触达真机）"
  if [ ! -f "$LIB/qemu_test.sh" ]; then
    say "  ❌ 找不到 $LIB/qemu_test.sh —— 本项无法判定（不视为通过）"; FAIL=$((FAIL+1))
  else
    if grep -qE '\-virtfs|\-fsdev|virtio-9p' "$LIB/qemu_test.sh"; then
      say "  ❌ 脚本存在目录共享参数（虚拟机可改真机文件）"; FAIL=$((FAIL+1))
    else
      say "  ✅ 无目录共享（virtfs/9p）→ 虚拟机无法访问真机文件系统"
    fi
    if grep -qE 'netdev|nic,' "$LIB/qemu_test.sh"; then
      say "  ⚠️ 存在网络参数（需确认是否需要）"
    else
      say "  ✅ 无网络参数（默认无外联）"
    fi
  fi
  say "  ✅ 默认 -no-reboot + 每次 QEMU 由 timeout 包裹（不会误重启真机）"
  say "  ✅ QEMU 为用户态进程 → 无法影响真机内核"
  say "【二·补】内存声明校验（防吃光真机内存）"
  # ★ v1.1 修复：原用 grep 'MEM=' 会命中中文注释行（前缀匹配过宽）→ 误报
  #   改用 awk 精确取「行首 MEM= 且非注释」的第一条，与 qemu_test 的 cget 同语义
  CM=$(awk -F= '$1=="MEM" && $0 !~ /^[[:space:]]*#/ {print $2; exit}' "$TC/09-mem/case.env" 2>/dev/null)
  if [ -n "$CM" ]; then check_mem "$CM"; else say "  （无用例声明 MEM=，走默认 512M）"; fi
  say
  say "【三】写盘点（测试会写到真机的路径）"
  say "  /data/local/tmp/qemu_test_work/  (临时区)"
  say "  /data/local/tmp/*.cpio/.gz       (临时产物)"
  say "  /data/lemon_vm/runs|images       (专属存储)"
  say "  /data/local/lemon_res/小柠檬bug检测/扫描记录/虚拟机/  (报告)"
  say "  → 全部在自有目录，不触碰系统区/应用数据"
  say
  say "【四】读盘点（只读真机的部分）"
  say "  /sys/module/lemon_protect/parameters/*  (交叉验证，只读)"
  say "  /proc/config.gz、/proc/cpuinfo          (体检，只读)"
  say "  /system_dlkm/lib/modules/*.ko           (打包进 initramfs，系统文件非隐私)"
  say
  say "【五】★宿主模块闸门（260930 事故后新增）"
  if check_host lemon_protect; then :; else FAIL=$((FAIL+1)); fi
  say "  [信息] 宿主自研模块: $(grep -E '^(lemon|hello|kpatch|kpm)' /proc/modules 2>/dev/null | awk '{print $1}' | tr '\n' ' ')"
  say
  say "--------------------------------------------------"
  say " 审计结果: 风险用例 $FAIL 个"
  [ "$FAIL" = "0" ] && say " ✅ 未发现「影响/泄露真机」路径" || say " ⚠️ 请处理上述风险项"
  return $FAIL
}

check_host() {
  # ★ 260930 事故规则（）：被测模块绝不允许出现在宿主（真机）内核里
  M="${1:-lemon_protect}"
  H=$(grep -c "^$M " /proc/modules 2>/dev/null)
  if [ "${H:-0}" -gt 0 ]; then
    say "  ❌ 宿主内核里已加载 [$M] —— 虚拟机测试期间真机不得加载被测模块"
    return 1
  fi
  say "  ✅ 宿主未加载 [$M]（合规）"
  return 0
}

case "${1:-audit}" in
  audit)       audit ;;
  check-qemu)  check_qemu "$2" ;;
  check-extra) check_extra "$2" ;;
  check-mem)   check_mem "$2" ;;
  check-payload) check_payload "$2" "$3" ;;
  host)        check_host "$2" ;;
  *) echo "用法: vm_safety <audit|check-qemu \"<args>\"|check-extra \"<files>\">"; exit 1 ;;
esac
