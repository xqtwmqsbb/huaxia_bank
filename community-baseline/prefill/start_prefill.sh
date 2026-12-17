#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

PAIR="${1:-}"
case "$PAIR" in
  pair1)
    P_IP="$PAIR1_PREFILL_IP"
    P_NIC="$PAIR1_PREFILL_NIC"
    D_IP="$PAIR1_DECODE_IP"
    ;;
  pair2)
    P_IP="$PAIR2_PREFILL_IP"
    P_NIC="$PAIR2_PREFILL_NIC"
    D_IP="$PAIR2_DECODE_IP"
    ;;
  *)
    echo "用法: bash start_prefill.sh pair1|pair2" >&2
    exit 1
    ;;
esac

ADDR_OUT="$(ip -4 addr show dev "$P_NIC" 2>/dev/null || true)"
if ! printf '%s\n' "$ADDR_OUT" | grep -q "inet ${P_IP}/"; then
  echo "ERROR: 本机不是 $PAIR 的 Prefill 节点（网卡 $P_NIC 上没有 $P_IP）" >&2
  exit 1
fi

if [ ! -f "$ROOT_DIR/common/launch_online_dp.py" ]; then
  echo "ERROR: 缺少 $ROOT_DIR/common/launch_online_dp.py" >&2
  exit 1
fi

export LOCAL_IP="$P_IP"
export LOCAL_NIC="$P_NIC"
export PEER_IP="$D_IP"

cd "$SCRIPT_DIR"
echo "Starting $PAIR Prefill: DP2/TP1/PCP4, dp-address=$P_IP, ports 7100-7101"
exec python3 "$ROOT_DIR/common/launch_online_dp.py" \
    --dp-size 2 \
    --tp-size 1 \
    --pcp-size 4 \
    --dp-size-local 2 \
    --dp-rank-start 0 \
    --dp-address "$P_IP" \
    --dp-rpc-port 12321 \
    --vllm-start-port 7100
