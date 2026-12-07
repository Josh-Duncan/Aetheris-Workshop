#!/usr/bin/env python3
"""sensor-mapping.py -- Synchronized temperature sensor mapping experiment.

Runs bounded CPU and GPU workloads while recording all 14 PMU tdie
temperature sensors, CPU utilization, GPU utilization, and macOS
thermal state. Emits structured JSONL evidence for analysis.

Usage:
    python3 scripts/sensor-mapping.py [--duration SEC] [--interval SEC] [--output FILE]

Phases (default 60s each):
    A. Baseline (idle)
    B. CPU-only workload
    C. Recovery (idle)
    D. GPU-only workload
    E. Recovery (idle)
"""
import argparse
import json
import re
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path


# Derive project root from the script's own location so the tool works
# regardless of where the repository is cloned or which directory it is
# invoked from.
_PROJECT_ROOT = Path(__file__).resolve().parent.parent
DIAG_TOOL = _PROJECT_ROOT / "scripts" / "smc-hid-event-diagnostic" / ".build" / "debug" / "smc-hid-event-diagnostic"
GPU_TOOL = _PROJECT_ROOT / "scripts" / "gpu-load-test" / ".build" / "debug" / "gpu-load-test"
# Public alias kept for backward compatibility with any code that references it.
PROJECT_ROOT = _PROJECT_ROOT


def iso_ts():
    return datetime.now(timezone.utc).isoformat()


def emit(record):
    print(json.dumps(record, default=str, sort_keys=True))
    sys.stdout.flush()


def get_cpu_utilization():
    try:
        r = subprocess.run(
            ["top", "-l", "1", "-n", "0"],
            capture_output=True, text=True, timeout=5
        )
        for line in r.stdout.splitlines():
            m = re.search(r"CPU usage:\s*(\d+\.?\d*)\s*% user.*?(\d+\.?\d*)\s*% sys.*?(\d+\.?\d*)\s*% idle", line)
            if m:
                user = float(m.group(1))
                sys_p = float(m.group(2))
                return round(user + sys_p, 2)
            m = re.search(r"(\d+\.?\d*)\s*% idle", line)
            if m:
                return round(100.0 - float(m.group(1)), 2)
        return None
    except Exception:
        return None


def get_thermal_state():
    try:
        r = subprocess.run(
            ["system_profiler", "SPThermalDataType", "-json"],
            capture_output=True, text=True, timeout=5
        )
        data = json.loads(r.stdout)
        # system_profiler returns {"SPThermalDataType": [...]}
        items = data.get("SPThermalDataType", [])
        if items:
            for key in ["baseSystemTemperature", "thermalCondition", "thermalState"]:
                if key in items[0]:
                    return str(items[0][key])
        # Fallback: use osascript to read thermal state
        r2 = subprocess.run(
            ["osascript", "-e",
             "return (do shell script \"python3 -c \\\"import subprocess,sys; r=subprocess.run(['top','-l','1','-n','0'],capture_output=True,text=True); [print(line) for line in r.stdout.splitlines() if 'CPU usage' in line]\\\"\")"],
            capture_output=True, text=True, timeout=5
        )
        return "unknown"
    except Exception:
        return "unknown"


def get_gpu_utilization():
    try:
        r = subprocess.run(
            ["ioreg", "-r", "-c", "AGXAcceleratorG17X"],
            capture_output=True, text=True, timeout=5
        )
        result = {}
        for line in r.stdout.splitlines():
            m = re.search(r'"Device Utilization %"\s*=\s*(\d+)', line)
            if m:
                result["device"] = int(m.group(1))
            m = re.search(r'"Renderer Utilization %"\s*=\s*(\d+)', line)
            if m:
                result["renderer"] = int(m.group(1))
            m = re.search(r'"Tiler Utilization %"\s*=\s*(\d+)', line)
            if m:
                result["tiler"] = int(m.group(1))
        return result
    except Exception:
        return {}


def get_temperature_readings():
    try:
        r = subprocess.run(
            [DIAG_TOOL],
            capture_output=True, text=True, timeout=15
        )
        sensors = []
        for line in r.stdout.strip().split("\n"):
            try:
                obj = json.loads(line)
                if obj.get("test") == "iohid_event_system":
                    for svc in obj.get("services", []):
                        if "tdie" in svc.get("name", "").lower():
                            sensors.append({
                                "name": svc["name"],
                                "celsius": svc.get("temp_celsius"),
                                "smc_key": svc.get("smc_key"),
                            })
            except (json.JSONDecodeError, KeyError):
                pass
        return sensors
    except Exception as e:
        return [{"error": str(e)}]


def run_cpu_workload(duration_sec):
    end = time.time() + duration_sec
    total = 0.0
    while time.time() < end:
        for _ in range(2_000_000):
            total += sys.float_info.min
        _ = total


def run_gpu_workload(duration_sec):
    try:
        subprocess.run(
            [GPU_TOOL, "--duration", str(duration_sec),
             "--intensity", "1.0", "--warmup", "0", "--cooldown", "0",
             "--report-interval", "9999"],
            capture_output=True, timeout=duration_sec + 5,
            cwd=PROJECT_ROOT
        )
    except subprocess.TimeoutExpired:
        pass
    except FileNotFoundError:
        print(f"gpu-load-test not found at {GPU_TOOL}", file=sys.stderr)


def measure_overhead():
    try:
        r = subprocess.run(
            ["ps", "-eo", "pid,rss,%cpu,args"],
            capture_output=True, text=True
        )
        for line in r.stdout.strip().split("\n"):
            if "Macroscope.app/Contents/MacOS/Macroscope" in line:
                # ps output: pid rss %cpu args...
                # Split carefully: first 3 fields are pid, rss, %cpu
                parts = line.split()
                if len(parts) >= 3:
                    return {"pid": parts[0], "rss_kb": int(parts[1]),
                            "cpu_percent": float(parts[2])}
    except Exception:
        pass
    return None


def main():
    parser = argparse.ArgumentParser(description="Sensor mapping experiment")
    parser.add_argument("--duration", type=float, default=60.0,
                        help="Seconds per phase")
    parser.add_argument("--interval", type=float, default=1.0,
                        help="Sampling interval in seconds")
    parser.add_argument("--output", type=str, default=None,
                        help="Output JSONL file (default: stdout)")
    args = parser.parse_args()

    out = open(args.output, "w") if args.output else sys.stdout
    orig_stdout = sys.stdout
    if args.output:
        sys.stdout = out

    hw = {}
    try:
        r = subprocess.run(
            ["system_profiler", "SPHardwareDataType", "-json"],
            capture_output=True, text=True, timeout=5
        )
        hw = json.loads(r.stdout)
    except Exception:
        pass

    overhead = measure_overhead()
    emit({"event": "experiment_start",
          "timestamp": iso_ts(),
          "hardware": hw,
          "overhead_snapshot": overhead,
          "config": {"duration_per_phase": args.duration,
                     "interval": args.interval}})

    phases = [
        ("baseline", None),
        ("cpu_workload", run_cpu_workload),
        ("recovery", None),
        ("gpu_workload", run_gpu_workload),
        ("recovery", None),
    ]

    for phase_name, workload_fn in phases:
        emit({"event": "phase_start", "phase": phase_name,
              "timestamp": iso_ts()})

        start = time.time()
        end = start + args.duration
        last_report = start

        while time.time() < end:
            now = time.time()
            if now - last_report >= args.interval:
                elapsed = now - start
                temps = get_temperature_readings()
                cpu = get_cpu_utilization()
                gpu = get_gpu_utilization()
                thermal = get_thermal_state()
                overhead = measure_overhead()

                record = {
                    "event": "sample",
                    "timestamp": iso_ts(),
                    "elapsed_seconds": round(elapsed, 2),
                    "phase": phase_name,
                    "cpu_util_percent": cpu,
                    "gpu": gpu,
                    "thermal_state": thermal,
                    "sensors": temps,
                    "overhead": overhead,
                }
                emit(record)
                last_report = now

            if workload_fn:
                try:
                    workload_fn(min(args.interval * 2, args.duration))
                except Exception:
                    pass
            else:
                time.sleep(min(args.interval, 0.5))

        emit({"event": "phase_end", "phase": phase_name,
              "timestamp": iso_ts()})

    emit({"event": "experiment_end",
          "timestamp": iso_ts()})
    sys.stdout = orig_stdout
    if args.output:
        out.close()
        print(f"Results written to {args.output}", file=sys.stderr)


if __name__ == "__main__":
    main()