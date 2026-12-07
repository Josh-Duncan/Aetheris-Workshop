#!/usr/bin/env python3
"""telemetry-validation harness -- Unified reusable telemetry collection and analysis.

A coordinated framework for validating Macroscope telemetry behavior through
synchronized data collection, controlled workload generation, and analysis.

Collects:
  - CPU utilization (via top)
  - GPU utilization (via IORegistry)
  - Temperature sensors (via IOHID event system)
  - Thermal state (via system_profiler)
  - Process overhead (Macroscope and harness)
  - Synchronized timestamps (UTC + monotonic)

Modes:
  - observe: Collect telemetry without workloads
  - cpu: CPU-only workload
  - gpu: GPU-only workload
  - sequential-cpu-gpu: Run CPU test, then GPU test

Usage:
    python3 scripts/telemetry-validation/harness.py \\
        --mode observe \\
        --duration 60 \\
        --output /tmp/telemetry-observe.jsonl

    python3 scripts/telemetry-validation/harness.py \\
        --mode cpu \\
        --baseline 60 --workload 60 --recovery 60 \\
        --output /tmp/telemetry-cpu.jsonl
"""

import argparse
import json
import os
import re
import signal
import subprocess
import sys
import time
from dataclasses import dataclass, asdict, field
from datetime import datetime, timezone
from pathlib import Path
from threading import Event, Thread
from typing import Any, Dict, List, Optional


# Derive project root from script location
_SCRIPT_DIR = Path(__file__).resolve().parent
_PROJECT_ROOT = _SCRIPT_DIR.parent.parent
SMC_HID_TOOL = _PROJECT_ROOT / "scripts" / "smc-hid-event-diagnostic" / ".build" / "debug" / "smc-hid-event-diagnostic"
GPU_LOAD_TOOL = _PROJECT_ROOT / "scripts" / "gpu-load-test" / ".build" / "debug" / "gpu-load-test"


@dataclass
class TelemetrySample:
    """A single point-in-time telemetry measurement."""
    timestamp_utc: str
    monotonic_elapsed_seconds: float
    sample_sequence: int
    workload_phase: str
    cpu_utilization_percent: Optional[float] = None
    gpu_device_utilization_percent: Optional[int] = None
    gpu_renderer_utilization_percent: Optional[int] = None
    gpu_tiler_utilization_percent: Optional[int] = None
    temperature_sensors: List[Dict[str, Any]] = field(default_factory=list)
    thermal_state: Optional[str] = None
    macroscope_process: Optional[Dict[str, Any]] = None
    harness_process: Optional[Dict[str, Any]] = None
    sample_collection_latency_ms: Optional[float] = None
    errors: List[str] = field(default_factory=list)

    def to_dict(self) -> Dict[str, Any]:
        return asdict(self)


@dataclass
class ExperimentMetadata:
    """Experiment configuration and runtime metadata."""
    experiment_id: str
    start_timestamp_utc: str
    mode: str
    phase_config: Dict[str, Any]
    hardware_model: Optional[str] = None
    chip: Optional[str] = None
    macos_version: Optional[str] = None
    collector_versions: Dict[str, str] = field(default_factory=dict)
    sampling_interval_seconds: float = 1.0


@dataclass
class PhaseRecord:
    """Start/stop marker for a workload phase."""
    event_type: str  # "phase_start" or "phase_end"
    timestamp_utc: str
    monotonic_elapsed_seconds: float
    phase_name: str
    phase_index: int


class Clock:
    """Monotonic and UTC time utilities."""

    def __init__(self):
        self._start_monotonic = time.monotonic()
        self._start_utc = datetime.now(timezone.utc)

    def monotonic_elapsed(self) -> float:
        """Elapsed seconds since Clock creation."""
        return time.monotonic() - self._start_monotonic

    def utc_now_iso(self) -> str:
        """Current UTC time as ISO 8601 string."""
        return datetime.now(timezone.utc).isoformat()

    def utc_start(self) -> str:
        """Clock creation time as ISO 8601 string."""
        return self._start_utc.isoformat()


class Collector:
    """Synchronized telemetry collection from multiple sources."""

    def __init__(self, sampling_interval: float = 1.0):
        self.sampling_interval = sampling_interval
        self.clock = Clock()
        self.sample_count = 0
        self.smc_hid_cache: Optional[Dict[str, Any]] = None
        self.smc_hid_cache_time = 0.0

    def get_cpu_utilization(self) -> Optional[float]:
        """Read host CPU utilization from top."""
        try:
            r = subprocess.run(
                ["top", "-l", "1", "-n", "0"],
                capture_output=True, text=True, timeout=5
            )
            for line in r.stdout.splitlines():
                # Try to find: "CPU usage: 12.34% user, 5.67% sys, 81.99% idle"
                m = re.search(
                    r"CPU usage:\s*([\d.]+)%\s*user.*?([\d.]+)%\s*sys.*?([\d.]+)%\s*idle",
                    line
                )
                if m:
                    user = float(m.group(1))
                    sys = float(m.group(2))
                    return round(user + sys, 2)
                # Fallback: idle percentage
                m = re.search(r"(\d+\.?\d*)\s*% idle", line)
                if m:
                    return round(100.0 - float(m.group(1)), 2)
            return None
        except Exception:
            return None

    def get_gpu_utilization(self) -> Optional[Dict[str, int]]:
        """Read GPU utilization from IORegistry AGXAcceleratorG17X."""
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
            return result if result else None
        except Exception:
            return None

    def _get_temperature_readings_from_cache(self) -> List[Dict[str, Any]]:
        """Get temperature readings, using cached smc-hid output if recent."""
        now = time.time()
        # Cache for up to 2 seconds
        if self.smc_hid_cache is not None and (now - self.smc_hid_cache_time) < 2.0:
            return self.smc_hid_cache
        return self._get_temperature_readings_uncached()

    def _get_temperature_readings_uncached(self) -> List[Dict[str, Any]]:
        """Read all validated PMU tdie sensors via smc-hid-event-diagnostic."""
        if not SMC_HID_TOOL.exists():
            return []
        try:
            r = subprocess.run(
                [str(SMC_HID_TOOL)],
                capture_output=True, text=True, timeout=15
            )
            sensors = []
            for line in r.stdout.strip().split("\n"):
                if not line:
                    continue
                try:
                    obj = json.loads(line)
                    if obj.get("test") == "iohid_event_system":
                        for svc in obj.get("services", []):
                            if "tdie" in svc.get("name", "").lower():
                                sensors.append({
                                    "name": svc["name"],
                                    "celsius": svc.get("temp_celsius"),
                                    "smc_key": svc.get("smc_key"),
                                    "available": svc.get("available", False),
                                })
                except (json.JSONDecodeError, KeyError, TypeError):
                    pass
            self.smc_hid_cache = sensors
            self.smc_hid_cache_time = time.time()
            return sensors
        except Exception:
            return []

    def get_temperature_readings(self) -> List[Dict[str, Any]]:
        """Read temperature sensors with optional caching."""
        return self._get_temperature_readings_from_cache()

    def get_thermal_state(self) -> Optional[str]:
        """Read macOS thermal state via system_profiler."""
        try:
            r = subprocess.run(
                ["system_profiler", "SPThermalDataType", "-json"],
                capture_output=True, text=True, timeout=5
            )
            data = json.loads(r.stdout)
            items = data.get("SPThermalDataType", [])
            if items:
                # Prefer thermalState, then thermalCondition, then baseSystemTemperature
                for key in ["thermalState", "thermalCondition", "baseSystemTemperature"]:
                    if key in items[0]:
                        return str(items[0][key])
            return None
        except Exception:
            return None

    def get_process_metrics(self, process_filter: str) -> Optional[Dict[str, Any]]:
        """Read process metrics (PID, RSS, CPU %) for a given process name."""
        try:
            r = subprocess.run(
                ["ps", "-eo", "pid,rss,%cpu,args"],
                capture_output=True, text=True, timeout=5
            )
            for line in r.stdout.strip().split("\n"):
                if process_filter in line:
                    parts = line.split()
                    if len(parts) >= 3:
                        try:
                            return {
                                "pid": int(parts[0]),
                                "rss_kb": int(parts[1]),
                                "cpu_percent": float(parts[2]),
                            }
                        except ValueError:
                            pass
            return None
        except Exception:
            return None

    def sample(self, phase_name: str, errors: Optional[List[str]] = None) -> TelemetrySample:
        """Collect a synchronized telemetry sample."""
        collection_start = time.time()
        self.sample_count += 1

        cpu = self.get_cpu_utilization()
        gpu_util = self.get_gpu_utilization()
        temps = self.get_temperature_readings()
        thermal = self.get_thermal_state()
        macroscope = self.get_process_metrics("Macroscope.app/Contents/MacOS/Macroscope")
        harness_self = self.get_process_metrics("harness.py")

        collection_end = time.time()
        latency_ms = (collection_end - collection_start) * 1000.0

        sample_errors = errors or []
        if cpu is None:
            sample_errors.append("cpu_unavailable")
        if not temps:
            sample_errors.append("temperatures_unavailable")

        return TelemetrySample(
            timestamp_utc=self.clock.utc_now_iso(),
            monotonic_elapsed_seconds=round(self.clock.monotonic_elapsed(), 2),
            sample_sequence=self.sample_count,
            workload_phase=phase_name,
            cpu_utilization_percent=cpu,
            gpu_device_utilization_percent=gpu_util.get("device") if gpu_util else None,
            gpu_renderer_utilization_percent=gpu_util.get("renderer") if gpu_util else None,
            gpu_tiler_utilization_percent=gpu_util.get("tiler") if gpu_util else None,
            temperature_sensors=temps,
            thermal_state=thermal,
            macroscope_process=macroscope,
            harness_process=harness_self,
            sample_collection_latency_ms=round(latency_ms, 2),
            errors=sample_errors,
        )


class WorkloadController:
    """Manages CPU and GPU workload execution."""

    def __init__(self):
        self.gpu_process: Optional[subprocess.Popen] = None
        self.cpu_stop_event = Event()

    def run_cpu_workload(self, duration_sec: float) -> None:
        """Execute bounded CPU-intensive computation."""
        end_time = time.time() + duration_sec
        self.cpu_stop_event.clear()
        total = 0.0
        while time.time() < end_time and not self.cpu_stop_event.is_set():
            # Enough iterations to keep CPU busy without excessive overhead
            for _ in range(1_000_000):
                total += 1.0 / (1.0 + abs(total))
        # Prevent compiler optimizations
        return None if total < 0 else None

    def run_gpu_workload(self, duration_sec: float) -> None:
        """Execute GPU-intensive Metal workload."""
        if not GPU_LOAD_TOOL.exists():
            raise RuntimeError(f"GPU load tool not found: {GPU_LOAD_TOOL}")
        try:
            self.gpu_process = subprocess.Popen(
                [
                    str(GPU_LOAD_TOOL),
                    "--duration", str(duration_sec),
                    "--intensity", "1.0",
                    "--warmup", "0",
                    "--cooldown", "0",
                    "--report-interval", "9999",
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            self.gpu_process.wait(timeout=duration_sec + 10)
        except subprocess.TimeoutExpired:
            if self.gpu_process:
                self.gpu_process.terminate()
                try:
                    self.gpu_process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    self.gpu_process.kill()
                    self.gpu_process.wait()
        except FileNotFoundError as e:
            raise RuntimeError(f"GPU load tool not executable: {GPU_LOAD_TOOL}") from e

    def cancel_cpu_workload(self) -> None:
        """Signal CPU workload to stop."""
        self.cpu_stop_event.set()

    def cancel_gpu_workload(self) -> None:
        """Terminate GPU workload."""
        if self.gpu_process and self.gpu_process.poll() is None:
            self.gpu_process.terminate()
            try:
                self.gpu_process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.gpu_process.kill()
                self.gpu_process.wait()


class HarnessExperiment:
    """Orchestrates a telemetry validation experiment."""

    def __init__(
        self,
        mode: str,
        output_path: Path,
        baseline_sec: float = 60,
        workload_sec: float = 60,
        recovery_sec: float = 60,
        sampling_interval: float = 1.0,
    ):
        self.mode = mode
        self.output_path = output_path
        self.baseline_sec = baseline_sec
        self.workload_sec = workload_sec
        self.recovery_sec = recovery_sec
        self.sampling_interval = sampling_interval

        self.collector = Collector(sampling_interval)
        self.controller = WorkloadController()
        self.stop_event = Event()
        self.cancelled = False

        # Prepare output file
        self.output_file = open(output_path, "w")

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_val, exc_tb):
        self.output_file.close()

    def _emit_record(self, record: Dict[str, Any]) -> None:
        """Write a record to output JSONL."""
        json.dump(record, self.output_file, default=str, sort_keys=True)
        self.output_file.write("\n")
        self.output_file.flush()

    def _emit_phase_marker(self, event_type: str, phase_name: str, phase_index: int) -> None:
        """Emit a phase start/end marker."""
        marker = PhaseRecord(
            event_type=event_type,
            timestamp_utc=self.collector.clock.utc_now_iso(),
            monotonic_elapsed_seconds=round(self.collector.clock.monotonic_elapsed(), 2),
            phase_name=phase_name,
            phase_index=phase_index,
        )
        self._emit_record({"type": "phase_marker", **asdict(marker)})

    def _run_phase(
        self,
        phase_name: str,
        phase_index: int,
        duration_sec: float,
        workload_fn=None,
    ) -> None:
        """Execute a single phase: collect samples with optional workload."""
        self._emit_phase_marker("phase_start", phase_name, phase_index)

        workload_thread: Optional[Thread] = None
        if workload_fn:
            workload_thread = Thread(target=workload_fn, args=(duration_sec,), daemon=False)
            workload_thread.start()

        end_time = time.time() + duration_sec
        last_sample_time = time.time()

        try:
            while time.time() < end_time and not self.stop_event.is_set():
                now = time.time()
                if now - last_sample_time >= self.sampling_interval:
                    sample = self.collector.sample(phase_name)
                    self._emit_record({"type": "telemetry_sample", **sample.to_dict()})
                    last_sample_time = now
                time.sleep(0.01)  # Prevent busy-waiting
        finally:
            if workload_thread:
                self.controller.cancel_cpu_workload()
                self.controller.cancel_gpu_workload()
                workload_thread.join(timeout=10)

        self._emit_phase_marker("phase_end", phase_name, phase_index)

    def _emit_metadata(self) -> None:
        """Emit experiment metadata."""
        hw = self._get_hardware_info()
        meta = ExperimentMetadata(
            experiment_id=self.collector.clock.utc_start().replace(":", "-"),
            start_timestamp_utc=self.collector.clock.utc_start(),
            mode=self.mode,
            phase_config={
                "baseline_seconds": self.baseline_sec,
                "workload_seconds": self.workload_sec,
                "recovery_seconds": self.recovery_sec,
            },
            hardware_model=hw.get("model"),
            chip=hw.get("chip"),
            macos_version=hw.get("macos_version"),
            sampling_interval_seconds=self.sampling_interval,
        )
        self._emit_record({"type": "experiment_metadata", **asdict(meta)})

    @staticmethod
    def _get_hardware_info() -> Dict[str, Optional[str]]:
        """Gather hardware and OS information."""
        info = {"model": None, "chip": None, "macos_version": None}
        try:
            r = subprocess.run(
                ["system_profiler", "SPHardwareDataType", "-json"],
                capture_output=True, text=True, timeout=5
            )
            hw = json.loads(r.stdout)
            items = hw.get("SPHardwareDataType", [])
            if items:
                info["model"] = items[0].get("machine_model")
                info["chip"] = items[0].get("chip_type")
            # Get macOS version
            r = subprocess.run(
                ["sw_vers", "-productVersion"],
                capture_output=True, text=True, timeout=5
            )
            info["macos_version"] = r.stdout.strip()
        except Exception:
            pass
        return info

    def run(self) -> None:
        """Execute the experiment."""
        try:
            self._emit_metadata()

            if self.mode == "observe":
                self._run_phase("observation", 0, self.baseline_sec, None)
            elif self.mode == "cpu":
                self._run_phase("baseline", 0, self.baseline_sec, None)
                self._run_phase("cpu_workload", 1, self.workload_sec, self.controller.run_cpu_workload)
                self._run_phase("recovery", 2, self.recovery_sec, None)
            elif self.mode == "gpu":
                self._run_phase("baseline", 0, self.baseline_sec, None)
                self._run_phase("gpu_workload", 1, self.workload_sec, self.controller.run_gpu_workload)
                self._run_phase("recovery", 2, self.recovery_sec, None)
            elif self.mode == "sequential-cpu-gpu":
                self._run_phase("baseline", 0, self.baseline_sec, None)
                self._run_phase("cpu_workload", 1, self.workload_sec, self.controller.run_cpu_workload)
                self._run_phase("recovery_after_cpu", 2, self.recovery_sec, None)
                self._run_phase("gpu_workload", 3, self.workload_sec, self.controller.run_gpu_workload)
                self._run_phase("recovery_after_gpu", 4, self.recovery_sec, None)
            else:
                raise ValueError(f"Unknown mode: {self.mode}")

        except KeyboardInterrupt:
            self.cancelled = True
            self.stop_event.set()
            self.controller.cancel_cpu_workload()
            self.controller.cancel_gpu_workload()
            self._emit_record({"type": "experiment_cancelled", "timestamp_utc": self.collector.clock.utc_now_iso()})
        except Exception as e:
            self._emit_record({"type": "experiment_error", "error": str(e), "timestamp_utc": self.collector.clock.utc_now_iso()})
            raise


def main():
    parser = argparse.ArgumentParser(
        description="Unified telemetry validation harness for Macroscope",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  python3 scripts/telemetry-validation/harness.py --mode observe
  python3 scripts/telemetry-validation/harness.py --mode cpu --workload 30
  python3 scripts/telemetry-validation/harness.py --mode gpu --output /tmp/gpu-test.jsonl
  python3 scripts/telemetry-validation/harness.py --mode sequential-cpu-gpu
        """,
    )
    parser.add_argument(
        "--mode",
        required=True,
        choices=["observe", "cpu", "gpu", "sequential-cpu-gpu"],
        help="Experiment mode",
    )
    parser.add_argument(
        "--baseline",
        type=float,
        default=60,
        help="Baseline phase duration in seconds (default: 60)",
    )
    parser.add_argument(
        "--workload",
        type=float,
        default=60,
        help="Workload phase duration in seconds (default: 60)",
    )
    parser.add_argument(
        "--recovery",
        type=float,
        default=60,
        help="Recovery phase duration in seconds (default: 60)",
    )
    parser.add_argument(
        "--sampling-interval",
        type=float,
        default=1.0,
        help="Sampling interval in seconds (default: 1.0)",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("/tmp") / f"telemetry-{datetime.now(timezone.utc).isoformat().replace(':', '-')}.jsonl",
        help="Output JSONL file path",
    )

    args = parser.parse_args()

    # Ensure output directory exists
    args.output.parent.mkdir(parents=True, exist_ok=True)

    print(f"Starting telemetry validation experiment (mode={args.mode})", file=sys.stderr)
    print(f"Output: {args.output}", file=sys.stderr)

    with HarnessExperiment(
        mode=args.mode,
        output_path=args.output,
        baseline_sec=args.baseline,
        workload_sec=args.workload,
        recovery_sec=args.recovery,
        sampling_interval=args.sampling_interval,
    ) as exp:
        exp.run()

    if not exp.cancelled:
        print(f"Experiment complete: {args.output}", file=sys.stderr)
    else:
        print(f"Experiment cancelled", file=sys.stderr)


if __name__ == "__main__":
    main()
