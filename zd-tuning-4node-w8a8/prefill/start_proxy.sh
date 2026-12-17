#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

python3 - "$P1_NIC" "$P1_IP" <<'PY'
import fcntl, socket, struct, sys
with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
    info = fcntl.ioctl(sock.fileno(), 0x8915, struct.pack("256s", sys.argv[1].encode()[:15]))
local_ip = socket.inet_ntoa(info[20:24])
if local_ip != sys.argv[2]:
    raise SystemExit(f"本机网卡 {sys.argv[1]} 的 IP 是 {local_ip}，不是 P1_IP={sys.argv[2]}；Proxy 应在 P1 节点容器运行")
PY

unset https_proxy http_proxy
export no_proxy="127.0.0.1,localhost,$P1_IP,$P2_IP,$D1_IP,$D2_IP"

bash "$ROOT_DIR/verify/verify_service.sh" --backends-only

PROXY="/vllm-workspace/vllm-ascend/examples/disaggregated_prefill_v1/load_balance_proxy_server_example.py"
if [ ! -f "$PROXY" ]; then
  PROXY=$(find / -name load_balance_proxy_server_example.py 2>/dev/null | head -1)
fi
if [ -z "${PROXY:-}" ] || [ ! -f "$PROXY" ]; then
  echo "ERROR: 未找到 load_balance_proxy_server_example.py" >&2
  exit 1
fi

echo "Using proxy script: $PROXY"
echo "Proxy: http://$P1_IP:$PROXY_PORT"
exec python3 "$PROXY" \
    --host 0.0.0.0 \
    --port "$PROXY_PORT" \
    --prefiller-hosts "$P1_IP" "$P1_IP" "$P2_IP" "$P2_IP" \
    --prefiller-ports 7100 7101 7100 7101 \
    --decoder-hosts "$D1_IP" "$D1_IP" "$D1_IP" "$D1_IP" "$D2_IP" "$D2_IP" "$D2_IP" "$D2_IP" \
    --decoder-ports 7100 7101 7102 7103 7100 7101 7102 7103
