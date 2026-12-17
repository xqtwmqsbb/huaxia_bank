#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

FAIL=0
pass() { echo "[PASS] $*"; }
fail() { echo "[FAIL] $*"; FAIL=1; }

detect_role() {
  local ips
  ips=" $(hostname -I 2>/dev/null || true) "
  case "$ips" in
    *" $PAIR1_PREFILL_IP "*) echo "pair1:prefill" ;;
    *" $PAIR1_DECODE_IP "*) echo "pair1:decode" ;;
    *" $PAIR2_PREFILL_IP "*) echo "pair2:prefill" ;;
    *" $PAIR2_DECODE_IP "*) echo "pair2:decode" ;;
    *) echo "unknown" ;;
  esac
}

echo "=== 1. 主机信息 ==="
hostname
hostname -I
uname -m

ROLE="$(detect_role)"
echo "detected role: $ROLE"
if [ "$ROLE" = "unknown" ]; then
  fail "本机 IP 与 config.env 中 4 个 IP 都不匹配"
else
  pass "role=$ROLE"
fi

if [ "$ROLE" != "unknown" ]; then
  PAIR="${ROLE%%:*}"
  PART="${ROLE##*:}"
  if [ "$PAIR" = "pair1" ]; then
    if [ "$PART" = "prefill" ]; then
      LOCAL_IP="$PAIR1_PREFILL_IP"; LOCAL_NIC="$PAIR1_PREFILL_NIC"; PEER_IP="$PAIR1_DECODE_IP"
    else
      LOCAL_IP="$PAIR1_DECODE_IP"; LOCAL_NIC="$PAIR1_DECODE_NIC"; PEER_IP="$PAIR1_PREFILL_IP"
    fi
  else
    if [ "$PART" = "prefill" ]; then
      LOCAL_IP="$PAIR2_PREFILL_IP"; LOCAL_NIC="$PAIR2_PREFILL_NIC"; PEER_IP="$PAIR2_DECODE_IP"
    else
      LOCAL_IP="$PAIR2_DECODE_IP"; LOCAL_NIC="$PAIR2_DECODE_NIC"; PEER_IP="$PAIR2_PREFILL_IP"
    fi
  fi

  echo
  echo "=== 2. 服务网 IP / 网卡 / 四机连通性 ==="
  ADDR_OUT="$(ip -4 addr show dev "$LOCAL_NIC" 2>/dev/null || true)"
  if printf '%s\n' "$ADDR_OUT" | grep -q "inet ${LOCAL_IP}/"; then
    pass "网卡 $LOCAL_NIC 上存在 $LOCAL_IP"
  else
    fail "网卡 $LOCAL_NIC 上没有 $LOCAL_IP（请检查 config.env）"
  fi

  for ip in "$PAIR1_PREFILL_IP" "$PAIR1_DECODE_IP" "$PAIR2_PREFILL_IP" "$PAIR2_DECODE_IP"; do
    if [ "$ip" = "$LOCAL_IP" ]; then
      continue
    fi
    if ping -c 2 -W 2 "$ip" >/dev/null 2>&1; then
      pass "ping $ip 成功"
    else
      fail "ping $ip 失败"
    fi
  done
fi

echo
echo "=== 3. NPU / 驱动检查 ==="
npu-smi info 2>/dev/null | sed -n '1,30p' || true
NPUSMI_OUT="$(npu-smi info 2>/dev/null || true)"
if printf '%s\n' "$NPUSMI_OUT" | grep -q '910B3'; then
  pass "npu-smi 识别到 910B3"
else
  fail "npu-smi 未识别到 910B3"
fi
for i in 0 1 2 3 4 5 6 7; do
  if [ -e "/dev/davinci$i" ]; then
    pass "存在 /dev/davinci$i"
  else
    fail "缺少 /dev/davinci$i"
  fi
done
if [ -f /usr/local/Ascend/driver/version.info ]; then
  echo "--- driver version.info ---"
  sed -n '1,8p' /usr/local/Ascend/driver/version.info
else
  fail "缺少 /usr/local/Ascend/driver/version.info"
fi

echo
echo "=== 4. 主机内存 / 磁盘 ==="
free -g || true
if [ -d "$MODEL_ROOT" ]; then
  df -h "$MODEL_ROOT" || true
else
  fail "MODEL_ROOT 不存在: $MODEL_ROOT"
fi

echo
echo "=== 5. 模型检查（W4A8） ==="
if [ -d "$MODEL_PATH" ]; then
  pass "模型目录存在: $MODEL_PATH"
else
  fail "模型目录不存在: $MODEL_PATH"
fi
if echo "$MODEL_PATH" | grep -qi 'w4a8'; then
  pass "模型路径名包含 w4a8"
else
  fail "模型路径名不包含 w4a8，请确认权重类型"
fi
for f in config.json quant_model_description.json; do
  if [ -f "$MODEL_PATH/$f" ]; then
    pass "存在 $f"
  else
    fail "缺少 $MODEL_PATH/$f"
  fi
done
if ls "$MODEL_PATH"/*index.json >/dev/null 2>&1; then
  pass "存在权重 index 文件"
else
  fail "缺少权重 index 文件"
fi
if [ -f "$MODEL_PATH/config.json" ]; then
  grep -nE '"model_type"|"architectures"' "$MODEL_PATH/config.json" || true
fi
if [ -f "$MODEL_PATH/config.json" ] && [ -f "$MODEL_PATH/quant_model_description.json" ]; then
  md5sum "$MODEL_PATH/config.json" "$MODEL_PATH/quant_model_description.json"
fi

echo
echo "=== 6. Docker / 镜像检查 ==="
if command -v docker >/dev/null 2>&1; then
  if docker image inspect "$IMAGE" >/dev/null 2>&1; then
    pass "镜像已存在: $IMAGE"
  else
    echo "[WARN] 镜像未拉取: $IMAGE（下一步执行 host/01_pull_image.sh）"
  fi
else
  fail "未找到 docker"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "ALL PRECHECK PASSED"
else
  echo "PRECHECK FAILED"
  exit 1
fi
