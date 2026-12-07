# Native Swift Telemetry Validation Harness

The native Swift harness provides bounded, project-local telemetry experiments without modifying the Macroscope application.

## Build

```bash
cd tools/macroscope/scripts/telemetry-validation-swift
swift build
swift test
```

## Run

```bash
.build/debug/telemetry-validation-swift --mode observe \
  --baseline 5 --sampling-interval 1 --output-dir /tmp/swift-observe

.build/debug/telemetry-validation-swift --mode cpu \
  --baseline 3 --workload 3 --recovery 3 \
  --sampling-interval 0.5 --workers 1 --intensity 0.8 \
  --output-dir /tmp/swift-cpu-single

.build/debug/telemetry-validation-swift --mode cpu \
  --baseline 3 --workload 3 --recovery 3 \
  --sampling-interval 0.5 --workers 15 --intensity 0.8 \
  --output-dir /tmp/swift-cpu-multicore

.build/debug/telemetry-validation-swift --mode gpu \
  --baseline 3 --workload 3 --recovery 3 \
  --sampling-interval 0.5 --output-dir /tmp/swift-gpu
```

## Modes

- `observe`: baseline-only collection.
- `cpu`: baseline, native parallel CPU workload, recovery.
- `gpu`: baseline, existing Metal GPU workload executable, recovery.
- `sequential-cpu-gpu`: baseline, CPU workload, CPU recovery, GPU workload, GPU recovery.

## Implementation

The harness uses Swift 6 structured project tooling, concurrent collector execution, Mach aggregate CPU counters, `ioreg` for experimental GPU utilization, the project-local IOHID temperature diagnostic, `ProcessInfo.thermalState`, and `ps` for process overhead.

Temperature sensor names are preserved literally. The harness does not infer CPU or GPU physical associations.

GPU work is delegated to `scripts/gpu-load-test/.build/debug/gpu-load-test`; no second Metal workload is implemented.

Output JSONL and summary JSON are written beneath `--output-dir`. JSONL records use the existing `experiment_metadata`, `phase_marker`, and `telemetry_sample` names consumed by `scripts/telemetry-validation/analyzer.py`.

Ctrl+C requests cancellation, joins CPU workers, and sends SIGTERM to the owned GPU child; after one second the child is sent SIGKILL if still running. The harness waits for the child to be reaped, writes an incomplete phase-end marker, a `cancellation` record and a cancelled summary, flushes JSONL, and exits with status 130. Workload start, active and stop records include cleanup and child exit details. Collector subprocesses also have timeouts and are stopped on cancellation.

The Python analyzer processes the closed partial phase and its samples, but does not display its incomplete status or the cancellation record. Check the raw JSONL or summary before interpreting its report.

Sampling intervals must be positive, worker counts are capped at 64, and intensity is limited to 0-1. Thermal Serious/Critical requests cancellation. GPU and IOHID data remain experimental.
