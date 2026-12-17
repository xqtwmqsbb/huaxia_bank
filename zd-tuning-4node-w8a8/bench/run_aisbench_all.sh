#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

INPUTS="${INPUTS:-32768 65536 131072}"
MODES="${MODES:-miss hit}"
CONCURRENCIES="${CONCURRENCIES:-1 8 16 32 64}"
TAG="${TAG:-w8a8_zd_4node}"

echo "AISBench matrix: inputs=[$INPUTS] modes=[$MODES] concurrency=[$CONCURRENCIES] tag=$TAG"
echo "For clean miss/hit isolation, restart model services between mode groups if needed."

for input_len in $INPUTS; do
  for mode in $MODES; do
    for conc in $CONCURRENCIES; do
      echo
      echo "==================== input=$input_len mode=$mode conc=$conc ===================="
      if bash "$SCRIPT_DIR/run_aisbench_case.sh" "$input_len" "$mode" "$conc"; then
        echo "[PASS] input=$input_len mode=$mode conc=$conc"
      else
        echo "[FAIL] input=$input_len mode=$mode conc=$conc" >&2
      fi
    done
  done
done

echo
echo "All cases finished. Check logs under /art/aisbench/results/$TAG/"
