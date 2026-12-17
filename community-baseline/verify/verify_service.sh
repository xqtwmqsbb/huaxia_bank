#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

TARGET="pair1"
CHAT=0
BACKENDS_ONLY=0
for arg in "$@"; do
  case "$arg" in
    pair1|pair2|all) TARGET="$arg" ;;
    --with-chat) CHAT=1 ;;
    --backends-only) BACKENDS_ONLY=1 ;;
    *) echo "用法: bash verify_service.sh [pair1|pair2|all] [--with-chat] [--backends-only]" >&2; exit 1 ;;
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

verify_pair() {
  local pair="$1"
  local P_IP D_IP
  case "$pair" in
    pair1) P_IP="$PAIR1_PREFILL_IP"; D_IP="$PAIR1_DECODE_IP" ;;
    pair2) P_IP="$PAIR2_PREFILL_IP"; D_IP="$PAIR2_DECODE_IP" ;;
    *) echo "ERROR: unknown pair $pair" >&2; return 1 ;;
  esac

  echo
  echo "==================== $pair ===================="
  echo "=== 1. Backend /health ==="
  for p in 7100 7101; do
    check_code "Prefill($pair) $p" "http://$P_IP:$p/health"
  done
  for p in 7100 7101 7102 7103 7104 7105 7106 7107; do
    check_code "Decode($pair) $p" "http://$D_IP:$p/health"
  done

  if [ "$BACKENDS_ONLY" = "1" ]; then
    echo "--- backends-only：跳过 proxy 检查 ---"
    return 0
  fi

  echo
  echo "=== 2. Proxy ==="
  local PROXY_URL="http://$P_IP:$PROXY_PORT"
  check_code "Proxy($pair) healthcheck" "$PROXY_URL/healthcheck"

  echo "--- /v1/models ---"
  local MODELS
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
    local RESP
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
}

case "$TARGET" in
  pair1|pair2) verify_pair "$TARGET" ;;
  all) verify_pair pair1; verify_pair pair2 ;;
  *) echo "用法: bash verify_service.sh [pair1|pair2|all] [--with-chat] [--backends-only]" >&2; exit 1 ;;
esac

echo
if [ "$FAIL" -eq 0 ]; then
  echo "ALL VERIFY PASSED"
else
  echo "VERIFY FAILED"
  exit 1
fi
