# Macroscope

Native macOS system-monitoring application for Apple Silicon. This is an **in-development, experimental** application in the `macroscope` branch of `Josh-Duncan/Aetheris-Workshop`, under `tools/macroscope/`. It is not a released 1.0 product.

## Current development baseline

The clean rebuild has demonstrated live telemetry for:

- **CPU:** Aggregate live utilization.
- **Memory:** Live percentage and used/total physical memory. The current `(active + wired) × pageSize` definition is **not** Activity Monitor's Memory Used.
- **Thermal State:** macOS Nominal, Fair, Serious, or Critical using `ProcessInfo.thermalState`; this is not a temperature measurement.
- **GPU (Experimental):** Device, Renderer, and Tiler activity read from undocumented, read-only IORegistry `PerformanceStatistics` fields. Human testing on the M5 Pro showed a rise under sustained Metal load and recovery afterward. Exact percentage calibration and M4 Pro compatibility are unverified.
- **PMU die temperatures (Experimental):** Fourteen live `PMU tdie1`–`tdie14` readings in degrees Celsius through the IOHID event system. Their specific CPU/GPU hardware associations are **not established**. Calibration `tcal` and invalid `tdev` values are excluded.

All live metrics use the shared `LiveMetricCard` presentation. The dashboard top-boundary defect was human-validated as corrected during Gate 5G. Extreme window layouts and final card density are deferred.

**Evidence boundary:** Cline reported 93 passing tests and a successful native build at Gate 5G. Those automated results do not establish full product acceptance. Initial CPU-responsive sensor mapping and short-term monitoring-overhead observations remain preliminary; GPU-specific sensor associations and long-duration resource stability remain unresolved.

## Repository orientation

Read `bootstrap.json` first, then follow its `readOrder`. Key project files:

| File | Role |
|---|---|
| `design.md` | Sole product architecture and requirements authority |
| `AGENTS.md` | Agent behavior, safety, and tool-recovery rules |
| `status.json` | Observed implementation and validation state, including open issues |
| `code-index.json` | Source and test navigation |
| `tool-index.json` | Proven project-local developer utilities and invocation details |
| `LESSONS.md` | Durable failure modes and engineering lessons |

Do not infer that every item described in `design.md` has been implemented. Do not copy retired prototype implementation by default. The repository is authoritative; OneDrive Aetheris project notes are supporting handoffs, not a competing source of truth.

## Project-local development commands

From `tools/macroscope/`:

```bash
swift test
./scripts/validate-paths.sh
./scripts/build-and-launch.sh
```

The build-and-launch script uses the canonical disposable build location `/tmp/macroscope-xcode-build` and must verify the executable **without attaching LLDB**. The resulting app can be reopened with:

```bash
open /tmp/macroscope-xcode-build/Build/Products/Debug/Macroscope.app
```

For additional sensor and GPU diagnostic commands, consult `tool-index.json` and each utility's help/usage. Available development tools include:

- `scripts/gpu-diagnostic.py`
- `scripts/gpu-load-test/`
- `scripts/sensor-discovery.py`
- `scripts/smc-hid-diagnostic/`
- `scripts/smc-hid-event-diagnostic/`
- `scripts/smc-lib-test/`
- `scripts/sensor-mapping.py`
- `scripts/analyze-mapping.py`

Diagnostic output is evidence only. Do not present guessed sensor associations or uncalibrated GPU percentages as authoritative. Do not require sudo or attempt fan control as part of normal operation.

## Current limitations and next validation

- **Temperatures:** Sensor identities remain literal `PMU tdie` labels. CPU/GPU mapping requires repeated, independently corroborated workload experiments.
- **Fan RPM:** No trustworthy unprivileged reading has been established. Do not fabricate values.
- **M4 Pro:** The Mac mini's sensor inventory and access behavior still require testing on the actual hardware.
- **Performance:** Initial agent-reported monitoring overhead was approximately 2–6% CPU and 51–90 MB RSS; a controlled long-duration assessment is still needed.
- **UI:** Extreme sizing and sensor-card density are deferred. A future Settings option, **Show Individual Die Temperatures**, is planned **Off by default** after sensor mapping is better understood; it is not implemented.
- **Future work:** Disk and network telemetry, history, graphs, range selection, Settings, application icon, and About window remain separate milestones.

Before the next development step, review `status.json` for the latest checkpoint and unresolved evidence. Preserve the human-validated dashboard top boundary and existing live telemetry. The large `status.json` is expected to be modularized using the established Aetheris status-fanout convention in a separate documentation checkpoint.

## Branch and release policy

Incremental work may be committed and pushed to **`macroscope`** after review. **Do not merge into `main`** until a functional 1.0-level product has been human-validated and Josh explicitly authorizes the merge. Agents must not commit, push, or merge without authorization for the current task.
