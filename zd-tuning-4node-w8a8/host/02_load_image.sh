#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

require_root_host

test -f "$IMAGE_ARCHIVE" || { echo "ERROR: 找不到镜像归档: $IMAGE_ARCHIVE" >&2; exit 1; }

echo "=== Verify archive sha256 ==="
printf '%s  %s\n' "$EXPECTED_IMAGE_SHA" "$IMAGE_ARCHIVE" | sha256sum -c -

echo "=== Load image into docker ==="
docker load -i "$IMAGE_ARCHIVE"

require_image
echo "Loaded $IMAGE into docker."
