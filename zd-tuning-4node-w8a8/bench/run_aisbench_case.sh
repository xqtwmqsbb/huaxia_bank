#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

INPUT_LEN="${1:-}"
MODE="${2:-}"
CONC="${3:-}"
if [ -z "$INPUT_LEN" ] || [ -z "$MODE" ] || [ -z "$CONC" ]; then
  echo "用法: bash bench/run_aisbench_case.sh <input_len> <miss|hit> <concurrency> [num_prompts]" >&2
  echo "示例: bash bench/run_aisbench_case.sh 32768 miss 1" >&2
  exit 1
fi
if [ "$MODE" != "miss" ] && [ "$MODE" != "hit" ]; then
  echo "ERROR: mode 只能是 miss 或 hit" >&2
  exit 1
fi
if ! [[ "$CONC" =~ ^[0-9]+$ ]] || [ "$CONC" -lt 1 ]; then
  echo "ERROR: concurrency 必须是正整数" >&2
  exit 1
fi

OUTPUT_LEN="${OUTPUT_LEN:-1024}"
NUM_PROMPTS="${4:-${NUM_PROMPTS:-$((CONC * 2 < 8 ? 8 : CONC * 2))}}"
BLOCK_SIZE="${BLOCK_SIZE:-128}"
PREFIX_RATIO="${PREFIX_RATIO:-0.9}"
NUM_WARMUPS="${NUM_WARMUPS:-1}"
TAG="${TAG:-w8a8_zd_4node}"
AISBENCH_IMAGE="${AISBENCH_IMAGE:-ghcr.io/aisbench/aisbench_benchmark:v3.1-20261013-master-openeuler24.03-py311-aarch64}"
AIS_ROOT="${AIS_ROOT:-/art/aisbench}"
RESULT_ROOT="$AIS_ROOT/results"
CONFIG_DIR="$AIS_ROOT/configs"
RESULT_DIR="$RESULT_ROOT/$TAG/${INPUT_LEN}_${MODE}_c${CONC}"

if [ "$MODE" = "miss" ]; then
  PREFIX_LEN=0
else
  PREFIX_LEN=$(python3 - "$INPUT_LEN" "$PREFIX_RATIO" "$BLOCK_SIZE" <<'PY'
import math, sys
in_len = int(sys.argv[1]); ratio = float(sys.argv[2]); block = int(sys.argv[3])
print(int(math.floor((in_len * ratio) / block)) * block)
PY
)
fi

command -v docker >/dev/null 2>&1 || { echo "ERROR: 本脚本需在宿主机 Docker 环境运行" >&2; exit 1; }
docker image inspect "$AISBENCH_IMAGE" >/dev/null 2>&1 || { echo "ERROR: 未找到 AISBench 镜像 $AISBENCH_IMAGE" >&2; exit 1; }
test -d "$MODEL_PATH" || { echo "ERROR: MODEL_PATH 不存在: $MODEL_PATH" >&2; exit 1; }

mkdir -p "$CONFIG_DIR" "$RESULT_DIR"
CONFIG_FILE="$CONFIG_DIR/${TAG}_${INPUT_LEN}_${MODE}_c${CONC}.py"
python3 "$SCRIPT_DIR/gen_aisbench_config.py" \
  --output "$CONFIG_FILE" \
  --input-len "$INPUT_LEN" \
  --output-len "$OUTPUT_LEN" \
  --prefix-len "$PREFIX_LEN" \
  --request-count "$NUM_PROMPTS" \
  --batch-size "$CONC" \
  --host "$P1_IP" \
  --port "$PROXY_PORT" \
  --model dsv41 \
  --model-path "$MODEL_PATH" \
  --work-dir "$RESULT_DIR" \
  --abbr "dsv41_${INPUT_LEN}_${MODE}_c${CONC}"

echo "AISBench case: input=$INPUT_LEN output=$OUTPUT_LEN mode=$MODE prefix_len=$PREFIX_LEN concurrency=$CONC prompts=$NUM_PROMPTS"
echo "Target: http://$P1_IP:$PROXY_PORT model=dsv41"
echo "Config: $CONFIG_FILE"
echo "Result dir: $RESULT_DIR"

set +e
docker run --rm --net=host \
  -v "$MODEL_PATH:$MODEL_PATH:ro" \
  -v "$AIS_ROOT:$AIS_ROOT" \
  "$AISBENCH_IMAGE" \
  bash -lc "ais_bench '$CONFIG_FILE' -m perf --num-warmups '$NUM_WARMUPS' -w '$RESULT_DIR' --debug" \
  2>&1 | tee "$RESULT_DIR/aisbench.log"
rc=${PIPESTATUS[0]}
set -e

if [ "$rc" = "0" ]; then
  touch "$RESULT_DIR/.done"
  echo "Finished: $RESULT_DIR"
else
  echo "ERROR: AISBench failed (rc=$rc), see $RESULT_DIR/aisbench.log" >&2
  exit "$rc"
fi
