#!/usr/bin/env python3
"""Generate an AISBench custom perf config using the built-in synthetic tokenid dataset."""

import argparse
import os


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--output", required=True)
    p.add_argument("--input-len", type=int, required=True)
    p.add_argument("--output-len", type=int, default=1024)
    p.add_argument("--prefix-len", type=int, default=0)
    p.add_argument("--request-count", type=int, required=True)
    p.add_argument("--batch-size", type=int, required=True)
    p.add_argument("--host", required=True)
    p.add_argument("--port", type=int, required=True)
    p.add_argument("--model", default="dsv41")
    p.add_argument("--model-path", required=True)
    p.add_argument("--work-dir", required=True)
    p.add_argument("--abbr", required=True)
    args = p.parse_args()

    os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
    content = f'''from mmengine.config import read_base

with read_base():
    from ais_bench.benchmark.configs.summarizers.perf.default_perf import summarizer
    from ais_bench.benchmark.configs.datasets.synthetic.synthetic_gen_tokenid import synthetic_datasets as base_ds
    from ais_bench.benchmark.configs.models.vllm_api.vllm_api_stream_chat import models as base_models

datasets = base_ds
datasets[0]["abbr"] = "{args.abbr}"
datasets[0]["config"] = {{
    "Type": "tokenid",
    "RequestCount": {args.request_count},
    "TrustRemoteCode": True,
    "TokenIdConfig": {{"RequestSize": {args.input_len}, "PrefixLen": {args.prefix_len}}},
}}

models = base_models
models[0]["abbr"] = "{args.abbr}_model"
models[0]["path"] = "{args.model_path}"
models[0]["model"] = "{args.model}"
models[0]["host_ip"] = "{args.host}"
models[0]["host_port"] = {args.port}
models[0]["max_out_len"] = {args.output_len}
models[0]["batch_size"] = {args.batch_size}
models[0]["request_rate"] = 0
models[0]["trust_remote_code"] = True
models[0]["generation_kwargs"] = dict(temperature=0, ignore_eos=True)

work_dir = "{args.work_dir}"
'''
    with open(args.output, "w", encoding="utf-8") as fh:
        fh.write(content)


if __name__ == "__main__":
    main()
