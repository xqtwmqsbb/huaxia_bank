#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

SCENARIO="${1:-}"
CONC="${2:-}"
if [ -z "$SCENARIO" ] || [ -z "$CONC" ]; then
  echo "用法: bash bench/run_bench.sh <scenario> <concurrency>" >&2
  echo "scenario: dialogue_2k2k | rag_35k_15k | contract_16k4k | doc_16k8k | coding_64k05k | long128k_1k | long128k_4k" >&2
  echo "可选环境变量: BASE_URL, TAG, NUM_PROMPTS, NUM_WARMUPS, SEED, RESULT_ROOT" >&2
  exit 1
fi
if ! [[ "$CONC" =~ ^[0-9]+$ ]] || [ "$CONC" -lt 1 ]; then
  echo "ERROR: concurrency 必须是正整数" >&2
  exit 1
fi

case "$SCENARIO" in
  dialogue_2k2k)     IN_LEN=2048;  OUT_LEN=2048 ;;
  rag_35k_15k)       IN_LEN=3584;  OUT_LEN=1536 ;;
  contract_16k4k)    IN_LEN=16384; OUT_LEN=4096 ;;
  doc_16k8k)         IN_LEN=16384; OUT_LEN=8192 ;;
  coding_64k05k)     IN_LEN=65536; OUT_LEN=512 ;;
  long128k_1k)       IN_LEN=131072; OUT_LEN=1024 ;;
  long128k_4k)       IN_LEN=131072; OUT_LEN=4096 ;;
  *)
    echo "ERROR: 未知场景 $SCENARIO" >&2
    exit 1
    ;;
esac

LB_PORT="${LB_PORT:-3000}"
BASE_URL="${BASE_URL:-http://$PAIR1_PREFILL_IP:$LB_PORT}"
TAG="${TAG:-community_baseline}"
NUM_PROMPTS="${NUM_PROMPTS:-$((CONC * 4))}"
NUM_WARMUPS="${NUM_WARMUPS:-5}"
SEED="${SEED:-1024}"
RESULT_ROOT="${RESULT_ROOT:-$ROOT_DIR/bench_results}"
RUN_ID="$(date +%Y%m%d-%H%M%S)"
RESULT_DIR="${RESULT_DIR:-$RESULT_ROOT/$TAG/${SCENARIO}_c${CONC}_${RUN_ID}}"

if ! command -v vllm >/dev/null 2>&1; then
  echo "ERROR: 当前环境找不到 vllm 命令；请在已运行的模型容器里执行，或安装与镜像相同的 vLLM 版本。" >&2
  exit 1
fi

mkdir -p "$RESULT_DIR"

unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY

echo "Scenario=$SCENARIO input=$IN_LEN output=$OUT_LEN concurrency=$CONC"
echo "BASE_URL=$BASE_URL"
echo "TAG=$TAG num_prompts=$NUM_PROMPTS num_warmups=$NUM_WARMUPS seed=$SEED"
echo "RESULT_DIR=$RESULT_DIR"

vllm bench serve \
  --backend openai-chat \
  --base-url "$BASE_URL" \
  --endpoint /v1/chat/completions \
  --model dsv41 \
  --tokenizer "$MODEL_PATH" \
  --trust-remote-code \
  --temperature 0 \
  --percentile-metrics ttft,tpot,itl,e2el \
  --metric-percentiles 90,95,99 \
  --dataset-name random \
  --random-input-len "$IN_LEN" \
  --random-output-len "$OUT_LEN" \
  --ignore-eos \
  --num-warmups "$NUM_WARMUPS" \
  --num-prompts "$NUM_PROMPTS" \
  --max-concurrency "$CONC" \
  --seed "$SEED" \
  --save-result \
  --result-dir "$RESULT_DIR"

echo
echo "=== Result summary ==="
python3 "$SCRIPT_DIR/summarize.py" "$RESULT_DIR" || true
