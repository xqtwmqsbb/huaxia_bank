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

test -f "$ROOT_DIR/config/meta.conf" || { echo "ERROR: 缺少 $ROOT_DIR/config/meta.conf，请先在宿主机执行 host/00_prepare.sh" >&2; exit 1; }

MEMCACHE_INSTALL_PATH="$(python3 -m pip show memcache_hybrid | awk '/^Location:/ {print $2}')"
MEMFABRIC_INSTALL_PATH="$(python3 -m pip show memfabric_hybrid | awk '/^Location:/ {print $2}')"
export LD_LIBRARY_PATH="$MEMCACHE_INSTALL_PATH/memcache_hybrid/lib:$MEMFABRIC_INSTALL_PATH/memfabric_hybrid/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}:/usr/local/lib/"
export MMC_META_CONFIG_PATH="$ROOT_DIR/config/meta.conf"

echo "Starting MetaService on $P1_IP:5000 (config-store 6001, metrics 8000)"
exec python3 -c 'from memcache_hybrid import MetaService; MetaService.main()'
