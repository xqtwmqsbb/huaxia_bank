#!/usr/bin/env bash
HOST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$HOST_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

EXPECTED_IMAGE_ID="sha256:59aba7c0a89136dd96097f3e5497ac2993087ff68516a44859b47eee9a483588"
EXPECTED_IMAGE_SHA="88b066ce3cd371c61e8a2f2d79701794bce29607db3fdda279f8edce0418d939"
IMAGE_ARCHIVE="$IMAGE_DIR/dsv41_v261213.tar.gz"

require_root_host() {
  [[ "$(id -u)" = 0 ]] || { echo 'ERROR: 请在宿主机以 root 运行' >&2; return 1; }
  [[ "$(uname -m)" = aarch64 ]] || { echo 'ERROR: 镜像要求 ARM64/aarch64 主机' >&2; return 1; }
  command -v docker >/dev/null || { echo 'ERROR: 未找到 docker' >&2; return 1; }
  docker info >/dev/null 2>&1 || { echo 'ERROR: docker 不可用（daemon 未启动？）' >&2; return 1; }
}

require_confirmations() {
  if [[ "$CONFIRM_DRIVER_CANN" != "1" || "$CONFIRM_WEIGHTS_W8A8" != "1" ]]; then
    echo 'ERROR: 先确认驱动/CANN 兼容和 W8A8 权重身份，并把 config.env 的 CONFIRM_DRIVER_CANN、CONFIRM_WEIGHTS_W8A8 改为 1' >&2
    return 1
  fi
}

export_env_for_check() {
  export ROOT_DIR P1_IP P2_IP D1_IP D2_IP P1_NIC P2_NIC D1_NIC D2_NIC
  export MODEL_ROOT MODEL_PATH IMAGE IMAGE_DIR CONTAINER_NAME PROXY_PORT EXPECTED_DRIVER
  export CONFIRM_DRIVER_CANN CONFIRM_WEIGHTS_W8A8
}

require_image() {
  local evidence
  evidence="$(mktemp)"
  if ! docker image inspect "$IMAGE" > "$evidence"; then
    rm -f "$evidence"
    echo "ERROR: 镜像不存在: $IMAGE（先执行 host/02_load_image.sh）" >&2
    return 1
  fi
  if ! python3 - "$EXPECTED_IMAGE_ID" "$evidence" <<'PY'
import json, sys
expected = sys.argv[1]
data = json.load(open(sys.argv[2]))
actual = data[0] if isinstance(data, list) else data
if actual.get("Architecture") != "arm64":
    raise SystemExit("ERROR: 镜像架构不是 arm64: " + str(actual.get("Architecture")))
if actual.get("Id") != expected:
    raise SystemExit("ERROR: 镜像 ID 不匹配: " + str(actual.get("Id")))
print("Image ID verified: " + actual["Id"])
PY
  then
    rm -f "$evidence"
    return 1
  fi
  rm -f "$evidence"
}

require_container() {
  local state
  state="$(docker inspect --format '{{.State.Running}}' "$CONTAINER_NAME" 2>/dev/null || true)"
  [[ "$state" = true ]] || { echo "ERROR: 容器不是运行状态: $CONTAINER_NAME" >&2; return 1; }
}
