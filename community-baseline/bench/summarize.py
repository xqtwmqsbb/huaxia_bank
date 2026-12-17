#!/usr/bin/env python3
"""Print key metrics from vllm bench serve result JSON."""

import glob
import json
import os
import sys


def main():
    if len(sys.argv) < 2:
        raise SystemExit("usage: summarize.py <result_dir_or_json>")
    path = sys.argv[1]
    if os.path.isdir(path):
        files = sorted(glob.glob(os.path.join(path, "*.json")), key=os.path.getmtime)
        if not files:
            raise SystemExit(f"no result json found in {path}")
        path = files[-1]
    data = json.load(open(path))
    fields = [
        "num_prompts", "max_concurrency", "completed", "failed", "duration",
        "mean_ttft_ms", "p90_ttft_ms", "p99_ttft_ms",
        "mean_tpot_ms", "p90_tpot_ms", "p99_tpot_ms",
        "mean_e2el_ms", "output_throughput", "total_token_throughput",
        "request_throughput",
    ]
    print(f"result: {path}")
    for key in fields:
        if key in data:
            value = data[key]
            if isinstance(value, float):
                print(f"{key}: {value:.3f}")
            else:
                print(f"{key}: {value}")


if __name__ == "__main__":
    main()
