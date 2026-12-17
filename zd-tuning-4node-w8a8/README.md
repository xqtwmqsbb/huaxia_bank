# 4 台 910B：zd 调优方案（DeepSeek-V4.1-Flash-1017-w8a8）

> 目的：客户要求使用 **DeepSeek-V4.1-Flash-1017-W8A8** 权重，在 4 台 910B 上用 zd 调优镜像/特性看效果。
> 拓扑：按官方 A2 W8A8 四机 1P1D 布局：**P1+P2 两台组成 Prefill（DP4/TP4）**，**D1+D2 两台组成 Decode（DP8/TP2）**。
> 运行环境：**Docker**（rootful），镜像 `dsv41:v261213`（zd 定制镜像：PR22892 + Memcache 1.3.1）。
> 注意：zd 原调优验证基于 W4A8 2P1D；本目录是把 zd 的镜像/调优特性适配到官方 W8A8 四机 1P1D 拓扑，**属于首次 W8A8 适配，需要现场冒烟验证**。

---

## 0. 四台机器分工

| 节点 | 配置项 | 角色 | 布局 | 端口 |
| --- | --- | --- | --- | --- |
| P1 | `P1_IP / P1_NIC` | Prefill + Meta + config-store + Proxy | DP4/TP4 本地 2 个 DP rank（rank 0-1） | 7100、7101；Meta 5000、config-store 6001、metrics 8000；Proxy 2999 |
| P2 | `P2_IP / P2_NIC` | Prefill | DP4/TP4 本地 2 个 DP rank（rank 2-3） | 7100、7101 |
| D1 | `D1_IP / D1_NIC` | Decode | DP8/TP2 本地 4 个 DP rank（rank 0-3） | 7100~7103 |
| D2 | `D2_IP / D2_NIC` | Decode | DP8/TP2 本地 4 个 DP rank（rank 4-7） | 7100~7103 |

- Prefill 共 4 个 API 端点（P1 2 个 + P2 2 个），Decode 共 8 个（D1 4 个 + D2 4 个），合计 12 个后端；
- Proxy 在 P1 上监听 `2999`，模型名 `dsv41`；
- 每节点预留 400GiB 大页（8 个 worker × 50GiB/worker）；Memcache 池由 zd 镜像内 MultiConnector/AscendStoreConnector 使用；
- P 端启用 PR22892（`prefill_context_kv_only`）和 zd 调优参数；D 端保持 zd D 侧调优参数。

---

## 1. 前置条件

- 4 台 Atlas A2（910B3，每台 8×64GB），ARM64、8 个 NUMA；rootful Docker 正常；
- 驱动版本 **26.1.3**（脚本检查 `/usr/local/Ascend/driver/version.info`）；
- 每台内存 1024G（脚本要求 `MemTotal≥900GiB`，预留前 `MemAvailable≥700GiB`）；现有大页为 0；无运行中的 docker 容器、无 `/dev/davinci*` 占用；
- 每台机器同一绝对路径可读 **`DeepSeek-V4.1-Flash-1017-w8a8`** 权重（注意不是旧版 0731/W4A8）；
- 镜像归档已取得：`/art/dsv41-images/dsv41_v261213.tar.gz`（约 8.3G，SHA256 `88b066ce...00418d939`）；
- Docker 数据目录不要放在 100G 根分区（建议 `/art/docker`，确保 `df -h /art` 有足够空闲）；
- 4 台服务网/主机网互通（P1/P2/D1/D2 能互相 ping 通），NPU 间 HCCN 互联正常。

---

## 2. 拷贝目录并修改 `config.env`

把整个 `zd-tuning-4node-w8a8/` 目录拷贝到 **4 台机器相同绝对路径**（例如 `/root/zd-tuning-4node-w8a8`），修改 `config.env`：

```bash
P1_IP=103.165.0.40
P2_IP=103.165.0.41
D1_IP=103.165.0.42
D2_IP=103.165.0.43

P1_NIC=enp195s0f0
P2_NIC=enp195s0f0
D1_NIC=enp195s0f0
D2_NIC=enp195s0f0

MODEL_ROOT=/art
MODEL_PATH=/art/models/DeepSeek-V4.1-Flash-1017-w8a8
IMAGE=dsv41:v261213
IMAGE_DIR=/art/dsv41-images
CONTAINER_NAME=dsv41-4n-w8a8
PROXY_PORT=2999
EXPECTED_DRIVER=26.1.3

# 客户确认后改为 1（不要未确认就改）
CONFIRM_DRIVER_CANN=0
CONFIRM_WEIGHTS_W8A8=0
```

- 42/43 的网卡名如不是 `enp195s0f0`，用 `ip -br a` 确认后改；
- 权重目录名/路径按客户实际位置改，4 台必须一致；
- 镜像包放到每台 `/art/dsv41-images/dsv41_v261213.tar.gz`。

---

## 3. 四台宿主机分别执行：准备 → 预检 → 导镜像 → 大页 → 容器

以下在 **P1、P2、D1、D2 四台都执行**（脚本自动按本机 IP/NIC 识别角色）：

```bash
cd /root/zd-tuning-4node-w8a8
bash host/00_prepare.sh
bash host/01_precheck.sh
```

要求 `ALL PRECHECK PASSED`。确认项说明：
- `CONFIRM_DRIVER_CANN`：客户确认驱动 26.1.3 与镜像 CANN 9.3.0 配套；
- `CONFIRM_WEIGHTS_W8A8`：客户确认 4 台权重是同一份 `DeepSeek-V4.1-Flash-1017-w8a8` 且完整；
- 确认后在 `config.env` 改为 1 重新跑 `01_precheck.sh`。

导入镜像（四台都做）：

```bash
bash host/02_load_image.sh
```

脚本校验 `dsv41_v261213.tar.gz` SHA256、`docker load -i` 导入，并校验镜像架构 `arm64` 和 Image config ID `sha256:59aba7c0...a483588`。

预留大页（四台都做）：

```bash
bash host/03_reserve_hugepages.sh
```

预留 8×25600×2MiB = 400GiB/节点；要求主机空闲、可用内存≥700GiB、无既有大页；运行期设置，重启后重做。

创建并检查容器（四台都做）：

```bash
bash host/04_create_container.sh
bash host/05_check_container.sh
```

进入容器：

```bash
docker exec -it dsv41-4n-w8a8 bash
```

---

## 4. 启动服务（按顺序）

以下启动命令都在**容器内**执行，每个服务一个 tmux 窗口并保持前台运行。

### 4.1 P1 容器：启动 Meta 和 config-store

终端 1（P1 容器内）：

```bash
cd /root/zd-tuning-4node-w8a8
bash prefill/start_meta.sh
```

终端 2（P1 容器内）：

```bash
cd /root/zd-tuning-4node-w8a8
bash prefill/start_config_store.sh
```

确认 P1 端口：

```bash
ss -lnt | grep -E ':(5000|6000|6001|8000)[[:space:]]'
```

预期能看到 `5000`（Meta）、`6001`（config-store）、`8000`（metrics）。

### 4.2 启动两台 Prefill（P1 + P2）

P1 容器内：

```bash
cd /root/zd-tuning-4node-w8a8
bash prefill/start_prefill.sh p1
```

P2 容器内：

```bash
cd /root/zd-tuning-4node-w8a8
bash prefill/start_prefill.sh p2
```

预期：每台 2 个 DP engine（端口 7100、7101），4 个引擎全部 `Application startup complete.`

### 4.3 启动两台 Decode（D1 + D2）

D1 容器内：

```bash
cd /root/zd-tuning-4node-w8a8
bash decode/start_decode.sh d1
```

D2 容器内：

```bash
cd /root/zd-tuning-4node-w8a8
bash decode/start_decode.sh d2
```

预期：每台 4 个 DP engine（端口 7100~7103），共 8 个引擎全部 `Application startup complete.`

### 4.4 确认 12 个后端全部就绪

任意容器内执行：

```bash
cd /root/zd-tuning-4node-w8a8
bash verify/verify_service.sh --backends-only
```

要求：4 个 Prefill + 8 个 Decode `/health` 全部 HTTP 200，最后输出 `ALL VERIFY PASSED`。

### 4.5 P1 容器：启动 Proxy

P1 容器另开终端：

```bash
cd /root/zd-tuning-4node-w8a8
bash prefill/start_proxy.sh
```

Proxy 注册 4 个 Prefill 端点 + 8 个 Decode 端点，端口 `2999`。

### 4.6 最终验证

```bash
cd /root/zd-tuning-4node-w8a8
bash verify/verify_service.sh --with-chat
```

预期：12 后端 + Proxy + `/v1/models` + chat 请求通过，输出 `ALL VERIFY PASSED`。

可选查看 Memcache 池指标：

```bash
bash verify/pool_metrics.sh
```

---

## 5. 停止、复启

停止顺序（各终端 `Ctrl+C`）：

1. P1 Proxy；
2. D1、D2 的 `start_decode.sh`；
3. P1、P2 的 `start_prefill.sh`；
4. P1 的 `start_config_store.sh`、`start_meta.sh`；
5. 四台容器内 `npu-smi info` 确认无进程，退出容器。

停容器（四台分别执行，保留容器）：

```bash
bash host/06_stop_container.sh
```

复启容器：

```bash
docker start dsv41-4n-w8a8
```

再按第 4 节顺序启动服务。主机重启后大页丢失，需重新执行 `host/03_reserve_hugepages.sh`。

---

## 6. 常见问题

| 现象 | 处理 |
| --- | --- |
| 预检报确认开关未确认 | 客户确认驱动/CANN 与 W8A8 权重身份后，把 `CONFIRM_*` 改 1 重跑 `01_precheck.sh` |
| 驱动版本不是 26.1.3 | 按客户环境处理，不自行升级/降级驱动 |
| MemTotal/MemAvailable 不满足 | 清理内存或重建主机环境；不要跳过 400GiB 大页预留前提 |
| 主机不空闲（有运行容器或 `/dev/davinci` 占用） | 让客户确认并释放，脚本不抢占 |
| `docker load` 空间不足 | 把 Docker data-root 迁到有余量的盘（如 `/art/docker`）；镜像包也放 `/art` |
| 权重缺失/路径不一致 | 4 台都要能读到同一绝对路径的 W8A8 权重（不能用旧版 0731 或 W4A8 替代） |
| start 脚本提示 Meta 端口不可达 | 先确认 P1 的 `start_meta.sh`、`start_config_store.sh` 已运行，5000/6001/8000 可达 |
| 后端 `/health` 非 200 | 看对应节点启动终端里的 `ERROR`/`Traceback`，检查 HCCL/显存/量化/端口 |
| Proxy 200 但请求失败 | 确认 12 个后端 `/health` 全 200，再看 Proxy 终端日志 |
| 启动很慢 | 权重加载/图捕获，等待 `Application startup complete.` |

重要提醒：本目录的 zd 调优镜像和参数原本在 W4A8 2P1D 上验证；W8A8 四机布局下首次运行请重点检查：
- P 端 `prefill_context_kv_only`/`enable_fused_mc2` 是否与 W8A8 兼容；
- 显存/KV 预算（`gpu-memory-utilization 0.97`、`kv-cache-memory-bytes`）是否适配 W8A8；
- Memcache 池和大页是否正常初始化；如果异常，需要回到官方 W8A8 配方或与 zd 确认参数。

---

## 7. 目录文件

```text
zd-tuning-4node-w8a8/
  README.md                     本文档
  config.env                    唯一配置文件（4 台 IP/NIC/权重/镜像/确认开关）
  config/                       由 host/00_prepare.sh 生成 meta.conf/mmc-local.conf
  common/launch_online_dp.py    官方 DP 启动器
  host/common.sh                宿主机公共函数（docker/镜像校验等）
  host/00_prepare.sh            生成运行时配置
  host/01_precheck.sh           环境/权重/主机空闲/确认项预检
  host/check_host.py            预检 Python 实现
  host/02_load_image.sh         校验并导入 dsv41:v261213 镜像
  host/03_reserve_hugepages.sh  预留 400GiB 大页
  host/reserve_hugepages.py     大页预留实现
  host/04_create_container.sh   创建容器
  host/05_check_container.sh    校验容器依赖与 NPU
  host/06_stop_container.sh     停止容器（保留）
  prefill/run_dp_template.sh    P 端调优模板（PR22892 + Memcache）
  prefill/start_meta.sh         启动 MetaService（P1）
  prefill/start_config_store.sh 启动 config-store（P1）
  prefill/start_prefill.sh      启动 P1/P2（DP4/TP4）
  prefill/start_proxy.sh        启动 Proxy（P1:2999）
  decode/run_dp_template.sh     D 端调优模板（Memcache）
  decode/start_decode.sh        启动 D1/D2（DP8/TP2）
  verify/verify_service.sh      12 后端/Proxy/chat 验证
  verify/pool_metrics.sh        Memcache 池指标检查（可选）
  bench/AISBench测试方案.md     AISBench 性能测试矩阵/缓存命中与不命中方案
```
