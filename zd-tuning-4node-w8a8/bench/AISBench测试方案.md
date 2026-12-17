# AISBench 性能测试方案（W8A8 四机 1P1D）

> 配套服务：`zd-tuning-4node-w8a8`（P1=103.165.0.40，P2=.41；D1=.42，D2=.43）
> 压测入口：`http://103.165.0.40:2999`，模型名 `dsv41`（P1 上的 Proxy 统一注册全部 12 个后端）
> 镜像：`ghcr.io/aisbench/aisbench_benchmark:v3.1-20261013-master-openeuler24.03-py311-aarch64`
> 结论：**不需要额外下载数据集**，AISBench 镜像内置 `synthetic`（tokenid）数据集，可直接构造 32K/64K/128K 固定输入、公共前缀命中/不命中两种场景。

---

## 1. 数据集说明：用 AISBench 内置 synthetic

AISBench 镜像自带 `synthetic` 数据集，支持 tokenid 模式：

```python
"Type": "tokenid",
"RequestCount": <请求数>,
"TokenIdConfig": {
    "RequestSize": <单请求输入 token 长度>,
    "PrefixLen": <所有请求共享的公共前缀 token 数>
}
```

- 输入长度：`RequestSize` 设为 32768 / 65536 / 131072；
- 输出长度：由模型配置 `max_out_len = 1024` + `generation_kwargs={"ignore_eos": True}` 固定为 1024；
- **缓存不命中 miss**：`PrefixLen = 0`（每个请求随机、无公共前缀）；
- **缓存命中 hit**：设置公共前缀，按 `block-size=128` 对齐取 90%：

| 输入 tokens | hit 场景 PrefixLen |
| --- | --- |
| 32768 | 29440 |
| 65536 | 58880 |
| 131072 | 117888 |

- tokenid 模式会把随机 token 解码成字符串再发给服务，实际输入 token 数可能有轻微波动（AISBench 文档已说明），以 AISBench 结果中的 `input_len` / 实际统计为准；
- 同一长度下 miss/hit 使用相同输入/输出长度、相同并发和相同请求数；
- 如果客户坚持用 GSM8K/真实语料数据集（如 `vllm-ascend/GSM8K_prefix0_in32768...`），才需要额外提供 ModelScope 数据集；本方案用内置 synthetic 即可完成性能对比。

---

## 2. 测试矩阵

| 输入长度 | 输出长度 | 缓存模式 | 并发（默认，可改） |
| --- | --- | --- | --- |
| 32768（32K） | 1024 | miss / hit | 1、8、16、32、64 |
| 65536（64K） | 1024 | miss / hit | 1、8、16、32、64 |
| 131072（128K） | 1024 | miss / hit | 1、8、16、32、64 |

- 默认每个并发点请求数 `max(8, 并发×2)`，可通过环境变量 `NUM_PROMPTS` 固定；
- 默认 `NUM_WARMUPS=1`，`PREFIX_RATIO=0.9`，`BLOCK_SIZE=128`；
- 每个点跑 2~3 轮取中位数；失败/OOM/超时如实记录。

---

## 3. AISBench 工具准备

### 3.1 导入离线镜像

本机已经打包：`/home/syk/huaxia_bank/aisbench-aarch64-20261214.tar.gz`，上传到客户机后：

```bash
docker load -i aisbench-aarch64-20261214.tar.gz
docker images | grep aisbench
```

镜像 tag 应为：

```text
ghcr.io/aisbench/aisbench_benchmark:v3.1-20261013-master-openeuler24.03-py311-aarch64
```

（镜像 ID `sha256:fefbb77006c96b6530112cc99ba109bf6b77303c573976598db8d6401fbaf694`）

### 3.2 镜像里已内置的内容

- `ais_bench` CLI（`/usr/local/bin/ais_bench`）；
- 合成数据集 `ais_bench/benchmark/configs/datasets/synthetic/synthetic_gen_tokenid.py`；
- 流式请求配置 `vllm_api_stream_chat`；
- 性能汇总 summarizer，不需要额外数据集文件。

AISBench 容器需要能读模型的 tokenizer 文件（我们挂载 `$MODEL_PATH` 只读），并能访问 `103.165.0.40:2999`（`--net=host`）。

---

## 4. 脚本化执行（推荐）

脚本位于 `zd-tuning-4node-w8a8/bench/`：

| 文件 | 作用 |
| --- | --- |
| `gen_aisbench_config.py` | 根据输入长度/模式/并发生成 AISBench 自定义配置（内置 synthetic tokenid） |
| `run_aisbench_case.sh` | 跑单个用例（自动生成配置、启动 AISBench 容器、保存日志） |
| `run_aisbench_all.sh` | 跑完整矩阵（默认 32K/64K/128K × miss/hit × 1/8/16/32/64） |

### 4.1 跑单个点

在能访问 Docker 且已加载 AISBench 镜像的宿主机上执行（脚本读取 `../config.env` 获取 `P1_IP`、`PROXY_PORT`、`MODEL_PATH`）：

```bash
cd /root/zd-tuning-4node-w8a8
bash bench/run_aisbench_case.sh 32768 miss 1
bash bench/run_aisbench_case.sh 32768 hit 32
bash bench/run_aisbench_case.sh 131072 miss 1
```

可覆盖参数：

```bash
NUM_PROMPTS=64 NUM_WARMUPS=1 OUTPUT_LEN=1024 PREFIX_RATIO=0.9 TAG=w8a8_zd_4node \
  bash bench/run_aisbench_case.sh 65536 hit 16
```

### 4.2 一键跑完整个矩阵

```bash
cd /root/zd-tuning-4node-w8a8
bash bench/run_aisbench_all.sh
```

默认矩阵：输入 `32768 65536 131072` × 模式 `miss hit` × 并发 `1 8 16 32 64`，共 30 个点（耗时较长，建议 tmux 执行）。

可按需缩小/指定：

```bash
INPUTS="32768 65536" MODES="miss hit" CONCURRENCIES="1 8 16" bash bench/run_aisbench_all.sh
```

### 4.3 结果位置

每个用例输出在：

```text
/art/aisbench/results/<TAG>/<input>_<mode>_c<并发>/
```

包含 `aisbench.log` 和 AISBench 生成的性能结果目录（`performances/` 下的 CSV/JSON，含 TTFT/TPOT/ITL/E2EL、吞吐、成功/失败等）。

---

## 5. AISBench 配置字段对应关系

`gen_aisbench_config.py` 生成的配置核心内容：

```python
datasets[0]["config"] = {
    "Type": "tokenid",
    "RequestCount": <num_prompts>,
    "TrustRemoteCode": True,
    "TokenIdConfig": {"RequestSize": <input_len>, "PrefixLen": <prefix_len>},
}

models[0]["path"] = "<MODEL_PATH>"       # tokenizer 路径
models[0]["model"] = "dsv41"
models[0]["host_ip"] = "103.165.0.40"
models[0]["host_port"] = 2999
models[0]["max_out_len"] = 1024
models[0]["batch_size"] = <concurrency>
models[0]["request_rate"] = 0
models[0]["generation_kwargs"] = dict(temperature=0, ignore_eos=True)
```

---

## 6. 缓存命中/不命中验证与隔离

- **miss 场景**：`PrefixLen=0`，无公共前缀；开始前建议重启模型/Meta/config-store 后跑，避免上次残留前缀；结果中外部 prefix cache 命中指标应接近 0。
- **hit 场景**：公共前缀 `PrefixLen` 如上表（90% 对齐 128 block）；预热/首条请求后其余请求命中本地 prefix cache + Memcache 池；看命中指标：
  ```bash
  cd /root/zd-tuning-4node-w8a8
  bash verify/pool_metrics.sh
  ```
  重点看 P1/P2 各 4 个端点 `external_prefix_cache_hits_total / queries_total` 和 MetaService `http://103.165.0.40:8000/metrics` 中 `memcache_get_hits_dram_total` 等；hit 场景命中率应明显大于 0，miss 场景接近 0。
- miss/hit 分组之间按需重启服务或等待缓存过期，保证对比干净。

---

## 7. 指标记录与对比要求

每个点记录：

- 输入/输出长度、cache 模式、并发、请求数、warmup、seed；
- TTFT：mean/P90/P95/P99；
- TPOT：mean/P90/P95/P99；
- ITL/E2EL；
- Output Token Throughput、Total Token Throughput、Request Throughput；
- 成功/失败请求数、报错；
- 缓存命中指标（external prefix cache hits/queries、Memcache DRAM hits）；
- 四台机器 NPU 显存/利用率（`npu-smi info`）。

对比社区基线/zd 调优时：同一 4 台机器、同一 W8A8 权重、同一 AISBench 镜像、同一输入/输出/前缀比例/并发/请求数/轮次；结果表同时标注拓扑（4 机 1P1D：P1+P2 DP4/TP4 + D1+D2 DP8/TP2）、是否 zd 调优、缓存模式、AISBench 版本和镜像 digest；hit 与 miss 分开报告。
