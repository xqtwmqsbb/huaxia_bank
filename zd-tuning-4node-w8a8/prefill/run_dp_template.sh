#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

: "${LOCAL_IP:?LOCAL_IP 未设置（请通过 start_prefill.sh p1|p2 启动）}"
: "${LOCAL_NIC:?LOCAL_NIC 未设置（请通过 start_prefill.sh p1|p2 启动）}"

unset https_proxy
unset http_proxy

MEMCACHE_INSTALL_PATH="$(python3 -m pip show memcache_hybrid | awk '/^Location:/ {print $2}')"
MEMFABRIC_INSTALL_PATH="$(python3 -m pip show memfabric_hybrid | awk '/^Location:/ {print $2}')"
MEMCACHE_CONFIG_DIR="$ROOT_DIR/config"

export no_proxy="127.0.0.1,localhost,$P1_IP,$P2_IP,$D1_IP,$D2_IP"
export HCCL_IF_IP="$LOCAL_IP"
export GLOO_SOCKET_IFNAME="$LOCAL_NIC"
export TP_SOCKET_IFNAME="$LOCAL_NIC"
export HCCL_SOCKET_IFNAME="$LOCAL_NIC"
export VLLM_USE_V2_MODEL_RUNNER=1
export VLLM_ENGINE_READY_TIMEOUT_S=36000
export HCCL_BUFFSIZE=1200
export HCCL_CONNECT_TIMEOUT=1200
export HCCL_INTRA_ROCE_ENABLE=1
export HCCL_OP_EXPANSION_MODE="AIV"
export PYTORCH_NPU_ALLOC_CONF=expandable_segments:True
export ASCEND_RT_VISIBLE_DEVICES=$1

export PYTHONHASHSEED=0
export MMC_LOCAL_CONFIG_PATH="$MEMCACHE_CONFIG_DIR/mmc-local.conf"
export LD_LIBRARY_PATH="$MEMCACHE_INSTALL_PATH/memcache_hybrid/lib:$MEMFABRIC_INSTALL_PATH/memfabric_hybrid/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}:/usr/local/lib/"

# PR22892 仅在 P 端启用
test -f "/opt/dsv41/pr22892-rc1/ascend/vllm_ascend/models/deepseek_v41/dspark.py"
test -f "/opt/dsv41/pr22892-rc1/vllm/vllm/config/speculative.py"
test -f "/opt/dsv41/pr22892-rc1/ascend/vllm_ascend/_cann_ops_custom/vendors/custom_transformer/op_api/lib/libcust_opapi.so"
export PYTHONPATH="/opt/dsv41/pr22892-rc1/ascend:/opt/dsv41/pr22892-rc1/vllm${PYTHONPATH:+:$PYTHONPATH}"

exec vllm serve "$MODEL_PATH" \
    --host 0.0.0.0 \
    --port $2 \
    --data-parallel-size $3 \
    --data-parallel-rank $4 \
    --data-parallel-address $5 \
    --data-parallel-rpc-port $6 \
    --tensor-parallel-size $7 \
    --prefill-context-parallel-size $8 \
    --enable-expert-parallel \
    --seed 1024 \
    --served-model-name dsv41 \
    --max-model-len 1048576 \
    --max-num-batched-tokens 8192 \
    --max-num-seqs 16 \
    --speculative-config '{"num_speculative_tokens":5,"method":"dspark","prefill_context_kv_only":true}' \
    --trust-remote-code \
    --block-size 128 \
    --tokenizer-mode deepseek_v41 \
    --reasoning-parser deepseek_v41 \
    --tool-call-parser deepseek_v41 \
    --enable-auto-tool-choice \
    --safetensors-load-strategy lazy \
    --gpu-memory-utilization 0.97 \
    --kv-cache-memory-bytes 5300000000 \
    --quantization ascend \
    --enforce-eager \
    --swa-bounded-replay \
    --enable-prefix-caching \
    --engram-config '{"cpu_offload":true,"dp_shared_memory":true}' \
    --additional-config '{
        "enable_cpu_binding":true,
        "enable_fused_mc2":2,
        "enable_flashcomm1":false,
        "enable_shared_expert_dp":true
    }' \
    --kv-transfer-config '{
        "kv_connector":"MultiConnector",
        "kv_role":"kv_producer",
        "kv_connector_extra_config":{
            "connectors":[
                {
                    "kv_connector":"MooncakeConnectorV2",
                    "kv_role":"kv_producer",
                    "kv_port":"30000",
                    "kv_connector_extra_config":{"pull_transfer_mode":"batch"}
                },
                {
                    "kv_connector":"AscendStoreConnector",
                    "kv_role":"kv_producer",
                    "kv_connector_extra_config":{
                        "backend":"memcache",
                        "lookup_rpc_port":"0",
                        "use_layerwise":false
                    }
                }
            ]
        }
    }'
