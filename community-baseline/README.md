# 4 台 910B 社区基线部署手册（DeepSeek-V4.1-Flash-1017-w4a8）

> 官方参考：https://docs.vllm.ai/projects/ascend/zh-cn/latest/tutorials/models/DeepSeek-V4.1-Flash.html
> 硬件：4 台 Atlas A2（910B3，每台 8×64GB）
> 部署形态：4 台 = **2 套独立 1P1D**（官方 A2 W4A8 1P1D 配方，每套 1 台 Prefill + 1 台 Decode）
> 默认镜像：`quay.io/ascend/vllm-ascend:v0.34.0rc1`

---

## 0. 先看：`config.env` 是什么、4 台怎么分工

`config.env` 就是一个普通文本配置文件（每行 `变量=值`），脚本启动时会自动读取；**整个目录只需要改这一个文件**。

| 节点 | `config.env` 对应项 | 角色 | 并行布局 | API 端口 |
| --- | --- | --- | --- | --- |
| 节点1 | `PAIR1_PREFILL_IP/NIC` | pair1 Prefill（P1） | DP2 / TP1 / PCP4（2 个 engine） | 7100、7101 |
| 节点2 | `PAIR1_DECODE_IP/NIC` | pair1 Decode（D1） | DP8 / TP1（8 个 engine） | 7100~7107 |
| 节点3 | `PAIR2_PREFILL_IP/NIC` | pair2 Prefill（P2） | DP2 / TP1 / PCP4（2 个 engine） | 7100、7101 |
| 节点4 | `PAIR2_DECODE_IP/NIC` | pair2 Decode（D2） | DP8 / TP1（8 个 engine） | 7100~7107 |

- 每套 pair 有 1 个 Prefill 节点（2 个 API 端点）+ 1 个 Decode 节点（8 个 API 端点）= 10 个后端；
- 每套 pair 有独立 Proxy，端口 `2999`，分别运行在各自 pair 的 Prefill 节点上；
- 两套服务相互独立。

---

## 1. 准备：拷贝目录 + 修改 `config.env`

把 `community-baseline/` 整个目录拷贝到 4 台机器的**相同绝对路径**（例如 `/root/community-baseline`），然后修改 `config.env`：

```bash
# 4 台机器的服务网 IP（主机 IP，不是 NPU HCCN 192.168.6.x）
PAIR1_PREFILL_IP=<节点1服务网IP>
PAIR1_DECODE_IP=<节点2服务网IP>
PAIR2_PREFILL_IP=<节点3服务网IP>
PAIR2_DECODE_IP=<节点4服务网IP>

# 对应 IP 所在网卡名（用 ip -br -4 addr 确认）
PAIR1_PREFILL_NIC=<节点1网卡>
PAIR1_DECODE_NIC=<节点2网卡>
PAIR2_PREFILL_NIC=<节点3网卡>
PAIR2_DECODE_NIC=<节点4网卡>

# 模型路径（4 台机器必须一致、可读，确认是 W4A8）
MODEL_ROOT=/srv/models
MODEL_PATH=/srv/models/DeepSeek-V4.1-Flash-1017-w4a8

# 镜像
IMAGE=quay.io/ascend/vllm-ascend:v0.34.0rc1

# Proxy 端口
PROXY_PORT=2999
```

注意：

- IP 用 `ip -br -4 addr` 看到的主机服务网 IP；
- 模型目录必须是 **W4A8** 权重（4 台路径一致）；
- `config.env` 的示例 IP 只是占位，必须改成现场实际 IP。

---

## 2. 四台环境检查

在 **4 台机器**上分别执行：

```bash
cd /root/community-baseline
bash host/00_precheck.sh
```

全部通过会输出：

```text
ALL PRECHECK PASSED
```

脚本会检查：本机 IP/NIC 匹配、与另外 3 台 ping 通、`npu-smi` 识别 910B3、`/dev/davinci0~7` 存在、内存/磁盘、模型目录与 W4A8 文件、镜像状态。

也可以手动确认：

```bash
hostname -I
uname -m
cat /usr/local/Ascend/driver/version.info
npu-smi info
ip -br -4 addr
free -g
df -h /srv/models
docker --version
```

要求：

- `uname -m` 为 `aarch64`；
- `npu-smi info` 看到 8 张 910B3，`Health: OK`，没有其它业务占用 NPU；
- 4 台服务网 IP 能互相 ping 通；
- 模型目录有 `config.json`、`quant_model_description.json`、权重 index 及全部分片；
- 清理旧的占用卡进程/容器。

> 建议同时按 `910B双机互联连通性检查操作手册.md` 检查 NPU 间 HCCN/RoCE：32 张卡 link UP、100000 Mb/s Full、四机双向 ping 0% 丢包、打流正常。不要用主机 `ping 192.168.6.x` 判断 NPU 互联。

---

## 3. 拉取镜像

在 4 台机器分别执行：

```bash
cd /root/community-baseline
bash host/01_pull_image.sh
```

会拉取 `config.env` 中的 `$IMAGE` 并打印 image_id / RepoDigests，记录下来即可。

---

## 4. 启动容器（4 台都做）

建议每台在 `tmux` 或 `screen` 中执行：

```bash
cd /root/community-baseline
bash host/02_run_container.sh
```

脚本会自动识别当前机器角色，并提示进入容器后要执行的启动命令。进入容器后确认：

```bash
npu-smi info        # 应看到 8 张 910B3
vllm --version
ls "$MODEL_PATH" >/dev/null && echo model_ok
df -h /dev/shm
```

---

## 5. 启动服务

每个节点容器内在前台运行对应启动脚本（建议每台一个 tmux 窗口，保持运行）：

### 5.1 pair1 启动

**节点1（P1）容器内：**

```bash
bash /root/community-baseline/prefill/start_prefill.sh pair1
```

预期：`DP rank=0 ... API port=7100`、`DP rank=1 ... API port=7101`，两个引擎都输出 `Application startup complete.`

**节点2（D1）容器内：**

```bash
bash /root/community-baseline/decode/start_decode.sh pair1
```

预期：8 个 Decode 引擎（端口 7100~7107）全部 `Application startup complete.`

**确认 pair1 后端：** 任意容器内执行：

```bash
bash /root/community-baseline/verify/verify_service.sh pair1 --backends-only
```

要求：2 个 Prefill + 8 个 Decode `/health` 全部 `HTTP 200`，最后输出 `ALL VERIFY PASSED`。

**节点1（P1）容器内另开终端启动 pair1 Proxy：**

```bash
bash /root/community-baseline/proxy/start_proxy.sh pair1
```

**验证 pair1：**

```bash
bash /root/community-baseline/verify/verify_service.sh pair1 --with-chat
```

### 5.2 pair2 启动

**节点3（P2）容器内：**

```bash
bash /root/community-baseline/prefill/start_prefill.sh pair2
```

**节点4（D2）容器内：**

```bash
bash /root/community-baseline/decode/start_decode.sh pair2
```

**确认 pair2 后端：**

```bash
bash /root/community-baseline/verify/verify_service.sh pair2 --backends-only
```

**节点3（P2）容器内另开终端启动 pair2 Proxy：**

```bash
bash /root/community-baseline/proxy/start_proxy.sh pair2
```

**验证 pair2：**

```bash
bash /root/community-baseline/verify/verify_service.sh pair2 --with-chat
```

### 5.3 两套一起验证

```bash
bash /root/community-baseline/verify/verify_service.sh all --with-chat
```

### 5.4 手工请求示例

```bash
curl -sS -w '\nHTTP %{http_code}\n' "http://<pair1_P_IP>:2999/v1/chat/completions" \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "dsv41",
    "messages": [{"role": "user", "content": "What is 1 + 1? Answer briefly."}],
    "chat_template_kwargs": {"reasoning_effort": 50},
    "temperature": 0,
    "max_completion_tokens": 1024
  }'
```

返回 HTTP 200 且内容包含 `2` 即服务正常；pair2 把地址换成 `<pair2_P_IP>:2999`。

---

## 6. 停止与重启

停止顺序：

1. 在节点1、节点3 的 Proxy 终端按 `Ctrl+C`；
2. 在节点2、节点4 的 `start_decode.sh` 终端按 `Ctrl+C`；
3. 在节点1、节点3 的 `start_prefill.sh` 终端按 `Ctrl+C`；
4. 每台容器内 `npu-smi info` 确认无进程占用；
5. 退出容器。

重启：每台重新执行 `bash host/02_run_container.sh` 进入容器，再按第 5 节顺序启动。

---

## 7. 常见问题

| 现象 | 处理 |
| --- | --- |
| `host/00_precheck.sh` 显示 `role=unknown` | `config.env` 中 4 个 IP 和本机 `hostname -I` 不一致 |
| 提示 `网卡 xxx 上没有 xxx` | 网卡名填错，用 `ip -br -4 addr` 核对 |
| ping 不通其他机器 | 服务网不通或防火墙拦截 |
| 容器内 `npu-smi` 看不到卡 | 宿主机 Ascend Docker Runtime/设备挂载问题，查官方安装章节 |
| 启动报 `207001` / `EL0018 ... Insufficient_Host_Memory` | 主机可用内存或共享内存不足，释放内存并检查 `df -h /dev/shm` |
| 某后端 `/health` 不是 200 | 看该节点 start 终端日志里的 `ERROR` / `Traceback`，检查端口、HCCL、模型加载 |
| Proxy 200 但请求失败 | 必须确认该 pair 的 10 个后端 `/health` 全部 200；看 Proxy 终端日志 |
| 启动较慢 | 权重加载/图捕获耗时，等待 `Application startup complete.`（`VLLM_ENGINE_READY_TIMEOUT_S=36000`） |

---

## 8. 部署命令与官方配方的对应

脚本参数按官方 A2 W4A8 1P1D 示例固定配置，不需要手动修改：

- Prefill：DP2 / TP1 / PCP4，`--max-num-batched-tokens 4096`、`--max-num-seqs 16`、`--kv-cache-memory-bytes 4900000000`、`HCCL_BUFFSIZE=1024`；
- Decode：DP8 / TP1，`--max-num-batched-tokens 512`、`--max-num-seqs 72`、`--kv-cache-memory-bytes 4600000000`、`HCCL_BUFFSIZE=1800`；
- 两个角色都启用：Model Runner V2、Expert Parallel、DSpark 投机解码（5 tokens）、Engram CPU offload + DP 共享内存、MooncakeConnectorV2（`pull_transfer_mode=batch`）、`--gpu-memory-utilization 0.97` 等官方示例参数；
- 官方文档说明 PD 分离部署为参考设计，生产环境推荐 MindIE Motor + vLLM Ascend。

---

## 9. 性能测试

服务拉起后，性能压测见 `bench/README.md`（使用镜像自带的 `vllm bench serve`，已提供一键脚本）：

- **4 机一键全量压测**：`bash bench/run_all.sh`（自动启停负载均衡，跑完全部场景/并发并生成 `bench_results/<TAG>/summary.csv`）；
- 单点 4 机聚合压测：`bash bench/start_lb.sh` + `bash bench/run_bench.sh <场景> <并发>`；
- 单套 1P1D 压测：`BASE_URL=http://<P节点IP>:2999 bash bench/run_bench.sh <场景> <并发>`。

---

## 10. 目录文件

```text
community-baseline/
  README.md                     本文档
  config.env                    唯一需要修改的配置文件
  common/launch_online_dp.py    官方 DP 启动器
  host/00_precheck.sh           四机环境/模型预检
  host/01_pull_image.sh         拉取镜像
  host/02_run_container.sh      启动容器
  prefill/run_dp_template.sh    Prefill 启动参数（内部模板）
  prefill/start_prefill.sh      启动某 pair 的 Prefill
  decode/run_dp_template.sh     Decode 启动参数（内部模板）
  decode/start_decode.sh        启动某 pair 的 Decode
  proxy/start_proxy.sh          启动某 pair 的 PD Proxy
  verify/verify_service.sh      后端/Proxy/chat 验证
  bench/README.md               性能测试教程（vllm bench serve）
  bench/lb_proxy.py             双 Proxy 轮询负载均衡（4 机聚合压测）
  bench/start_lb.sh             启动负载均衡（端口 3000）
  bench/run_bench.sh            单点压测脚本
  bench/run_all.sh              一键全量压测脚本（4 机聚合）
  bench/collect_results.py      结果汇总生成 summary.csv
  bench/summarize.py            结果 JSON 摘要打印
```
