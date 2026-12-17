#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

CHAT=0
BACKENDS_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --with-chat) CHAT=1 ;;
    --backends-only) BACKENDS_ONLY=1 ;;
    *) echo "用法: bash verify_service.sh [--with-chat] [--backends-only]" >&2; exit 1 ;;
  esac
done

FAIL=0

check_code() {
  local name="$1" url="$2"
  local code
  code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 "$url" 2>/dev/null || echo 000)
  echo "$name -> $url -> HTTP $code"
  if [ "$code" != "200" ]; then
    FAIL=1
  fi
}

echo "=== 1. Backend /health (4 P + 8 D = 12) ==="
for p in 7100 7101; do
  check_code "Prefill P1 $p" "http://$P1_IP:$p/health"
done
for p in 7100 7101; do
  check_code "Prefill P2 $p" "http://$P2_IP:$p/health"
done
for p in 7100 7101 7102 7103; do
  check_code "Decode D1 $p" "http://$D1_IP:$p/health"
done
for p in 7100 7101 7102 7103; do
  check_code "Decode D2 $p" "http://$D2_IP:$p/health"
done

if [ "$BACKENDS_ONLY" = "0" ]; then
  echo
  echo "=== 2. Proxy ==="
  PROXY_URL="http://$P1_IP:$PROXY_PORT"
  check_code "Proxy healthcheck" "$PROXY_URL/healthcheck"

  echo "--- /v1/models ---"
  MODELS=$(curl -sS --max-time 5 "$PROXY_URL/v1/models" 2>&1 || true)
  echo "$MODELS"
  if echo "$MODELS" | grep -q 'dsv41'; then
    echo "[PASS] /v1/models 包含 dsv41"
  else
    echo "[FAIL] /v1/models 未包含 dsv41"
    FAIL=1
  fi

  if [ "$CHAT" = "1" ]; then
    echo
    echo "=== 3. Chat smoke test ==="
    RESP=$(curl -sS -w '\nHTTP_CODE:%{http_code}' --max-time 120 "$PROXY_URL/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      -d '{
        "model": "dsv41",
        "messages": [{"role": "user", "content": "What is 1 + 1? Answer briefly."}],
        "chat_template_kwargs": {"reasoning_effort": 50},
        "temperature": 0,
        "max_completion_tokens": 1024
      }' 2>&1 || true)
    echo "$RESP"
    if echo "$RESP" | grep -q 'HTTP_CODE:200'; then
      echo "[PASS] chat request HTTP 200"
    else
      echo "[FAIL] chat request failed"
      FAIL=1
    fi
  fi
else
  echo "--- backends-only：跳过 proxy 检查 ---"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "ALL VERIFY PASSED"
else
  echo "VERIFY FAILED"
  exit 1
fi
