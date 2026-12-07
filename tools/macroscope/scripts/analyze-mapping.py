#!/usr/bin/env python3
"""Analyze sensor-mapping.jsonl output."""
import argparse
import json
import sys
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description="Analyze sensor-mapping.jsonl output")
    parser.add_argument("--input", "-i", default="/tmp/macroscope-sensor-mapping.jsonl",
                        help="Path to sensor-mapping JSONL output file")
    args = parser.parse_args()

    input_path = Path(args.input)
    if not input_path.exists():
        print(f"Error: input file not found: {input_path}", file=sys.stderr)
        sys.exit(1)

    records = []
    with open(input_path) as f:
        for line in f:
            try:
                records.append(json.loads(line))
            except Exception:
                pass

    phases = {}
    for r in records:
        p = r.get("phase", "")
        if p not in phases:
            phases[p] = {"sensors": [], "cpu": [], "gpu": [], "thermal": [], "overhead": []}
        if r.get("event") == "sample":
            phases[p]["sensors"].append(r.get("sensors", []))
            phases[p]["cpu"].append(r.get("cpu_util_percent"))
            phases[p]["gpu"].append(r.get("gpu", {}))
            phases[p]["thermal"].append(r.get("thermal_state"))
            phases[p]["overhead"].append(r.get("overhead"))

    for phase, data in phases.items():
        print("=== " + phase + " ===")
        print("  Samples: " + str(len(data["sensors"])))
        if data["sensors"]:
            all_temps = {}
            for slist in data["sensors"]:
                for s in slist:
                    name = s.get("name", "")
                    c = s.get("celsius")
                    if name and c is not None:
                        all_temps.setdefault(name, []).append(c)
            for name in sorted(all_temps.keys()):
                vals = all_temps[name]
                print("  " + name + ": min=" + str(round(min(vals), 1)) + "C max=" + str(round(max(vals), 1)) + "C base=" + str(round(vals[0], 1)) + "C delta=" + str(round(max(vals) - min(vals), 1)) + "C")
        cpus = [c for c in data["cpu"] if c is not None]
        if cpus:
            print("  CPU: avg=" + str(round(sum(cpus)/len(cpus), 1)) + "% min=" + str(round(min(cpus), 1)) + "% max=" + str(round(max(cpus), 1)) + "%")
        else:
            print("  CPU: no data")
        gpus = [g for g in data["gpu"] if g and g.get("device")]
        if gpus:
            devs = [g.get("device", 0) for g in gpus]
            print("  GPU device: avg=" + str(round(sum(devs)/len(devs))) + "% min=" + str(min(devs)) + "% max=" + str(max(devs)) + "%")
        else:
            print("  GPU: no data")
        ths = [t for t in data["thermal"] if t and t != "unknown"]
        print("  Thermal: " + (ths[-1] if ths else "unknown"))
        overs = [o for o in data["overhead"] if o]
        if overs:
            rss_vals = [o["rss_kb"] for o in overs]
            cpu_vals = [o["cpu_percent"] for o in overs]
            print("  Macroscope: avg RSS=" + str(round(sum(rss_vals)/len(rss_vals))) + "KB avg CPU=" + str(round(sum(cpu_vals)/len(cpu_vals), 1)) + "%")
        else:
            print("  Macroscope overhead: no data")
        print()


if __name__ == "__main__":
    main()
