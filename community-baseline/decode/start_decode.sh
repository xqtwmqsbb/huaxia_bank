#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

PAIR="${1:-}"
case "$PAIR" in
  pair1)
    D_IP="$PAIR1_DECODE_IP"
    D_NIC="$PAIR1_DECODE_NIC"
    P_IP="$PAIR1_PREFILL_IP"
    ;;
  pair2)
    D_IP="$PAIR2_DECODE_IP"
    D_NIC="$PAIR2_DECODE_NIC"
    P_IP="$PAIR2_PREFILL_IP"
    ;;
  *)
    echo "用法: bash start_decode.sh pair1|pair2" >&2
    exit 1
    ;;
esac

ADDR_OUT="$(ip -4 addr show dev "$D_NIC" 2>/dev/null || true)"
if ! printf '%s\n' "$ADDR_OUT" | grep -q "inet ${D_IP}/"; then
  echo "ERROR: 本机不是 $PAIR 的 Decode 节点（网卡 $D_NIC 上没有 $D_IP）" >&2
  exit 1
fi

if [ ! -f "$ROOT_DIR/common/launch_online_dp.py" ]; then
  echo "ERROR: 缺少 $ROOT_DIR/common/launch_online_dp.py" >&2
  exit 1
fi

export LOCAL_IP="$D_IP"
export LOCAL_NIC="$D_NIC"
export PEER_IP="$P_IP"

cd "$SCRIPT_DIR"
echo "Starting $PAIR Decode: DP8/TP1, dp-address=$D_IP, ports 7100-7107"
exec python3 "$ROOT_DIR/common/launch_online_dp.py" \
    --dp-size 8 \
    --tp-size 1 \
    --pcp-size 1 \
    --dp-size-local 8 \
    --dp-rank-start 0 \
    --dp-address "$D_IP" \
    --dp-rpc-port 12321 \
    --vllm-start-port 7100
