#!/system/bin/sh
# ============================================================
# lemonlib · extract_kernel —— 从本机 boot 分区提取内核镜像（供 QEMU 虚拟机用）
#  2026-09-29 小柠檬本体  v1.0
# 用法: extract_kernel [--dry]      --dry = 只提取比对，不安装
# 流程: 找 boot 分区 → 解析 boot image 头 → 提取 kernel → 算 md5
#        → 与现役 kernel_Image 比对 → （不一致时）备份旧 + 安装新 + 更新基线
# 防空转: 无循环体；全程 timeout；写入前后非空+md5 双重校验
# ============================================================
set -u
PY=/data/data/com.termux/files/usr/bin/python3
KIMG=/data/local/tmp/kernel_Image
TMP=/data/local/tmp/kernel_extract.img
BASE=/data/local/tmp/ko_test/vm_baseline.env
DRY=0
[ "${1:-}" = "--dry" ] && DRY=1

[ -x "$PY" ] || { echo "!! python3 不可用: $PY"; exit 1; }

# --- 1) 提取 ---
echo "[1] 从 boot 分区提取内核…"
timeout 60 "$PY" - <<'PYEOF'
import hashlib, struct, sys, os
out = "/data/local/tmp/kernel_extract.img"
devs = ["/dev/block/by-name/boot_a", "/dev/block/by-name/boot"]
dev = None
for d in devs:
    if os.path.exists(d):
        dev = d; break
if not dev:
    print("!! 找不到 boot 分区"); sys.exit(1)
print("    分区: %s -> %s" % (dev, os.path.realpath(dev)))
f = open(dev, "rb")
hdr = f.read(4096)
if hdr[:8] != b"ANDROID!":
    print("!! magic 不是 ANDROID!（实际 %s）" % hdr[:8].hex()); sys.exit(1)
ksize = struct.unpack_from("<I", hdr, 8)[0]
hv   = struct.unpack_from("<I", hdr, 40)[0]
if ksize < 1024*1024:
    print("!! kernel_size 异常: %d" % ksize); sys.exit(1)
print("    header_version=%d  kernel_size=%d (%.1f MB)" % (hv, ksize, ksize/1048576.0))
f.seek(4096)
data = f.read(ksize)
f.close()
if len(data) != ksize:
    print("!! 读取不足: %d/%d" % (len(data), ksize)); sys.exit(1)
if data[:2] != b"MZ":
    print("!! 头两字节不是 MZ（实际 %s），可能不是已解压内核" % data[:2].hex()); sys.exit(1)
h = hashlib.md5()
h.update(data)
open(out, "wb").write(data)
print("    提取成功: %s (%d 字节)" % (out, len(data)))
print("    md5: %s" % h.hexdigest())
print("    内核串: 6.6.89=%s  vermagic-git=%s" % (b"6.6.89" in data, b"g7e1f3c083cc6" in data))
PYEOF
[ -s "$TMP" ] || { echo "!! 提取失败（产物为空）"; exit 1; }

NEW_MD5=$(md5sum "$TMP" | cut -d' ' -f1)
NEW_SZ=$(wc -c < "$TMP")
echo "[2] 新提取: ${NEW_SZ} 字节  md5=$NEW_MD5"

# --- 2) 比对 ---
OLD_MD5="-"
if [ -f "$KIMG" ]; then
  OLD_MD5=$(md5sum "$KIMG" | cut -d' ' -f1)
  echo "[3] 现役镜像: $(wc -c < "$KIMG") 字节  md5=$OLD_MD5"
else
  echo "[3] 现役镜像不存在（将首次安装）"
fi

if [ "$NEW_MD5" = "$OLD_MD5" ]; then
  echo "[4] 结论: 逐字节一致 ✅ 镜像无漂移，无需更新"
  RESULT="SAME"
else
  echo "[4] 结论: 不一致 ⚠️ 本机内核已变化，需要更新虚拟机镜像"
  RESULT="DIFF"
fi

# --- 3) 安装 ---
if [ "$DRY" = "1" ]; then
  echo "[5] --dry 模式：仅比对，不安装"
else
  if [ "$RESULT" = "SAME" ]; then
    echo "[5] 无需安装；仅刷新基线时间戳"
  else
    if [ -f "$KIMG" ]; then
      BK="/data/local/tmp/kernel_Image.bak_$(date +%m%d_%H%M%S)"
      cp -f "$KIMG" "$BK" && echo "[5] 旧镜像已备份 -> $BK"
    fi
    cp -f "$TMP" "$KIMG"
    # 非空 + md5 回读校验
    RB=$(md5sum "$KIMG" | cut -d' ' -f1)
    if [ "$RB" = "$NEW_MD5" ] && [ -s "$KIMG" ]; then
      echo "[5] 安装完成并回读校验通过: md5=$RB"
    else
      echo "!! 安装后回读校验失败（$RB != $NEW_MD5）"; exit 1
    fi
  fi
fi

# --- 3.5) 归档到虚拟机专属存储 images/ ---
IMGARCH=/data/lemon_vm/images
if [ -d "$IMGARCH" ]; then
  AN="kernel_$(echo "$NEW_MD5" | cut -c1-8)_$(date +%Y%m%d).img"
  cp -f "$TMP" "$IMGARCH/$AN" 2>/dev/null
  RB2=$(md5sum "$IMGARCH/$AN" 2>/dev/null | cut -d' ' -f1)
  if [ "$RB2" = "$NEW_MD5" ]; then echo "[3.5] 已归档: $IMGARCH/$AN (md5 校验通过)"
  else echo "[3.5] ⚠️ 归档校验失败（$RB2）"; fi
else
  echo "[3.5] ⚠️ 专属存储未就绪，跳过归档"
fi

# --- 4) 更新基线 ---
mkdir -p "$(dirname "$BASE")"
cat > "$BASE" <<EOB
# 虚拟机环境基线（由 extract_kernel.sh 自动生成，勿手改）
VM_KERNEL_MD5=$NEW_MD5
VM_KERNEL_SIZE=$NEW_SZ
VM_DEV_UNAME=$(uname -r)
VM_BASE_TIME=$(date '+%Y-%m-%d %H:%M:%S')
EOB
echo "[6] 基线已更新: $BASE"
grep -v '^#' "$BASE" | sed 's/^/    /'
echo "EXTRACT_RESULT=$RESULT"
