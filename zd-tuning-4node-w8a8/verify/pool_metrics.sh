#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

for host in "$P1_IP" "$P2_IP"; do
  for port in 7100 7101; do
    printf '\nPrefill %s:%s\n' "$host" "$port"
    metrics="$(curl --noproxy '*' --connect-timeout 5 --max-time 15 -fsS "http://$host:$port/metrics")"
    if ! grep -E 'external_prefix_cache_(hits|queries)_total' <<< "$metrics"; then
      echo 'External-prefix counters are not present yet; this does not prove a pool hit.'
    fi
  done
done

printf '\nMetaService %s:8000\n' "$P1_IP"
metrics="$(curl --noproxy '*' --connect-timeout 5 --max-time 15 -fsS "http://$P1_IP:8000/metrics")"
if ! grep -E 'memcache_get_hits_dram_total|get_hits_ssd_total|rewarm_total' <<< "$metrics"; then
  echo 'Memcache counters are not present yet; this does not prove a pool hit.'
fi
