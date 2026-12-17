#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

require_root_host
require_container
require_image

echo "=== Check pinned dependencies and NPUs inside container ==="
docker exec "$CONTAINER_NAME" python3 -c '
import importlib.metadata as m
from pathlib import Path
assert m.version("memcache-hybrid") == "1.3.1", m.version("memcache-hybrid")
assert m.version("memfabric-hybrid") == "1.3.1", m.version("memfabric-hybrid")
assert Path("/opt/dsv41/pr22892-rc1/manifest.json").is_file()
assert Path("/opt/dsv41/pr22892-rc1/ascend/vllm_ascend/_cann_ops_custom/vendors/custom_transformer/op_api/lib/libcust_opapi.so").is_file()
import torch, torch_npu, memcache_hybrid, memfabric_hybrid
assert torch.npu.device_count() == 8, torch.npu.device_count()
print("Pinned dependencies import correctly; visible NPUs:", torch.npu.device_count())
'

docker exec "$CONTAINER_NAME" npu-smi info
echo "=== Host /dev/shm capacity (--ipc=host does not resize it) ==="
df -h /dev/shm
