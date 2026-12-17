#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

LB_PORT="${LB_PORT:-3000}"

exec python3 "$SCRIPT_DIR/lb_proxy.py" \
    --host 0.0.0.0 \
    --port "$LB_PORT" \
    --upstreams "http://$PAIR1_PREFILL_IP:$PROXY_PORT" "http://$PAIR2_PREFILL_IP:$PROXY_PORT"
