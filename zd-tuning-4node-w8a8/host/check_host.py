#!/usr/bin/env python3
"""Read-only host/model precheck for zd tuning 1P1D."""

import fcntl
import json
import os
import re
import socket
import struct
import subprocess
import sys
import time
from pathlib import Path


def env(name):
    return os.environ.get(name, "")


def iface_ip(nic):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        info = fcntl.ioctl(sock.fileno(), 0x8915, struct.pack("256s", nic.encode()[:15]))
    return socket.inet_ntoa(info[20:24])


def check_idle(problems):
    if not shutil_which("docker"):
        problems.append("未找到 docker")
        return
    try:
        ps_out = subprocess.run(
            ["docker", "ps", "--quiet"],
            capture_output=True, text=True, timeout=30,
        )
    except Exception as exc:
        problems.append(f"docker ps 失败: {exc}")
        return
    if ps_out.returncode != 0:
        problems.append("docker ps 失败: " + (ps_out.stderr.strip() or ps_out.stdout.strip()))
        return
    if ps_out.stdout.strip():
        problems.append("还有运行中的 docker 容器，主机不空闲")
    users = []
    for p in Path("/proc").glob("[0-9]*/fd"):
        try:
            descriptors = list(p.iterdir())
        except OSError:
            continue
        for fd in descriptors:
            try:
                target = str(fd.readlink())
            except (OSError, ValueError):
                continue
            if target.startswith("/dev/davinci") and target != "/dev/davinci_manager":
                users.append(str(p.parent.name) + ":" + target)
    if users:
        problems.append("存在占用 /dev/davinci 的进程，主机不空闲: " + ", ".join(users[:20]))


def shutil_which(name):
    for directory in os.environ.get("PATH", "").split(os.pathsep):
        candidate = Path(directory) / name
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    return None


def main():
    idle_only = "--idle-only" in sys.argv[1:]
    problems = []
    notes = []

    if idle_only:
        check_idle(problems)
        if problems:
            for item in problems:
                print("[FAIL] " + item)
            raise SystemExit(1)
        print("Host is idle: OK")
        return 0

    machine = os.uname().machine
    if machine != "aarch64":
        problems.append("uname -m 不是 aarch64: " + machine)

    mem = dict(line.split(":", 1) for line in Path("/proc/meminfo").read_text().splitlines())
    memory_gib = int(mem["MemTotal"].split()[0]) / 1024**2
    available_gib = int(mem["MemAvailable"].split()[0]) / 1024**2
    if memory_gib < 900:
        problems.append(f"MemTotal 小于 900GiB（当前 {memory_gib:.1f}GiB）")
    if available_gib < 700:
        problems.append(f"MemAvailable 小于 700GiB（当前 {available_gib:.1f}GiB），不满足 400GiB 大页预留前提")
    if int(mem.get("HugePages_Total", "0 0").split()[0]) != 0:
        problems.append("已存在大页预留，脚本不会覆盖，请客户确认归属")
    if int(mem.get("Hugepagesize", "0 kB").split()[0]) != 2048:
        problems.append("Hugepagesize 不是 2048 kB（2MiB）")

    nodes = list(Path("/sys/devices/system/node").glob("node[0-9]*"))
    if len(nodes) != 8:
        problems.append(f"NUMA 节点数为 {len(nodes)}，需要 8 个")

    for i in range(8):
        if not Path(f"/dev/davinci{i}").exists():
            problems.append(f"缺少 /dev/davinci{i}")
    required = [
        "/dev/davinci_manager", "/dev/devmm_svm", "/dev/hisi_hdc",
        "/usr/local/dcmi", "/usr/local/sbin/npu-smi",
        "/usr/local/Ascend/driver/lib64", "/usr/local/Ascend/driver/version.info",
        "/usr/local/Ascend/driver/tools/hccn_tool", "/etc/ascend_install.info", "/etc/hccn.conf",
    ]
    for path in required:
        if not Path(path).exists():
            problems.append("缺少路径: " + path)

    driver_text = ""
    if Path("/usr/local/Ascend/driver/version.info").exists():
        driver_text = Path("/usr/local/Ascend/driver/version.info").read_text()
    versions = dict(re.findall(r"^([^=\n]+)=([^\n]+)", driver_text, re.M))
    actual_driver = versions.get("Version", "unknown")
    if actual_driver != env("EXPECTED_DRIVER"):
        problems.append(f"驱动版本 {actual_driver} != 期望 {env('EXPECTED_DRIVER')}")

    if not shutil_which("docker"):
        problems.append("未找到 docker")
    else:
        try:
            info = subprocess.run(["docker", "info"], capture_output=True, text=True, timeout=30)
            if info.returncode != 0:
                problems.append("docker info 失败: " + (info.stderr.strip() or info.stdout.strip()))
        except Exception as exc:
            problems.append("docker info 失败: " + str(exc))
    if not Path(env("IMAGE_DIR")).is_dir():
        problems.append("镜像目录不存在: " + env("IMAGE_DIR"))
    if not Path(env("IMAGE_DIR"), "dsv41_v261213.tar.gz").is_file():
        problems.append("缺少镜像归档: " + str(Path(env("IMAGE_DIR"), "dsv41_v261213.tar.gz")))

    for key in ("CONFIRM_DRIVER_CANN", "CONFIRM_WEIGHTS_W8A8"):
        if env(key) != "1":
            problems.append(f"{key} 尚未确认为 1")

    local_roles = []
    for role, ip, nic in (
        ("P1", env("P1_IP"), env("P1_NIC")),
        ("P2", env("P2_IP"), env("P2_NIC")),
        ("D1", env("D1_IP"), env("D1_NIC")),
        ("D2", env("D2_IP"), env("D2_NIC")),
    ):
        try:
            local_ip = iface_ip(nic)
        except OSError:
            continue
        if local_ip == ip:
            local_roles.append(role)
    if len(local_roles) != 1:
        problems.append("当前主机必须恰好匹配 P1/P2/D1/D2 一个角色 IP/NIC")
    role = local_roles[0] if len(local_roles) == 1 else "unknown"

    weights = Path(env("MODEL_PATH"))
    model_config = {}
    try:
        model_config = json.loads((weights / "config.json").read_text())
    except (OSError, ValueError) as exc:
        problems.append("无法读取权重 config.json: " + str(exc))
    indexes = list(weights.glob("*.safetensors.index.json"))
    shards = list(weights.glob("*.safetensors"))
    if not shards:
        problems.append("权重目录没有 safetensors 分片")
    if not any(weights.glob("*tokenizer*")):
        problems.append("权重目录没有 tokenizer 文件")
    references = set()
    for index in indexes:
        try:
            weight_map = json.loads(index.read_text())["weight_map"]
            if not isinstance(weight_map, dict) or not all(isinstance(v, str) for v in weight_map.values()):
                raise ValueError("weight_map 格式不正确")
            references.update(weight_map.values())
        except Exception as exc:
            problems.append(f"权重索引无效 {index.name}: {exc}")
    for name in references:
        rel = Path(name)
        if rel.is_absolute() or ".." in rel.parts or not (weights / rel).is_file():
            problems.append("缺少/非法权重分片: " + name)
    shard_bytes = sum(p.stat().st_size for p in shards)
    notes.append("760G 是磁盘大小，不代表常驻内存")
    notes.append("未做全量分片 SHA 扫描，权重身份需客户确认")

    npu_info = ""
    if Path("/usr/local/sbin/npu-smi").exists():
        try:
            proc = subprocess.run(["/usr/local/sbin/npu-smi", "info"], capture_output=True, text=True, timeout=45)
            npu_info = proc.stdout + proc.stderr
            if proc.returncode != 0:
                problems.append("npu-smi info 返回失败")
        except Exception as exc:
            problems.append("npu-smi 执行失败: " + str(exc))

    check_idle(problems)

    report = {
        "captured_at": time.time(),
        "role": role,
        "local_roles": local_roles,
        "memory_gib": memory_gib,
        "available_gib": available_gib,
        "numa_nodes": len(nodes),
        "driver_version": actual_driver,
        "model_type": model_config.get("model_type"),
        "architectures": model_config.get("architectures"),
        "quantization_config": model_config.get("quantization_config"),
        "safetensors_shards": len(shards),
        "safetensors_shard_bytes": shard_bytes,
        "index_referenced_shards": len(references),
        "npu_info": npu_info,
        "notes": notes,
        "problems": problems,
        "ready": not problems,
    }
    log_dir = Path(env("ROOT_DIR")) / "logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    log_path = log_dir / f"host-check-{socket.gethostname()}-{time.time_ns()}.json"
    log_path.write_text(json.dumps(report, ensure_ascii=False, indent=2))

    print(f"role={role} memory_gib={memory_gib:.1f} available_gib={available_gib:.1f} numa={len(nodes)}")
    print(f"driver={actual_driver} model_type={model_config.get('model_type')} shards={len(shards)} shard_bytes={shard_bytes}")
    for note in notes:
        print("[NOTE] " + note)
    if problems:
        for item in problems:
            print("[FAIL] " + item)
    else:
        print("ALL PRECHECK PASSED")
    print("Inventory saved: " + str(log_path))
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main())
