#!/system/bin/sh
# ============================================================
# lemonlib · vm_guard —— 虚拟机环境哨兵（ V0 漂移检测 + 专属存储）
#  2026-09-29 小柠檬本体  v1.0
# 用法: vm_guard [--quiet]      exit 0=全绿 / 1=有 FAIL
# 检查: ①镜像存在 ②基线md5 ③★真机漂移(boot分区内核实测) ④依赖六件套
#       ⑤用例库 ⑥日志目录
# 防空转: 无循环体；python 只做一次流式 md5；全程无后台
# ============================================================
set -u
PY=/data/data/com.termux/files/usr/bin/python3
LIB=/data/adb/lemon_kernel/lemonlib
P=/data/data/com.termux/files/usr
KIMG=/data/local/tmp/kernel_Image
BASE=/data/local/tmp/ko_test/vm_baseline.env
TC=/data/local/tmp/ko_test/testcases
LOGDIR=/data/local/tmp/qemu_test_work/logs
[ "${1:-}" = "--quiet" ] && Q=1 || Q=0

OKN=0; FAILN=0
say() { [ "$Q" = "1" ] || echo "$1"; }
ck_ok()   { OKN=$((OKN+1));   say "  [OK]   $1"; }
ck_fail() { FAILN=$((FAILN+1)); say "  [FAIL] $1"; }

say "=================================================="
say " 🍋 vm_guard · 虚拟机环境哨兵 v2.0"
say " 时间: $(date '+%Y-%m-%d %H:%M:%S')"
say "=================================================="

# ① 镜像存在
if [ -s "$KIMG" ] && [ "$(wc -c < "$KIMG")" -gt 30000000 ]; then
  ck_ok "① kernel_Image 在位 ($(wc -c < "$KIMG") 字节)"
else
  ck_fail "① kernel_Image 缺失或过小 → 跑 extract_kernel.sh"
fi

# ② 基线 md5
CUR_MD5=$(md5sum "$KIMG" 2>/dev/null | cut -d' ' -f1)
if [ -f "$BASE" ]; then
  BASE_MD5=$(grep '^VM_KERNEL_MD5=' "$BASE" | cut -d= -f2)
  if [ "$CUR_MD5" = "$BASE_MD5" ]; then
    ck_ok "② 镜像 md5 与基线一致 (${CUR_MD5})"
  else
    ck_fail "② 镜像 md5 与基线不符 (现=$CUR_MD5 基线=$BASE_MD5)"
  fi
else
  ck_fail "② 基线文件缺失 → 跑 extract_kernel.sh 生成"
fi

# ③ ★真机漂移检测（实测 boot 分区内核 vs 虚拟机镜像）
DEV_MD5=$(timeout 90 "$PY" - <<'PYEOF' 2>/dev/null
import hashlib,struct,os,sys
d="/dev/block/by-name/boot_a"
if not os.path.exists(d): sys.exit(2)
f=open(d,"rb"); h=f.read(4096)
if h[:8]!=b"ANDROID!": sys.exit(3)
ks=struct.unpack_from("<I",h,8)[0]
f.seek(4096); m=hashlib.md5(); left=ks
while left>0:
    b=f.read(min(1048576,left))
    if not b: break
    m.update(b); left-=len(b)
f.close(); print(m.hexdigest())
PYEOF
)
if [ -n "$DEV_MD5" ] && [ "$DEV_MD5" = "$CUR_MD5" ]; then
  ck_ok "③ 真机内核与虚拟机镜像一致（无漂移）"
elif [ -z "$DEV_MD5" ]; then
  ck_fail "③ 无法读取 boot 分区检测漂移（python/权限问题）"
else
  ck_fail "③ ★漂移！真机内核($DEV_MD5) ≠ 虚拟机镜像($CUR_MD5) → 跑 extract_kernel.sh"
fi

# ④ 依赖六件套
DEPF=0; DEPM=""
for f in /data/data/com.termux/files/usr/bin/clang /data/data/com.termux/files/usr/bin/python3 \
         /data/data/com.termux/files/usr/bin/qemu-system-aarch64 /data/local/tmp/mkcpio2.py \
         /data/adb/magisk/busybox /data/local/tmp/init_generic.c; do
  [ -e "$f" ] || { DEPF=$((DEPF+1)); DEPM="$DEPM $(basename "$f")"; }
done
if [ "$DEPF" = "0" ]; then ck_ok "④ 依赖六件套齐全"; else ck_fail "④ 依赖缺失:$DEPM"; fi

# ⑤ 用例库
if [ -d "$TC" ] && [ -f "$TC/README.md" ]; then
  ck_ok "⑤ 用例库在位 ($(ls "$TC" | grep -cE '^[0-9]') 组)"
else
  ck_fail "⑤ 用例库缺失 → 重建 testcases/"
fi

# ⑥ 日志目录
if [ -d "$LOGDIR" ]; then
  ck_ok "⑥ 日志目录在位 ($(ls "$LOGDIR" 2>/dev/null | wc -l) 份)"
else
  mkdir -p "$LOGDIR" 2>/dev/null
  [ -d "$LOGDIR" ] && ck_ok "⑥ 日志目录已创建" || ck_fail "⑥ 日志目录不可用"
fi

# ⑦ 虚拟机专属存储（10GB 配额 · 作者授予 20260929）
if [ -f "$LIB/vm_storage.sh" ] && [ -f /data/lemon_vm/vm_quota.conf ]; then
  SL=$(sh "$LIB/vm_storage.sh" check 2>/dev/null | grep 'VM_STORAGE=' | head -1)
  case "$SL" in
    *OK*)   ck_ok   "⑦ 专属存储正常 [$SL]" ;;
    *WARN*) ck_fail "⑦ 专属存储用量超阈 [$SL] → 跑 vm_storage.sh clean" ;;
    *)      ck_fail "⑦ 专属存储状态未知 [$SL]" ;;
  esac
else
  ck_fail "⑦ 专属存储未就绪（/data/lemon_vm 或 vm_storage.sh 缺失）"
fi

# ⑧ 用例声明完整性（case.env）
if [ -d "$TC" ]; then
  MISS=""; CNT=0; TOT=0
  for c in 01-generic 02-part 03-kvar 04-protect 05-guard 06-env 07-hw 08-drivers 09-mem 10-vendor; do
    TOT=$((TOT+1))
    if [ -f "$TC/$c/case.env" ]; then CNT=$((CNT+1)); else MISS="$MISS $c"; fi
  done
  if [ -z "$MISS" ]; then ck_ok "⑧ 用例声明齐全（$CNT/$TOT）"; else ck_fail "⑧ 缺用例声明:$MISS"; fi
else
  ck_fail "⑧ 用例库目录缺失"
fi

say "--------------------------------------------------"
say " 结果: OK=$OKN  FAIL=$FAILN"
[ "$FAILN" = "0" ] && say " ✅ 虚拟机环境健康" || say " ⚠️ 存在 FAIL 项，先修复再跑测试"
echo "CHECK_ITEMS=$((OKN+FAILN)) CHECK_FAIL=$FAILN"
[ "$FAILN" = "0" ] && exit 0 || exit 1
