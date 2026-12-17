#!/usr/bin/env python3
"""Bounded 8-NUMA 400GiB hugepage reservation with ownership checks and rollback."""

import json
import os
import socket
import time
from pathlib import Path


def main():
    root = Path(os.environ["ROOT_DIR"])
    nodes = sorted(Path("/sys/devices/system/node").glob("node[0-9]*"),
                   key=lambda p: int(p.name[4:]))
    if len(nodes) != 8:
        raise SystemExit("Expected 8 NUMA nodes; no changes")
    mem = dict(line.split(":", 1) for line in Path("/proc/meminfo").read_text().splitlines())
    if int(mem["Hugepagesize"].split()[0]) != 2048:
        raise SystemExit("Expected 2MiB default hugepages; no changes")
    paths = [n / "hugepages/hugepages-2048kB/nr_hugepages" for n in nodes]
    original = {str(p): int(p.read_text()) for p in paths}
    if any(original.values()) or int(mem["HugePages_Total"].split()[0]):
        raise SystemExit("Existing hugepage reservations; verify ownership, do not overwrite")
    if int(mem["MemAvailable"].split()[0]) < 700 * 1024**2:
        raise SystemExit("Need at least 700GiB MemAvailable before a new 400GiB reservation")
    log_dir = root / "logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    backup = log_dir / ("hugepages-before-" + socket.gethostname() + "-" + str(time.time_ns()) + ".json")
    backup.write_text(json.dumps(original, indent=2))
    changed = []
    try:
        for p in paths:
            if int(p.read_text()) != original[str(p)]:
                raise RuntimeError("Page count changed concurrently; refusing update")
            changed.append(p)
            p.write_text("25600\n")
            if int(p.read_text()) != 25600:
                raise RuntimeError("NUMA page reservation incomplete")
        total = sum(int(p.read_text()) for p in paths)
        if total != 204800:
            raise RuntimeError("Expected total 204800 pages")
    except BaseException:
        for p in changed:
            p.write_text(str(original[str(p)]) + "\n")
        raise
    print("Reserved 204800 x 2MiB = 400GiB on this host. Backup: " + str(backup))
    print("Runtime reservation only; redo after a reboot, never during active model service.")


if __name__ == "__main__":
    main()
