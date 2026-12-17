#!/usr/bin/env python3
"""Collect vllm bench serve result JSONs under a run directory into summary.csv."""

import csv
import glob
import json
import os
import sys

SCENARIOS = {
    "dialogue_2k2k": (2048, 2048, 3000, 35),
    "rag_35k_15k": (3584, 1536, 3000, 25),
    "contract_16k4k": (16384, 4096, 4000, 25),
    "doc_16k8k": (16384, 8192, 4000, 25),
    "coding_64k05k": (65536, 512, 7000, 30),
    "long128k_1k": (131072, 1024, None, None),
    "long128k_4k": (131072, 4096, None, None),
}
SCENARIO_ORDER = {name: i for i, name in enumerate(SCENARIOS)}


def infer_scenario(path):
    parts = os.path.normpath(path).split(os.sep)
    for part in parts:
        if part in SCENARIOS:
            return part
    return "unknown"


def latest_json(directory):
    files = glob.glob(os.path.join(directory, "*.json"))
    if not files:
        return None
    files.sort(key=os.path.getmtime)
    return files[-1]


def main():
    if len(sys.argv) < 2:
        raise SystemExit("usage: collect_results.py <run_root>")
    root = sys.argv[1]
    rows = []
    for dirpath, _dirnames, filenames in os.walk(root):
        if not any(f.endswith(".json") for f in filenames):
            continue
        scenario = infer_scenario(dirpath)
        if scenario == "unknown":
            continue
        json_path = latest_json(dirpath)
        try:
            data = json.load(open(json_path))
        except Exception as exc:
            print(f"WARN: skip {json_path}: {exc}", file=sys.stderr)
            continue
        in_len, out_len, sla_ttft, sla_tpot = SCENARIOS[scenario]
        conc = data.get("max_concurrency", "")
        mean_ttft = data.get("mean_ttft_ms")
        mean_tpot = data.get("mean_tpot_ms")
        if sla_ttft is not None and isinstance(mean_ttft, (int, float)):
            sla_ttft_ok = "true" if mean_ttft <= sla_ttft else "false"
        else:
            sla_ttft_ok = ""
        if sla_tpot is not None and isinstance(mean_tpot, (int, float)):
            sla_tpot_ok = "true" if mean_tpot <= sla_tpot else "false"
        else:
            sla_tpot_ok = ""
        if sla_ttft_ok and sla_tpot_ok:
            sla_ok = "true" if sla_ttft_ok == "true" and sla_tpot_ok == "true" else "false"
        else:
            sla_ok = ""
        rows.append({
            "scenario": scenario,
            "input_len": in_len,
            "output_len": out_len,
            "concurrency": conc,
            "num_prompts": data.get("num_prompts", ""),
            "completed": data.get("completed", ""),
            "failed": data.get("failed", ""),
            "duration_s": data.get("duration", ""),
            "mean_ttft_ms": mean_ttft if mean_ttft is not None else "",
            "p90_ttft_ms": data.get("p90_ttft_ms", ""),
            "p99_ttft_ms": data.get("p99_ttft_ms", ""),
            "mean_tpot_ms": mean_tpot if mean_tpot is not None else "",
            "p90_tpot_ms": data.get("p90_tpot_ms", ""),
            "p99_tpot_ms": data.get("p99_tpot_ms", ""),
            "mean_e2el_ms": data.get("mean_e2el_ms", ""),
            "output_throughput": data.get("output_throughput", ""),
            "total_token_throughput": data.get("total_token_throughput", ""),
            "request_throughput": data.get("request_throughput", ""),
            "sla_ttft_ms": sla_ttft if sla_ttft is not None else "",
            "sla_tpot_ms": sla_tpot if sla_tpot is not None else "",
            "sla_ttft_ok": sla_ttft_ok,
            "sla_tpot_ok": sla_tpot_ok,
            "sla_ok": sla_ok,
            "result_json": json_path,
        })

    rows.sort(key=lambda r: (
        SCENARIO_ORDER.get(r["scenario"], 999),
        int(r["concurrency"]) if str(r["concurrency"]).isdigit() else 0,
    ))

    fields = [
        "scenario", "input_len", "output_len", "concurrency", "num_prompts",
        "completed", "failed", "duration_s",
        "mean_ttft_ms", "p90_ttft_ms", "p99_ttft_ms",
        "mean_tpot_ms", "p90_tpot_ms", "p99_tpot_ms", "mean_e2el_ms",
        "output_throughput", "total_token_throughput", "request_throughput",
        "sla_ttft_ms", "sla_tpot_ms", "sla_ttft_ok", "sla_tpot_ok", "sla_ok",
        "result_json",
    ]
    csv_path = os.path.join(root, "summary.csv")
    with open(csv_path, "w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)

    print(f"Collected {len(rows)} cases -> {csv_path}")
    header = ["scenario", "c", "prompts", "failed", "mean_ttft_ms", "p99_ttft_ms",
              "mean_tpot_ms", "p99_tpot_ms", "output_throughput", "total_token_throughput", "sla_ok"]
    print("\t".join(header))
    key_map = {"c": "concurrency", "prompts": "num_prompts"}
    for row in rows:
        values = []
        for key in header:
            val = row.get(key_map.get(key, key))
            if isinstance(val, float):
                val = f"{val:.2f}"
            values.append(str(val))
        print("\t".join(values))


if __name__ == "__main__":
    main()
