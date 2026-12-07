#!/usr/bin/env python3
"""telemetry-validation analyzer -- Analyze and summarize harness output.

Processes JSONL telemetry output from the validation harness.

Produces:
  - Summary JSON with per-phase analysis
  - Markdown report with charts and insights
  - Sensor response analysis
  - Overhead measurement summary
"""

import argparse
import json
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional
from dataclasses import dataclass


@dataclass
class PhaseAnalysis:
    """Analyzed data for a single phase."""
    phase_name: str
    phase_index: int
    duration_seconds: float
    sample_count: int
    cpu_stats: Optional[Dict[str, float]] = None
    gpu_stats: Optional[Dict[str, Any]] = None
    temperature_stats: Optional[Dict[str, Dict[str, float]]] = None
    thermal_states: Optional[List[str]] = None
    macroscope_overhead: Optional[Dict[str, float]] = None
    harness_overhead: Optional[Dict[str, float]] = None
    sampling_latency_ms: Optional[Dict[str, float]] = None


class AnalysisEngine:
    """Processes harness output and produces analysis."""

    def __init__(self, jsonl_path: Path):
        self.jsonl_path = jsonl_path
        self.records = []
        self.metadata: Optional[Dict[str, Any]] = None
        self.phases: Dict[str, PhaseAnalysis] = {}
        self._load()

    def _load(self) -> None:
        """Load and validate JSONL file."""
        if not self.jsonl_path.exists():
            raise FileNotFoundError(f"JSONL file not found: {self.jsonl_path}")

        with open(self.jsonl_path, "r") as f:
            for line in f:
                try:
                    self.records.append(json.loads(line))
                except json.JSONDecodeError:
                    pass

    def analyze(self) -> None:
        """Run full analysis."""
        self._extract_metadata()
        self._analyze_phases()

    def _extract_metadata(self) -> None:
        """Extract experiment metadata."""
        for rec in self.records:
            if rec.get("type") == "experiment_metadata":
                self.metadata = rec
                return

    def _analyze_phases(self) -> None:
        """Analyze each phase."""
        current_phase = None
        phase_start_time = None
        phase_data: Dict[str, List[Dict[str, Any]]] = {}

        for rec in self.records:
            if rec.get("type") == "phase_marker":
                event = rec.get("event_type")
                phase_name = rec.get("phase_name")
                phase_index = rec.get("phase_index")

                if event == "phase_start":
                    current_phase = phase_name
                    phase_start_time = rec.get("monotonic_elapsed_seconds", 0)
                    phase_data[phase_name] = []
                elif event == "phase_end" and current_phase:
                    phase_duration = rec.get("monotonic_elapsed_seconds", 0) - (phase_start_time or 0)
                    self._create_phase_analysis(
                        current_phase,
                        phase_index,
                        phase_duration,
                        phase_data.get(current_phase, []),
                    )
                    current_phase = None

            elif rec.get("type") == "telemetry_sample" and current_phase:
                phase_data.setdefault(current_phase, []).append(rec)

    def _create_phase_analysis(
        self,
        phase_name: str,
        phase_index: int,
        duration: float,
        samples: List[Dict[str, Any]],
    ) -> None:
        """Create a PhaseAnalysis from collected samples."""
        analysis = PhaseAnalysis(
            phase_name=phase_name,
            phase_index=phase_index,
            duration_seconds=duration,
            sample_count=len(samples),
        )

        if samples:
            # CPU analysis
            cpu_values = [s.get("cpu_utilization_percent") for s in samples if s.get("cpu_utilization_percent") is not None]
            if cpu_values:
                analysis.cpu_stats = {
                    "avg": round(sum(cpu_values) / len(cpu_values), 2),
                    "min": round(min(cpu_values), 2),
                    "max": round(max(cpu_values), 2),
                }

            # GPU analysis
            gpu_devices = [s.get("gpu_device_utilization_percent") for s in samples if s.get("gpu_device_utilization_percent") is not None]
            if gpu_devices:
                analysis.gpu_stats = {
                    "device_avg": round(sum(gpu_devices) / len(gpu_devices), 2),
                    "device_min": min(gpu_devices),
                    "device_max": max(gpu_devices),
                }

            # Temperature analysis
            temp_by_sensor: Dict[str, List[float]] = {}
            for sample in samples:
                for sensor in sample.get("temperature_sensors", []):
                    name = sensor.get("name")
                    celsius = sensor.get("celsius")
                    if name and celsius is not None:
                        temp_by_sensor.setdefault(name, []).append(celsius)

            if temp_by_sensor:
                analysis.temperature_stats = {}
                for name, temps in sorted(temp_by_sensor.items()):
                    analysis.temperature_stats[name] = {
                        "baseline": round(temps[0], 1),
                        "min": round(min(temps), 1),
                        "max": round(max(temps), 1),
                        "delta": round(max(temps) - min(temps), 1),
                        "avg": round(sum(temps) / len(temps), 1),
                    }

            # Thermal state
            thermal_states = [s.get("thermal_state") for s in samples if s.get("thermal_state")]
            if thermal_states:
                analysis.thermal_states = list(dict.fromkeys(thermal_states))

            # Macroscope overhead
            macro_rss = [s.get("macroscope_process", {}).get("rss_kb") for s in samples if s.get("macroscope_process")]
            macro_cpu = [s.get("macroscope_process", {}).get("cpu_percent") for s in samples if s.get("macroscope_process")]
            if macro_rss or macro_cpu:
                analysis.macroscope_overhead = {}
                if macro_rss:
                    analysis.macroscope_overhead["rss_kb_avg"] = round(sum(macro_rss) / len(macro_rss), 0)
                if macro_cpu:
                    analysis.macroscope_overhead["cpu_percent_avg"] = round(sum(macro_cpu) / len(macro_cpu), 2)

            # Harness overhead
            harness_cpu = [s.get("harness_process", {}).get("cpu_percent") for s in samples if s.get("harness_process")]
            if harness_cpu:
                analysis.harness_overhead = {
                    "cpu_percent_avg": round(sum(harness_cpu) / len(harness_cpu), 2),
                }

            # Sampling latency
            latencies = [s.get("sample_collection_latency_ms") for s in samples if s.get("sample_collection_latency_ms") is not None]
            if latencies:
                analysis.sampling_latency_ms = {
                    "avg": round(sum(latencies) / len(latencies), 2),
                    "min": round(min(latencies), 2),
                    "max": round(max(latencies), 2),
                }

        self.phases[phase_name] = analysis

    def to_summary_dict(self) -> Dict[str, Any]:
        """Export analysis as a summary dictionary."""
        return {
            "metadata": self.metadata,
            "phases": {
                name: {
                    "phase_name": analysis.phase_name,
                    "phase_index": analysis.phase_index,
                    "duration_seconds": analysis.duration_seconds,
                    "sample_count": analysis.sample_count,
                    "cpu_stats": analysis.cpu_stats,
                    "gpu_stats": analysis.gpu_stats,
                    "temperature_stats": analysis.temperature_stats,
                    "thermal_states": analysis.thermal_states,
                    "macroscope_overhead": analysis.macroscope_overhead,
                    "harness_overhead": analysis.harness_overhead,
                    "sampling_latency_ms": analysis.sampling_latency_ms,
                }
                for name, analysis in self.phases.items()
            },
        }

    def to_markdown(self) -> str:
        """Generate a human-readable Markdown report."""
        lines = []

        # Header
        if self.metadata:
            lines.append("# Telemetry Validation Analysis Report")
            lines.append("")
            lines.append(f"**Experiment ID:** {self.metadata.get('experiment_id', 'unknown')}")
            lines.append(f"**Mode:** {self.metadata.get('mode', 'unknown')}")
            lines.append(f"**Hardware:** {self.metadata.get('hardware_model', '?')} / {self.metadata.get('chip', '?')}")
            lines.append(f"**macOS:** {self.metadata.get('macos_version', '?')}")
            lines.append(f"**Start:** {self.metadata.get('start_timestamp_utc', '?')}")
            lines.append("")

        # Phase summaries
        lines.append("## Phase Analysis")
        lines.append("")

        for phase_name in sorted(self.phases.keys(), key=lambda x: (self.phases[x].phase_index, x)):
            analysis = self.phases[phase_name]
            lines.append(f"### {phase_name} (Phase {analysis.phase_index})")
            lines.append(f"- **Duration:** {analysis.duration_seconds:.1f}s")
            lines.append(f"- **Samples:** {analysis.sample_count}")

            if analysis.cpu_stats:
                s = analysis.cpu_stats
                lines.append(f"- **CPU:** avg {s['avg']}% (min {s['min']}%, max {s['max']}%)")

            if analysis.gpu_stats:
                s = analysis.gpu_stats
                lines.append(f"- **GPU Device:** avg {s['device_avg']}% (min {s['device_min']}%, max {s['device_max']}%)")

            if analysis.thermal_states:
                lines.append(f"- **Thermal State:** {', '.join(analysis.thermal_states)}")

            if analysis.temperature_stats:
                lines.append("- **Temperature Sensors:**")
                for sensor_name in sorted(analysis.temperature_stats.keys()):
                    t = analysis.temperature_stats[sensor_name]
                    lines.append(
                        f"  - {sensor_name}: {t['min']}–{t['max']}°C "
                        f"(baseline {t['baseline']}°C, Δ{t['delta']}°C, avg {t['avg']}°C)"
                    )

            if analysis.macroscope_overhead:
                o = analysis.macroscope_overhead
                rss = f"{o.get('rss_kb_avg', '?')} KB" if "rss_kb_avg" in o else "?"
                cpu = f"{o.get('cpu_percent_avg', '?')}%" if "cpu_percent_avg" in o else "?"
                lines.append(f"- **Macroscope Overhead:** RSS avg {rss}, CPU avg {cpu}")

            if analysis.harness_overhead:
                o = analysis.harness_overhead
                cpu = f"{o.get('cpu_percent_avg', '?')}%" if "cpu_percent_avg" in o else "?"
                lines.append(f"- **Harness Overhead:** CPU avg {cpu}")

            if analysis.sampling_latency_ms:
                l = analysis.sampling_latency_ms
                lines.append(f"- **Sampling Latency:** avg {l['avg']:.2f}ms (min {l['min']:.2f}ms, max {l['max']:.2f}ms)")

            lines.append("")

        return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(
        description="Analyze telemetry-validation harness JSONL output"
    )
    parser.add_argument(
        "input",
        type=Path,
        help="Path to JSONL output file from harness.py",
    )
    parser.add_argument(
        "--summary",
        type=Path,
        default=None,
        help="Write JSON summary to this file",
    )
    parser.add_argument(
        "--report",
        type=Path,
        default=None,
        help="Write Markdown report to this file",
    )

    args = parser.parse_args()

    try:
        engine = AnalysisEngine(args.input)
        engine.analyze()

        # Write summary JSON
        if args.summary:
            with open(args.summary, "w") as f:
                json.dump(engine.to_summary_dict(), f, indent=2, default=str)
            print(f"Summary written to: {args.summary}", file=sys.stderr)

        # Write Markdown report
        if args.report:
            with open(args.report, "w") as f:
                f.write(engine.to_markdown())
            print(f"Report written to: {args.report}", file=sys.stderr)

        # Print summary to stdout if no files specified
        if not args.summary and not args.report:
            print(engine.to_markdown())

    except Exception as e:
        print(f"Error: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
