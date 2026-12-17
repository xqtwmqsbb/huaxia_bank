#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

mkdir -p "$ROOT_DIR/config" "$ROOT_DIR/logs"

cat > "$ROOT_DIR/config/meta.conf" <<EOF
ock.mmc.meta_service_url = tcp://$P1_IP:5000
ock.mmc.meta_service.config_store_url = tcp://$P1_IP:6000
ock.mmc.meta_service.metrics_url = http://$P1_IP:8000
ock.mmc.log_level = info
ock.mmc.evict_threshold_high = 70
ock.mmc.evict_threshold_low = 60
EOF

cat > "$ROOT_DIR/config/mmc-local.conf" <<EOF
ock.mmc.meta_service_url = tcp://$P1_IP:5000
ock.mmc.local_service.config_store_url = tcp://$P1_IP:6001
ock.mmc.log_level = info
ock.mmc.local_service.world_size = 1024
ock.mmc.local_service.protocol = device_rdma
ock.mmc.local_service.dram.size = 50GB
ock.mmc.local_service.max.dram.size = 1024GB
ock.mmc.local_service.storage.enabled = false
EOF

echo "Prepared config files:"
echo "  $ROOT_DIR/config/meta.conf"
echo "  $ROOT_DIR/config/mmc-local.conf"
echo "  (P1_IP=$P1_IP P2_IP=$P2_IP D1_IP=$D1_IP D2_IP=$D2_IP)"
