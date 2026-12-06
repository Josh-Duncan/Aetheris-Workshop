#!/usr/bin/env python3
"""GPU Diagnostic Probe - Gate 4A research utility.
Reads GPU telemetry from IORegistry AGXAcceleratorG17X PerformanceStatistics.
Usage: python3 gpu-diagnostic.py [--samples N] [--interval SEC] [--workload]
"""

import subprocess
import re
import time
import sys
import argparse
import json
import os
from datetime import datetime


def read_gpu_stats():
    try:
        r = subprocess.run(
            ['ioreg', '-r', '-d', '1', '-w', '500', '-c', 'AGXAccelerator'],
            capture_output=True, text=True, timeout=5
        )
        m = re.search(r'"PerformanceStatistics" = \{(.*?)\}\s*\n', r.stdout, re.DOTALL)
        if not m:
            return None
        block = m.group(1)
        stats = {}
        for item in block.split(','):
            item = item.strip()
            if '=' in item and '"' in item:
                key, val = item.split('=', 1)
                stats[key.strip('" ')] = val.strip()
        return stats
    except Exception as e:
        print(f"  [ERROR] {e}", file=sys.stderr)
        return None


def run_gpu_workload(duration_seconds=2.0):
    loader = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                          "gpu-load-test", ".build", "debug", "gpu-load-test")
    if not os.path.isfile(loader):
        build_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "gpu-load-test")
        r = subprocess.run(["swift", "build"], cwd=build_dir,
                           capture_output=True, text=True, timeout=60)
        if r.returncode != 0:
            print("  [ERROR] gpu-load-test build failed", file=sys.stderr)
            return
        loader = os.path.join(build_dir, ".build", "debug", "gpu-load-test")
        if not os.path.isfile(loader):
            print("  [ERROR] gpu-load-test binary not found", file=sys.stderr)
            return
    args = [loader, "--duration", str(duration_seconds), "--intensity", "1.0",
            "--warmup", "0.1", "--cooldown", "0.1",
            "--report-interval", str(max(0.1, duration_seconds / 4)),
            "--profile", "sustained", "--memory-mb", "32"]
    r = subprocess.run(args, capture_output=True, text=True, timeout=max(10, duration_seconds + 5))
    for line in reversed(r.stdout.splitlines()):
        try:
            obj = json.loads(line)
            if obj.get("phase") == "complete":
                subs = obj.get("submittedCommands", "?")
                comps = obj.get("completedCommands", "?")
                print(f"  GPU workload: {subs} submitted, {comps} completed in {duration_seconds}s")
                return
        except json.JSONDecodeError:
            continue
    print(f"  GPU workload: ran {duration_seconds}s")
    for line in r.stderr.strip().splitlines():
        if not line.startswith("{"):
            print(f"  {line}")

def main():
    parser = argparse.ArgumentParser(description='GPU Diagnostic Probe')
    parser.add_argument('--samples', '-n', type=int, default=5)
    parser.add_argument('--interval', '-i', type=float, default=0.5)
    parser.add_argument('--workload', '-w', action='store_true')
    args = parser.parse_args()

    print("=== Macroscope GPU Diagnostic Probe ===")
    print(f"Samples: {args.samples}, Interval: {args.interval}s, Workload: {args.workload}")
    print("")

    def print_sample(i, stats):
        ts = datetime.now().strftime("%H:%M:%S")
        du_raw = stats.get("Device Utilization %", "?")
        ru_raw = stats.get("Renderer Utilization %", "?")
        tu_raw = stats.get("Tiler Utilization %", "?")
        am = stats.get("Alloc system memory", "?")
        im = stats.get("In use system memory", "?")
        rc = stats.get("recoveryCount", "?")
        # Strip % suffix if present and convert to int
        def parse_pct(v):
            if isinstance(v, str):
                v = v.rstrip("%")
                try: return int(v)
                except: return v
            return v
        du = parse_pct(du_raw)
        ru = parse_pct(ru_raw)
        tu = parse_pct(tu_raw)
        am_mb = int(am) // 1000000 if isinstance(am, str) and am.isdigit() else am
        im_mb = int(im) // 1000000 if isinstance(im, str) and im.isdigit() else im
        print(f"  [{i:02d}] {ts}  Device={du}%  Renderer={ru}%  Tiler={tu}%  "
              f"Alloc={am_mb}MB  InUse={im_mb}MB  Recovery={rc}  "
              f"(raw: D={du_raw!r} R={ru_raw!r} T={tu_raw!r})")

    if args.workload:
        print("--- Baseline (idle) ---")
        for i in range(min(3, args.samples)):
            s = read_gpu_stats()
            print_sample(i, s) if s else print(f"  [{i:02d}] FAILED")
            if i < min(3, args.samples) - 1:
                time.sleep(args.interval)
        print()
        print("--- GPU workload 2s ---")
        run_gpu_workload(2.0)
        print()
        print("--- Post-workload ---")
        for i in range(max(0, args.samples - 3)):
            s = read_gpu_stats()
            print_sample(i + 3, s) if s else print(f"  [{i+3:02d}] FAILED")
            if i < max(0, args.samples - 3) - 1:
                time.sleep(args.interval)
    else:
        print("--- Idle sampling ---")
        for i in range(args.samples):
            s = read_gpu_stats()
            print_sample(i, s) if s else print(f"  [{i:02d}] FAILED")
            if i < args.samples - 1:
                time.sleep(args.interval)


if __name__ == "__main__":
    main()