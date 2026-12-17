#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

require_root_host
require_confirmations
export_env_for_check

python3 "$SCRIPT_DIR/check_host.py" --idle-only
require_image

if docker inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
  echo "ERROR: 容器已存在: $CONTAINER_NAME，请先检查或清理（不要盲目覆盖）" >&2
  exit 1
fi

test -f "$MODEL_PATH/config.json" || { echo "ERROR: 权重目录缺少 config.json: $MODEL_PATH" >&2; exit 1; }

docker run -dit \
  --privileged \
  --name "$CONTAINER_NAME" \
  --net=host \
  --ipc=host \
  --shm-size=512g \
  --device /dev/davinci0 \
  --device /dev/davinci1 \
  --device /dev/davinci2 \
  --device /dev/davinci3 \
  --device /dev/davinci4 \
  --device /dev/davinci5 \
  --device /dev/davinci6 \
  --device /dev/davinci7 \
  --device /dev/davinci_manager \
  --device /dev/devmm_svm \
  --device /dev/hisi_hdc \
  -v /usr/local/dcmi:/usr/local/dcmi:ro \
  -v /usr/local/sbin/npu-smi:/usr/local/sbin/npu-smi:ro \
  -v /usr/local/Ascend/driver/lib64:/usr/local/Ascend/driver/lib64:ro \
  -v /usr/local/Ascend/driver/version.info:/usr/local/Ascend/driver/version.info:ro \
  -v /etc/ascend_install.info:/etc/ascend_install.info:ro \
  -v /usr/local/Ascend/driver/tools/hccn_tool:/usr/local/Ascend/driver/tools/hccn_tool:ro \
  -v /etc/hccn.conf:/etc/hccn.conf:ro \
  -v "$MODEL_PATH:$MODEL_PATH:ro" \
  -v "$ROOT_DIR:$ROOT_DIR" \
  -w "$ROOT_DIR" \
  "$IMAGE" bash

docker inspect "$CONTAINER_NAME" >/dev/null
echo "Container created: $CONTAINER_NAME"
echo "进入容器: docker exec -it $CONTAINER_NAME bash"
