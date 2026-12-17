#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

ROLE="${1:-}"
case "$ROLE" in
  d1)
    LOCAL_IP="$D1_IP"
    LOCAL_NIC="$D1_NIC"
    DP_RANK_START=0
    ;;
  d2)
    LOCAL_IP="$D2_IP"
    LOCAL_NIC="$D2_NIC"
    DP_RANK_START=4
    ;;
  *)
    echo "用法: bash start_decode.sh d1|d2" >&2
    exit 1
    ;;
esac

python3 - "$LOCAL_NIC" "$LOCAL_IP" "$P1_IP" <<'PY'
import fcntl, socket, struct, sys
with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
    info = fcntl.ioctl(sock.fileno(), 0x8915, struct.pack("256s", sys.argv[1].encode()[:15]))
local_ip = socket.inet_ntoa(info[20:24])
if local_ip != sys.argv[2]:
    raise SystemExit(f"本机网卡 {sys.argv[1]} 的 IP 是 {local_ip}，不是期望的 {sys.argv[2]}")
for port in (5000, 6001, 8000):
    with socket.create_connection((sys.argv[3], port), timeout=5):
        pass
print("Local IP/nic OK; MetaService ports 5000/6001/8000 are reachable.")
PY

export LOCAL_IP LOCAL_NIC
cd "$SCRIPT_DIR"
echo "Starting Decode $ROLE (DP8/TP2, local 4 ranks, rank-start=$DP_RANK_START, dp-address=$D1_IP)"
exec python3 "$ROOT_DIR/common/launch_online_dp.py" \
    --template ./run_dp_template.sh \
    --dp-size 8 \
    --tp-size 2 \
    --pcp-size 1 \
    --dp-size-local 4 \
    --dp-rank-start "$DP_RANK_START" \
    --dp-address "$D1_IP" \
    --dp-rpc-port 12321 \
    --vllm-start-port 7100
