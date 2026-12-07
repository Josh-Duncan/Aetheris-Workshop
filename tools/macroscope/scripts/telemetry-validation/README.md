# Telemetry Validation Harness

A coordinated framework for validating Macroscope telemetry behavior through synchronized data collection, controlled workload generation, and analysis.

## Purpose

The harness validates:

1. **Live telemetry behavior** — CPU, GPU, memory, thermal, temperature sensors
2. **Hardware sensor associations** — Which temperature sensors respond to CPU/GPU activity
3. **Telemetry collection overhead** — Macroscope and harness resource consumption
4. **Reproducible evidence** — Synchronized JSONL output for structured analysis
5. **Hardware portability** — Behavior across different Apple Silicon machines

## Modes

### observe

Collect telemetry without workloads. Useful for baseline idle behavior and debugging.

```bash
python3 scripts/telemetry-validation/harness.py --mode observe --duration 60
```

### cpu

Run a bounded CPU workload while collecting telemetry.

```bash
python3 scripts/telemetry-validation/harness.py --mode cpu \
  --baseline 60 --workload 60 --recovery 60
```

### gpu

Run a Metal GPU workload while collecting telemetry.

```bash
python3 scripts/telemetry-validation/harness.py --mode gpu \
  --baseline 60 --workload 60 --recovery 60
```

### sequential-cpu-gpu

Run CPU and GPU tests sequentially in one experiment.

```bash
python3 scripts/telemetry-validation/harness.py --mode sequential-cpu-gpu \
  --baseline 30 --workload 30 --recovery 30
```

## Collected Telemetry

Each sample includes:

- **Timestamp:** UTC ISO 8601 + monotonic elapsed seconds
- **CPU Utilization:** System-wide percentage from `top`
- **GPU Utilization:** Device, Renderer, Tiler percentages from IORegistry
- **Temperature Sensors:** All 14 validated PMU tdie sensors, in Celsius
- **Thermal State:** macOS thermal state from `system_profiler`
- **Process Overhead:**
  - Macroscope: RSS (KB), CPU usage (%)
  - Harness: CPU usage (%)
- **Sample Metadata:**
  - Phase name and index
  - Sample sequence number
  - Collection latency
  - Error status

## Output Format

The harness produces JSONL output with the following record types:

### experiment_metadata

```json
{
  "type": "experiment_metadata",
  "experiment_id": "2026-12-06T18-18-35.196-08-00",
  "mode": "cpu",
  "hardware_model": "MacBook Pro",
  "chip": "Apple M5 Pro",
  "macos_version": "15.0",
  "phase_config": {
    "baseline_seconds": 60,
    "workload_seconds": 60,
    "recovery_seconds": 60
  },
  "sampling_interval_seconds": 1.0
}
```

### phase_marker

```json
{
  "type": "phase_marker",
  "event_type": "phase_start",
  "phase_name": "baseline",
  "phase_index": 0,
  "timestamp_utc": "2026-12-06T18:18:35.196-08:00",
  "monotonic_elapsed_seconds": 0.1
}
```

### telemetry_sample

```json
{
  "type": "telemetry_sample",
  "timestamp_utc": "2026-12-06T18:18:36.196-08:00",
  "monotonic_elapsed_seconds": 1.1,
  "sample_sequence": 1,
  "workload_phase": "baseline",
  "cpu_utilization_percent": 12.34,
  "gpu_device_utilization_percent": 0,
  "temperature_sensors": [
    {
      "name": "PMU tdie1",
      "celsius": 36.5,
      "smc_key": "Td0p",
      "available": true
    }
  ],
  "thermal_state": "nominal",
  "macroscope_process": {
    "pid": 12345,
    "rss_kb": 25600,
    "cpu_percent": 2.1
  },
  "harness_process": {
    "pid": 23456,
    "rss_kb": 8192,
    "cpu_percent": 0.3
  },
  "sample_collection_latency_ms": 45.2,
  "errors": []
}
```

## Usage Examples

### Short smoke test

```bash
python3 scripts/telemetry-validation/harness.py --mode cpu \
  --baseline 10 --workload 10 --recovery 10 \
  --output /tmp/smoke-test.jsonl
```

### Full CPU validation

```bash
python3 scripts/telemetry-validation/harness.py --mode cpu \
  --baseline 120 --workload 120 --recovery 120 \
  --sampling-interval 2.0 \
  --output /tmp/cpu-validation.jsonl
```

### Analyze results

```bash
python3 scripts/telemetry-validation/analyzer.py /tmp/cpu-validation.jsonl \
  --summary /tmp/cpu-validation-summary.json \
  --report /tmp/cpu-validation-report.md
```

## Analysis Output

The analyzer produces:

### Summary JSON

A structured summary with per-phase statistics:

```json
{
  "metadata": { ... },
  "phases": {
    "baseline": {
      "phase_index": 0,
      "duration_seconds": 60.0,
      "sample_count": 60,
      "cpu_stats": {
        "avg": 12.34,
        "min": 10.2,
        "max": 15.8
      },
      "temperature_stats": {
        "PMU tdie1": {
          "baseline": 36.5,
          "min": 36.4,
          "max": 36.7,
          "delta": 0.3,
          "avg": 36.5
        }
      },
      "macroscope_overhead": {
        "rss_kb_avg": 25600,
        "cpu_percent_avg": 2.1
      }
    }
  }
}
```

### Markdown Report

A human-readable report with:

- Experiment metadata
- Per-phase analysis with CPU, GPU, temperature, thermal state summaries
- Sensor response analysis
- Overhead measurements

## Implementation Details

### Synchronization

- **Monotonic clock:** Uses `time.monotonic()` for consistent elapsed-time calculations
- **UTC timestamps:** Records ISO 8601 timestamps for external correlation
- **Phase markers:** Explicit start/end records for precise phase boundaries

### Temperature Collection

- Uses existing `smc-hid-event-diagnostic` tool
- Caches IOHID results for 2 seconds to reduce collection overhead
- Preserves literal sensor identities and availability states

### CPU Workload

- Pure Python loop with 1M iterations per pass
- Prevents compiler optimization through division
- Bounded by wall-clock duration

### GPU Workload

- Delegates to existing `gpu-load-test` Metal tool
- Configurable duration, intensity, warmup, cooldown
- Transparent error handling

### Process Overhead

- Measures via `ps` with minimal parsing overhead
- Distinguishes Macroscope and harness processes
- Records RSS and CPU percentage

## Dependencies

- Python 3.6+
- macOS 15.0+
- `top` (standard macOS utility)
- `ioreg` (standard macOS utility)
- `system_profiler` (standard macOS utility)
- `ps` (standard macOS utility)
- `smc-hid-event-diagnostic` (must be built)
- `gpu-load-test` (must be built)

## Building Dependencies

Before running the harness, ensure the diagnostic tools are built:

```bash
cd scripts/smc-hid-event-diagnostic
swift build -c debug
cd ../..

cd scripts/gpu-load-test
swift build -c debug
cd ../..
```

## Safety Guarantees

- **Bounded workloads:** CPU and GPU workloads are time-limited
- **Graceful shutdown:** Ctrl+C cancels the experiment cleanly
- **Process cleanup:** Workload processes are terminated on exit
- **No privileges:** Runs without sudo or entitlement bypass
- **No fan control:** Does not manipulate fan speeds
- **No overheating:** Monitors thermal state; can stop if needed

## Validation Checklist

Before declaring an experiment valid:

1. ✅ All required tools are present and executable
2. ✅ Experiment completed without errors
3. ✅ All expected phases were executed
4. ✅ Telemetry samples collected with minimal errors
5. ✅ Sample collection latency is <500ms
6. ✅ Temperature sensors reported valid readings
7. ✅ CPU/GPU utilization shows expected trends
8. ✅ Process overhead is reasonable (<5% CPU)

## Example: Validating a CPU Workload Response

```bash
# Run the experiment
python3 scripts/telemetry-validation/harness.py --mode cpu \
  --baseline 60 --workload 60 --recovery 60 \
  --output /tmp/cpu-test.jsonl

# Analyze results
python3 scripts/telemetry-validation/analyzer.py /tmp/cpu-test.jsonl \
  --report /tmp/cpu-test-report.md

# Review the report
cat /tmp/cpu-test-report.md
```

Expected results:

- CPU utilization: ~0–10% during baseline, ~80–95% during workload
- Temperature deltas: Noticeable increase (5–10°C) during workload
- Thermal state: May transition to warm/critical during sustained workload
- Macroscope overhead: 2–4% CPU, ~25–30 MB RSS

## Troubleshooting

### "GPU load tool not found"

Ensure gpu-load-test is built:

```bash
cd scripts/gpu-load-test && swift build -c debug
```

### "smc-hid-event-diagnostic not found"

Ensure smc-hid-event-diagnostic is built:

```bash
cd scripts/smc-hid-event-diagnostic && swift build -c debug
```

### No temperature readings

Check that temperature sensors are accessible:

```bash
./scripts/smc-hid-event-diagnostic/.build/debug/smc-hid-event-diagnostic
```

Should show JSON records with valid tdie sensors.

### High sample latency (>500ms)

This indicates system load. Options:

- Run shorter workloads
- Reduce sampling interval
- Close other applications
- Review the latency values in the output

## Extending the Harness

### Adding a new telemetry source

1. Add a method to the `Collector` class
2. Update `TelemetrySample` dataclass
3. Update sample emission in `HarnessExperiment._run_phase`
4. Update analyzer to process the new field

### Adding a new workload mode

1. Create a new method in `WorkloadController`
2. Add mode case in `HarnessExperiment.run()`
3. Update argument parser
4. Document in this README

## References

- [Macroscope Design](../design.md)
- [Macroscope Code Index](../code-index.json)
- [GPU Load Test](gpu-load-test/)
- [SMC HID Event Diagnostic](smc-hid-event-diagnostic/)
