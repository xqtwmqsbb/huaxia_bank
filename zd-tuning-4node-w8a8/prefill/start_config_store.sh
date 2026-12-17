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
    raise SystemExit(f"本机网卡 {sys.argv[1]} 的 IP 是 {local_ip}，不是 P1_IP={sys.argv[2]}；本脚本应在 P1 节点容器运行")
PY

exec python3 - "$P1_IP" <<'PY'
import signal, sys
from memfabric_hybrid import create_config_store

result = create_config_store(f"tcp://{sys.argv[1]}:6001")
print(f"MemFabric config store: rc={result}", flush=True)
if result != 0:
    raise SystemExit(result)
signal.pause()
PY
