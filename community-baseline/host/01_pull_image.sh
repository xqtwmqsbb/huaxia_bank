#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

if ! command -v docker >/dev/null 2>&1; then
  echo "ERROR: docker not found" >&2
  exit 1
fi

echo "=== Pulling image: $IMAGE ==="
docker pull "$IMAGE"

echo "=== Image digest ==="
docker image inspect "$IMAGE" --format 'image_id={{.Id}} repo_digests={{.RepoDigests}}'
