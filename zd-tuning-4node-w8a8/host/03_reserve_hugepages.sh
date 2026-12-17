#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

require_root_host
export_env_for_check

python3 "$SCRIPT_DIR/check_host.py" --idle-only
ROOT_DIR="$ROOT_DIR" python3 "$SCRIPT_DIR/reserve_hugepages.py"
