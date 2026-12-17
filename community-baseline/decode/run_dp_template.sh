#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../config.env"

: "${LOCAL_IP:?LOCAL_IP 未设置（请通过 start_decode.sh 启动）}"
: "${LOCAL_NIC:?LOCAL_NIC 未设置（请通过 start_decode.sh 启动）}"

unset https_proxy
unset http_proxy
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}/usr/local/lib/"

ALL_IPS="$PAIR1_PREFILL_IP,$PAIR1_DECODE_IP,$PAIR2_PREFILL_IP,$PAIR2_DECODE_IP"

export no_proxy="127.0.0.1,localhost,$ALL_IPS"
export HCCL_IF_IP="$LOCAL_IP"
export GLOO_SOCKET_IFNAME="$LOCAL_NIC"
export TP_SOCKET_IFNAME="$LOCAL_NIC"
export HCCL_SOCKET_IFNAME="$LOCAL_NIC"
export VLLM_USE_V2_MODEL_RUNNER=1
export VLLM_ENGINE_READY_TIMEOUT_S=36000
export HCCL_BUFFSIZE=1800
export HCCL_CONNECT_TIMEOUT=1200
export HCCL_INTRA_ROCE_ENABLE=1
export HCCL_OP_EXPANSION_MODE="AIV"
export PYTORCH_NPU_ALLOC_CONF=expandable_segments:True
export ASCEND_RT_VISIBLE_DEVICES=$1

exec vllm serve "$MODEL_PATH" \
    --host 0.0.0.0 \
    --port $2 \
    --data-parallel-size $3 \
    --data-parallel-rank $4 \
    --data-parallel-address $5 \
    --data-parallel-rpc-port $6 \
    --tensor-parallel-size $7 \
    --prefill-context-parallel-size $8 \
    --pipeline-parallel-size ${9:-1} \
    --enable-expert-parallel \
    --seed 1024 \
    --served-model-name dsv41 \
    --max-model-len 1048576 \
    --max-num-batched-tokens 512 \
    --max-num-seqs 72 \
    --async-scheduling \
    --block-size 128 \
    --no-enable-prefix-caching \
    --no-swa-bounded-replay \
    --trust-remote-code \
    --tokenizer-mode deepseek_v41 \
    --reasoning-parser deepseek_v41 \
    --tool-call-parser deepseek_v41 \
    --enable-auto-tool-choice \
    --safetensors-load-strategy lazy \
    --gpu-memory-utilization 0.97 \
    --kv-cache-memory-bytes 4600000000 \
    --quantization ascend \
    --speculative-config '{"num_speculative_tokens":5,"method":"dspark","enforce_eager":true}' \
    --compilation-config '{"cudagraph_mode":"FULL_DECODE_ONLY"}' \
    --kv-transfer-config '{
        "kv_connector":"MooncakeConnectorV2",
        "kv_role":"kv_consumer",
        "kv_port":"30100",
        "kv_connector_extra_config":{
            "pull_transfer_mode":"batch"
        }
    }' \
    --engram-config '{"cpu_offload":true,"dp_shared_memory":true}' \
    --additional-config '{
        "ascend_compilation_config":{
            "enable_npugraph_ex":true,
            "enable_static_kernel":false
        },
        "enable_cpu_binding":true,
        "enable_flashcomm1":false,
        "multistream_overlap_shared_expert":true,
        "recompute_scheduler_enable":true
    }'
