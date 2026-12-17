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
    echo "用法: bash start_proxy.sh pair1|pair2" >&2
    exit 1
    ;;
esac

ADDR_OUT="$(ip -4 addr show dev "$P_NIC" 2>/dev/null || true)"
if ! printf '%s\n' "$ADDR_OUT" | grep -q "inet ${P_IP}/"; then
  echo "ERROR: 本机不是 $PAIR 的 Prefill 节点，Proxy 应在 $P_IP 上启动" >&2
  exit 1
fi

CANDIDATE="/vllm-workspace/vllm-ascend/examples/disaggregated_prefill_v1/load_balance_proxy_server_example.py"
if [ -f "$CANDIDATE" ]; then
  PROXY="$CANDIDATE"
else
  PROXY=$(find / -name load_balance_proxy_server_example.py 2>/dev/null | head -1)
fi
if [ -z "${PROXY:-}" ] || [ ! -f "$PROXY" ]; then
  echo "ERROR: 未找到 load_balance_proxy_server_example.py" >&2
  exit 1
fi

echo "Using proxy script: $PROXY"
echo "Proxy: http://$P_IP:$PROXY_PORT ($PAIR)"
echo "Prefill endpoints: $P_IP:7100,7101"
echo "Decode endpoints: $D_IP:7100-7107"

exec python3 "$PROXY" \
    --host 0.0.0.0 \
    --port "$PROXY_PORT" \
    --prefiller-hosts "$P_IP" "$P_IP" \
    --prefiller-ports 7100 7101 \
    --decoder-hosts "$D_IP" "$D_IP" "$D_IP" "$D_IP" "$D_IP" "$D_IP" "$D_IP" "$D_IP" \
    --decoder-ports 7100 7101 7102 7103 7104 7105 7106 7107
