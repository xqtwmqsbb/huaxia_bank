#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

LB_PORT="${LB_PORT:-3000}"
LB_URL="http://$PAIR1_PREFILL_IP:$LB_PORT"
TAG="${TAG:-baseline_4node}"
FORCE="${FORCE:-0}"
MATRIX="${MATRIX:-full}"
RESULT_ROOT="${RESULT_ROOT:-$ROOT_DIR/bench_results}"
RUN_ROOT="$RESULT_ROOT/$TAG"

if ! command -v vllm >/dev/null 2>&1; then
  echo "ERROR: 当前环境找不到 vllm 命令；请在已运行的模型容器里执行本脚本。" >&2
  exit 1
fi
if ! command -v curl >/dev/null 2>&1; then
  echo "ERROR: 当前环境找不到 curl。" >&2
  exit 1
fi

if [ "$MATRIX" = "full" ]; then
  MATRIX_CASES=(
    "dialogue_2k2k:1 8 32 64"
    "rag_35k_15k:1 8 32 64"
    "contract_16k4k:1 8 32"
    "doc_16k8k:1 8 32"
    "coding_64k05k:1 8 16 32"
    "long128k_1k:1"
    "long128k_4k:1"
  )
elif [ "$MATRIX" = "quick" ]; then
  MATRIX_CASES=(
    "dialogue_2k2k:1 32"
    "coding_64k05k:1"
    "long128k_1k:1"
  )
else
  echo "ERROR: MATRIX 只能是 full 或 quick" >&2
  exit 1
fi

mkdir -p "$RUN_ROOT"

LB_PID=""
cleanup() {
  if [ -n "$LB_PID" ]; then
    echo "[cleanup] stopping load balancer pid=$LB_PID"
    kill "$LB_PID" 2>/dev/null || true
    wait "$LB_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

echo "=== [1/4] 检查服务与两个 Proxy ==="
for url in "http://$PAIR1_PREFILL_IP:$PROXY_PORT/v1/models" "http://$PAIR2_PREFILL_IP:$PROXY_PORT/v1/models"; do
  if ! curl -fsS --max-time 5 "$url" 2>/dev/null | grep -q 'dsv41'; then
    echo "ERROR: 服务不可用或模型名不是 dsv41: $url" >&2
    exit 1
  fi
done
bash "$ROOT_DIR/verify/verify_service.sh" all --backends-only

echo
echo "=== [2/4] 检查/启动双 Proxy 负载均衡 $LB_URL ==="
if curl -fsS --max-time 3 "$LB_URL/v1/models" >/dev/null 2>&1; then
  echo "检测到负载均衡已在运行，直接使用: $LB_URL"
else
  echo "未检测到负载均衡，后台启动 bench/start_lb.sh ..."
  nohup bash "$SCRIPT_DIR/start_lb.sh" > "$RUN_ROOT/lb.log" 2>&1 &
  LB_PID=$!
  LB_OK=0
  for _ in $(seq 1 30); do
    sleep 1
    if curl -fsS --max-time 3 "$LB_URL/v1/models" >/dev/null 2>&1; then
      LB_OK=1
      break
    fi
    if ! kill -0 "$LB_PID" 2>/dev/null; then
      break
    fi
  done
  if [ "$LB_OK" != "1" ]; then
    echo "ERROR: 负载均衡启动失败，查看日志: $RUN_ROOT/lb.log" >&2
    cat "$RUN_ROOT/lb.log" >&2 || true
    exit 1
  fi
  echo "负载均衡启动成功: $LB_URL"
fi

TOTAL=$(for item in "${MATRIX_CASES[@]}"; do
  concs="${item#*:}"
  for _c in $concs; do echo x; done
done | wc -l | tr -d ' ')
TOTAL=$((TOTAL + 0))

echo
echo "=== [3/4] 开始 4 机聚合压测 (matrix=$MATRIX, total=$TOTAL 个点, tag=$TAG) ==="
echo "结果目录: $RUN_ROOT"
echo "说明: 已完成的点会自动跳过；FORCE=1 可强制重跑全部。"

IDX=0
FAILED=0
for item in "${MATRIX_CASES[@]}"; do
  scenario="${item%%:*}"
  concs="${item#*:}"
  for conc in $concs; do
    IDX=$((IDX + 1))
    case_dir="$RUN_ROOT/$scenario/c$conc"
    echo
    echo ">>> [$IDX/$TOTAL] $scenario concurrency=$conc"
    if [ "$FORCE" != "1" ] && [ -d "$case_dir" ]; then
      if python3 - "$case_dir" <<'PY'
import glob, json, os, sys
files = sorted(glob.glob(os.path.join(sys.argv[1], "*.json")), key=os.path.getmtime)
if not files:
    raise SystemExit(1)
data = json.load(open(files[-1]))
raise SystemExit(0 if data.get("completed", 0) > 0 and data.get("failed", 0) == 0 else 1)
PY
      then
        echo "[SKIP] 已有成功结果: $case_dir (FORCE=1 可重跑)"
        continue
      fi
    fi
    if [ "$FORCE" = "1" ]; then
      rm -rf "$case_dir"
    fi
    mkdir -p "$case_dir"
    if ! RESULT_DIR="$case_dir" BASE_URL="$LB_URL" TAG="$TAG" \
      bash "$SCRIPT_DIR/run_bench.sh" "$scenario" "$conc" 2>&1 | tee "$case_dir/run.log"; then
      echo "[ERROR] $scenario c$conc 压测失败，详见 $case_dir/run.log" >&2
      FAILED=1
    fi
  done
done

echo
echo "=== [4/4] 汇总结果 ==="
python3 "$SCRIPT_DIR/collect_results.py" "$RUN_ROOT"

echo
if [ "$FAILED" = "0" ]; then
  echo "ALL BENCHMARKS COMPLETED. Summary: $RUN_ROOT/summary.csv"
else
  echo "部分压测点失败，请检查各案例 run.log。Summary: $RUN_ROOT/summary.csv" >&2
  exit 1
fi
