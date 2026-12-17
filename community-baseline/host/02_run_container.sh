#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

CONTAINER_NAME="dsv41-baseline"

detect_role() {
  local ips
  ips=" $(hostname -I 2>/dev/null || true) "
  case "$ips" in
    *" $PAIR1_PREFILL_IP "*) echo "pair1:prefill" ;;
    *" $PAIR1_DECODE_IP "*) echo "pair1:decode" ;;
    *" $PAIR2_PREFILL_IP "*) echo "pair2:prefill" ;;
    *" $PAIR2_DECODE_IP "*) echo "pair2:decode" ;;
    *) echo "unknown" ;;
  esac
}

ROLE="$(detect_role)"
if [ "$ROLE" = "unknown" ]; then
  echo "ERROR: 本机 IP 与 config.env 中 4 个 IP 都不匹配" >&2
  exit 1
fi

if [ ! -d "$MODEL_PATH" ]; then
  echo "ERROR: 模型目录不存在: $MODEL_PATH" >&2
  exit 1
fi

if docker ps -a --format '{{.Names}}' | grep -qx "$CONTAINER_NAME"; then
  echo "ERROR: 已存在容器 $CONTAINER_NAME，请先处理（docker rm -f $CONTAINER_NAME）" >&2
  exit 1
fi

PAIR="${ROLE%%:*}"
PART="${ROLE##*:}"
echo "role=$ROLE"
echo "script root in container: $ROOT_DIR"
if [ "$PART" = "prefill" ]; then
  echo "启动后请执行: bash $ROOT_DIR/prefill/start_prefill.sh $PAIR"
else
  echo "启动后请执行: bash $ROOT_DIR/decode/start_decode.sh $PAIR"
fi

docker run --rm -it \
  -e ASCEND_VISIBLE_DEVICES=0-7 \
  --name "$CONTAINER_NAME" \
  --net=host \
  --ipc=host \
  --shm-size=512g \
  -v /usr/local/Ascend/driver/tools/hccn_tool:/usr/local/Ascend/driver/tools/hccn_tool \
  -v /etc/hccn.conf:/etc/hccn.conf \
  -v "$MODEL_ROOT:$MODEL_ROOT" \
  -v "$ROOT_DIR:$ROOT_DIR" \
  "$IMAGE" bash
