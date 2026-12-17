# 社区基线性能测试教程（vllm bench serve）

> 配套脚本位于 `community-baseline/bench/`
> 默认目标：`community-baseline` 拉起的 2 套 1P1D（两个 Proxy），通过负载均衡器把流量分到两套上做 4 机聚合压测，也可以单独压某一套。

---

## 1. 工具说明：`vllm bench serve` 在哪里

`vllm bench serve` 是 vLLM 自带的基准测试子命令，**不需要单独下载安装**，官方 vllm-ascend 镜像里已经包含。

在模型容器里执行即可确认：

```bash
vllm --version
vllm bench serve --help
```

如果需要在独立压测机上运行：安装与镜像内**相同版本**的 vLLM 即可（用上面 `vllm --version` 查看版本）；最省事的方式是直接在已启动的模型容器里执行，或使用同一官方镜像的环境启动一个客户端终端。注意客户端要能读取 `config.env` 里的 `MODEL_PATH`（用于 `--tokenizer`）。

---

## 2. 前置条件

1. `community-baseline` 的服务已经拉起：
   - pair1 Proxy：`http://<PAIR1_PREFILL_IP>:2999`
   - pair2 Proxy：`http://<PAIR2_PREFILL_IP>:2999`
2. 两套的 `/healthcheck` 和 `/v1/models` 已通过 `verify_service.sh` 检查；
3. 使用 `config.env` 中的 `MODEL_PATH` 作为 tokenizer 路径；
4. 压测期间不要同时运行其他任务，避免干扰结果。

---

## 3. 第一步：启动负载均衡（4 机聚合压测用）

如果只测单套（2 台），可以跳过这一步，直接用该套的 Proxy `2999`。

4 机聚合压测需要把请求同时发到两套 Proxy。在**节点1（或任意能访问两个 Proxy 的容器）**启动简单轮询代理：

```bash
cd /root/community-baseline
bash bench/start_lb.sh
```

看到类似输出即启动成功：

```text
[lb] listening on 0.0.0.0:3000, upstreams=['http://<P1_IP>:2999', 'http://<P2_IP>:2999']
```

验证负载均衡入口：

```bash
curl -sS http://<P1_IP>:3000/v1/models
```

应返回包含 `dsv41` 的模型列表。保持该终端运行（建议放在 tmux 中）。

> `start_lb.sh` 默认监听 `3000`，上游是 `config.env` 中的两个 pair Proxy（2999）。如需改端口：`LB_PORT=3001 bash bench/start_lb.sh`。

---

## 4. 第二步：运行压测

### 4.0 一键压测全部场景（4 机聚合，推荐）

服务拉起并确认 20 个后端 + 两个 Proxy 正常后，在任意模型容器内执行：

```bash
cd /root/community-baseline
bash bench/run_all.sh
```

脚本会自动：

1. 检查两套 Proxy `/v1/models` 和 20 个后端 `/health`；
2. 如果 `3000` 负载均衡没启动，自动后台启动 `bench/start_lb.sh` 并等待就绪，压测结束后自动停掉它（如果原本已启动则不干预）；
3. 顺序跑完整 4 机聚合矩阵（20 个点，走 LB 3000）：
   - `dialogue_2k2k`：并发 1、8、32、64
   - `rag_35k_15k`：并发 1、8、32、64
   - `contract_16k4k`：并发 1、8、32
   - `doc_16k8k`：并发 1、8、32
   - `coding_64k05k`：并发 1、8、16、32
   - `long128k_1k`：并发 1
   - `long128k_4k`：并发 1
4. 每个点结果存到 `bench_results/<TAG>/<场景>/c<并发>/`，完成后生成：
   - `bench_results/<TAG>/summary.csv`
   - 终端打印汇总表（TTFT/TPOT 的 avg/P90/P99、吞吐、失败数、SLA 是否达标）。

常用变量：

```bash
# 快速冒烟（4 个点：dialogue c1/c32、coding c1、long128k_1k c1）
MATRIX=quick bash bench/run_all.sh

# 自定义 TAG（区分不同测试）
TAG=baseline_node1 bash bench/run_all.sh

# 强制重跑所有点（默认会跳过已有成功结果的点）
FORCE=1 bash bench/run_all.sh
```

> 完整 20 个点耗时较长（尤其 64K/128K 场景），建议在 `tmux` 中执行并保留终端；中途中断后重新执行同一命令会自动跳过已完成点继续跑。默认从节点1 容器执行即可。

### 4.1 单点压测（默认 4 机聚合）

在**任意一个容器**里执行（确保容器内有 `vllm` 命令，且能访问 `PAIR1_PREFILL_IP:3000`）：

```bash
cd /root/community-baseline
bash bench/run_bench.sh dialogue_2k2k 1
```

脚本默认参数：

- 目标地址：`http://<PAIR1_PREFILL_IP>:3000`（负载均衡入口，自动轮询两套 Proxy）；
- `num_prompts = 并发数 × 4`；
- `num_warmups = 5`；
- `seed = 1024`；
- `temperature=0`、`--ignore-eos`、随机数据集；
- 每个请求的输入输出长度由场景决定；
- 结果保存目录：`bench_results/<TAG>/<场景>_c<并发>_<时间>/`，并自动打印关键指标汇总。

### 4.2 支持场景

| 场景名 | 输入 tokens | 输出 tokens | 建议并发 |
| --- | --- | --- | --- |
| `dialogue_2k2k` | 2048 | 2048 | 1、8、32、64 |
| `rag_35k_15k` | 3584 | 1536 | 1、8、32、64 |
| `contract_16k4k` | 16384 | 4096 | 1、8、32 |
| `doc_16k8k` | 16384 | 8192 | 1、8、32 |
| `coding_64k05k` | 65536 | 512 | 1、8、16、32 |
| `long128k_1k` | 131072 | 1024 | 1 |
| `long128k_4k` | 131072 | 4096 | 1 |

示例命令：

```bash
bash bench/run_bench.sh dialogue_2k2k 1
bash bench/run_bench.sh dialogue_2k2k 32
bash bench/run_bench.sh contract_16k4k 8
bash bench/run_bench.sh coding_64k05k 16
bash bench/run_bench.sh long128k_1k 1
```

### 4.3 单独压某套 1P1D（只用 2 台）

pair1：

```bash
BASE_URL=http://<PAIR1_PREFILL_IP>:2999 TAG=baseline_pair1 \
  bash bench/run_bench.sh dialogue_2k2k 32
```

pair2：

```bash
BASE_URL=http://<PAIR2_PREFILL_IP>:2999 TAG=baseline_pair2 \
  bash bench/run_bench.sh dialogue_2k2k 32
```

### 4.4 可选参数

通过环境变量覆盖：

```bash
TAG=baseline \
NUM_PROMPTS=64 \
NUM_WARMUPS=5 \
SEED=1024 \
BASE_URL=http://<PAIR1_PREFILL_IP>:3000 \
bash bench/run_bench.sh dialogue_2k2k 32
```

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `BASE_URL` | `http://<PAIR1_PREFILL_IP>:3000` | 压测目标；单套改为对应 P 节点 `:2999` |
| `TAG` | `community_baseline` | 结果子目录名，建议用 `baseline` / `baseline_pair1` 等区分 |
| `NUM_PROMPTS` | 并发数 × 4 | 总请求数（要对比的两次测试必须用相同值） |
| `NUM_WARMUPS` | 5 | 预热请求数 |
| `SEED` | 1024 | 随机种子 |
| `RESULT_ROOT` | `community-baseline/bench_results` | 结果根目录 |

---

## 5. 第三步：查看结果

每次运行结束会打印汇总，例如：

```text
=== Result summary ===
result: /root/community-baseline/bench_results/community_baseline/dialogue_2k2k_c32_20261217-101500/xxxx.json
num_prompts: 128
max_concurrency: 32
completed: 128
failed: 0
duration: 123.456
mean_ttft_ms: ...
p90_ttft_ms: ...
p99_ttft_ms: ...
mean_tpot_ms: ...
p90_tpot_ms: ...
p99_tpot_ms: ...
mean_e2el_ms: ...
output_throughput: ...
total_token_throughput: ...
request_throughput: ...
```

也可以手动查看结果目录/JSON：

```bash
ls -lt bench_results/community_baseline/*/
python3 bench/summarize.py bench_results/community_baseline/<某次运行目录>
```

关注指标：

- `mean/p90/p99_ttft_ms`：首 token 时延；
- `mean/p90/p99_tpot_ms`：每输出 token 时延；
- `mean_e2el_ms`：端到端时延；
- `output_throughput`、`total_token_throughput`、`request_throughput`：吞吐；
- `completed` / `failed`：成功/失败请求数（失败应为 0）。

---

## 6. 对比测试注意事项

- 两次对比（如社区基线 vs 另一版本/另一套配置）必须使用**相同场景、相同并发、相同 `NUM_PROMPTS`/`NUM_WARMUPS`/`SEED`、相同目标方式**（都走 LB 或都走单套 2999）；
- 用不同 `TAG` 分开保存结果，避免混淆；
- 每次压测前确认服务空闲、没有别的 benchmark 在跑；
- 4 机聚合压测走 `3000` 负载均衡入口；单套压测走对应 `2999`，两者数字不能混比；
- 建议每个点至少跑 2~3 轮，取中位数；记录当次使用的镜像版本、启动参数、模型路径和机器信息。

---

## 7. 常见问题

| 现象 | 处理 |
| --- | --- |
| `vllm: command not found` | 进入模型容器内执行，或在独立压测机安装与镜像相同版本的 vLLM |
| `Connection refused` | 服务/Proxy 未启动，或 `BASE_URL` 写错；先跑 `verify_service.sh` 确认 |
| 负载均衡 502 | 两个上游 Proxy 有未启动或不可达；检查 `start_lb.sh` 终端和两套 `/healthcheck` |
| `failed` 不为 0 | 看服务端 P/D 日志和 Proxy 日志；可能是超时、显存不足、KV 传输错误 |
| 报 tokenizer/模型路径错误 | 压测环境读不到 `MODEL_PATH`；在模型容器内跑或把模型路径挂载/同步到压测机 |
| 长上下文很慢 | 128K 场景请求耗时长属正常，可先只测 c1 并适当减少 `NUM_PROMPTS` |
| 结果不在预期目录 | 看脚本输出的 `RESULT_DIR` 或 `RESULT_ROOT` 环境变量 |
