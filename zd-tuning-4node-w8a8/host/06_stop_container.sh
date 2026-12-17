#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

require_root_host
docker stop -t 60 "$CONTAINER_NAME"
echo "Container stopped and retained: $CONTAINER_NAME"
echo "Restart container: docker start $CONTAINER_NAME"
