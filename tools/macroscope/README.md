# Macroscope

Standalone native macOS 27+ monitoring application in `Aetheris-Workshop/tools/macroscope/`, branch `macroscope`.

## Current state

Gate 0 native app is human-accepted. Gate 1 reusable `LiveMetricCard` and live CPU are implemented. Gate 2 adds live Memory metric, reusing the same `LiveMetricCard` with purple accent and secondary detail (`used / total` in decimal GB). Gate 3 adds live Thermal state metric, reusing the same `LiveMetricCard` with status-color outline (green/yellow/orange/red). Gate 4B adds experimental live GPU metric, reusing the same `LiveMetricCard` with orange accent and "Experimental" designation. All 71 tests pass. Native build succeeds. **Gate 4B human acceptance is pending** — Josh must verify CPU, Memory, Thermal, and GPU display real values, GPU responds to workload, and the four-card layout responds to resize. See `status.json` for evidence.

## Orientation

Read `bootstrap.json`, then follow its read order. Consult `code-index.json` before searching source files and `tool-index.json` before creating utilities. `design.md` owns architecture; `AGENTS.md` agent behavior; `status.json` observed state; `LESSONS.md` durable lessons.

## Proven commands (validated this session)

From `tools/macroscope/`:

```sh
# Run the full test suite
swift test

# Validate all indexed source/test/tool paths exist
./scripts/validate-paths.sh

# Clean build, launch, and verify executable identity
./scripts/build-and-launch.sh
```

Native app path: `/tmp/macroscope-xcode-build/Build/Products/Debug/Macroscope.app`. Always use `./scripts/build-and-launch.sh` to ensure build identity is verified before GUI acceptance.

## Memory metric semantics

- **Total**: physical RAM from `sysctl hw.memsize`
- **Used**: `(active + wired) × pageSize` — pages definitively in use
- **Utilization**: `used / total × 100`, clamped to [0, 100]%
- Compressed pages are omitted because vm_stat categories overlap.
- This is explicitly **NOT** claimed to equal Activity Monitor's "Memory Used".

## Reopen command

```sh
open /tmp/macroscope-xcode-build/Build/Products/Debug/Macroscope.app
```

## Thermal metric semantics

- Source: `ProcessInfo.processInfo.thermalState` (public Foundation API, macOS 10.10.3+)
- Values: `nominal`, `fair`, `serious`, `critical`
- Update mechanism: `ProcessInfo.thermalStateDidChangeNotification` (documented notification)
- This is a categorical system condition, NOT a temperature measurement
- Status colors: Nominal=green, Fair=yellow, Serious=orange, Critical=red, Unknown=gray

## Next

Human acceptance: confirm CPU, Memory, Thermal, and GPU show real values, update automatically without interaction, GPU responds to Metal GPU workload, and all four cards remain readable on window resize. See `status.json` for Gate 4B evidence and acceptance criteria. No graphs/history yet.
