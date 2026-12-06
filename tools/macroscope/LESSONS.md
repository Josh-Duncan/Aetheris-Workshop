# Macroscope Prototype Lessons

These are durable findings from the retired prototype. They explain what the rebuild must preserve or avoid; they do not describe current implementation state.

## 1. Build identity is part of correctness

Several Macroscope `.app` bundles with the same bundle identifier existed at once. Launch Services could activate a stale process even after a new build succeeded. A screenshot or process name was therefore insufficient evidence.

**Rule:** quit old processes, build to an explicit disposable output path, launch the exact bundle, and verify the running executable path before evaluating the GUI.

## 2. Tests and builds did not predict the product

The prototype repeatedly built and passed automated tests while the actual GUI showed empty graphs, clipped controls, poor reflow, shifting badges, and implausible telemetry.

**Rule:** claims about live behavior, resizing, clipping, and visual stability require observation of the exact freshly built app. Human-visible failures remain open until human-visible corrective evidence exists.

## 3. A simple live path worked

The strongest positive prototype result was a reduced path:

```text
provider -> ObservableObject/live model -> SwiftUI value
```

CPU and memory visibly changed through that path. Broader manager/history/dashboard designs repeatedly obscured whether current values were flowing.

**Rule:** rebuild live telemetry directly. History is added later as a separate consumer and can never gate current-value publication.

## 4. Querying from “now” can erase history

The prototype called `samplesSince(Timestamp.now)` after samples had already been recorded. The query instant was later than every stored sample, so published history arrays were empty while current-value badges still changed.

**Rule:** historical queries use the intended window start or stored sample set. Add deterministic tests proving visible arrays contain expected samples.

## 5. Mach ticks are not nanoseconds

`mach_absolute_time` values require conversion with `mach_timebase_info`. On the observed machine, the timebase was 125/3, so treating ticks as nanoseconds corrupted time windows and graph domains.

**Rule:** centralize monotonic time conversion, test it with known deltas, and use actual elapsed time for rate calculations.

## 6. Memory semantics must be named precisely

The prototype used `active + wired` and displayed it as generic memory usage. Activity Monitor's `Memory Used` is not equivalent; screenshots showed Macroscope near 40% while Activity Monitor exposed a richer breakdown including Memory Used, Cached Files, Swap Used, App Memory, Wired Memory, and Compressed.

Compressed memory also creates double-counting risks when formulas are assembled from VM page states.

**Rule:** document the numerator of every memory percentage and do not borrow Activity Monitor labels for non-equivalent formulas. Treat pressure and composition as separate concepts.

## 7. Disk telemetry was decisively invalid

The prototype displayed approximately 100–143 GB/s reads while Activity Monitor showed roughly 1.5 MB/s during comparison. The discrepancy is too large to be explained by ordinary sampling jitter.

**Rule:** do not reuse the disk provider. Rebuild counter selection, aggregation, elapsed-time math, and units from first principles; validate with bounded I/O against an independent reference.

## 8. Network telemetry was decisively invalid

The prototype produced multi-gigabit and, at times, hundreds-of-gigabit rates during ordinary activity.

**Rule:** do not reuse the network provider. Rebuild interface selection, cumulative-counter deltas, reset/wrap handling, elapsed time, aggregation, and unit conversion; validate before presentation.

## 9. Experimental GPU data was not yet a product metric

AGX/IOKit performance-statistics fields returned values, but source semantics, scale, aggregation, hardware portability, and behavior under real GPU load were not established.

**Rule:** an API returning a number is discovery evidence, not accuracy evidence. Keep experimental providers isolated until validated.

## 10. Fan RPM and actual temperatures remain capability questions

The prototype did not establish a supported, portable source for fan RPM or actual CPU/GPU/SoC temperatures. Public thermal state is categorical and does not imply actual sensor temperatures.

**Rule:** unsupported sensors remain unavailable. Do not fabricate readings or silently depend on private interfaces.

## 11. Responsive layout requires a geometry owner

A few fixed layouts and `ScrollView` wrappers did not provide responsive behavior. The UI clipped at narrow widths and short heights, wasted space at large sizes, and failed to reflow structurally.

**Rule:** the dashboard owns arrangement; cards own reusable presentation and density variants. Width and height are both inputs. Continuous resize is the acceptance behavior.

## 12. Stable values are a layout requirement

CPU badge width changed when values crossed digit boundaries, moving neighboring controls.

**Rule:** numeric fields and availability states need stable alignment/width behavior and tests across representative transitions.

## 13. Scrolling cannot substitute for reflow

Wide/short and narrow/tall screenshots showed that merely adding scrolling hid structural layout problems.

**Rule:** reflow first; scroll only when correctly arranged content exceeds available height.

## 14. Collection and publication cadences are different

Publishing every sample through SwiftUI can be expensive. In one prototype measurement, reducing UI publication frequency lowered observed CPU materially. Chart rendering, not basic collection, appeared to dominate some runs.

**Rule:** sample and publish on separately controlled cadences, profile only after required behavior works, and record conditions with every performance claim.

## 15. Historical rendering will need width-aware reduction

When graphs return, drawing every retained sample is unnecessary and costly. Reduction must preserve extrema, gaps, categorical transitions, and quality states rather than averaging them away.

**Rule:** graphs consume a query/reduction abstraction appropriate to visible width. This is a later graph concern, not part of the live path.

## 16. Xcode and SwiftPM produce different artifacts

A SwiftPM executable is not a native `.app` bundle. Signing, Launch Services behavior, resources, and GUI identity must be validated against the actual application bundle.

**Rule:** document distinct purposes for package tests and native app builds once the reset scaffold proves the commands.

## 17. Xcode project maintenance can create split-brain source

SwiftPM can discover files automatically while an Xcode project requires project membership. Manual project-file edits can leave tests and the native app compiling different effective source sets.

**Rule:** choose one deliberate project structure, test both build paths when both remain supported, and never treat one as proof of the other.

## 18. Unavailable is not zero

Zero was repeatedly used where a provider had no sample, no capability, or an error. That made broken telemetry look real.

**Rule:** model availability explicitly from provider through card and, later, through history.

## 19. Performance measurements need a functioning product

Prototype CPU measurements conflicted because different builds, chart states, cadences, and running processes were compared.

**Rule:** measure observer effect only after build identity and required GUI behavior are verified. Record settling time, duration, sample count, cadence, active cards/graphs, selected range, CPU average/min/max, RSS, and relevant workload.

## 20. Preserve knowledge, not accidental architecture

The prototype contains useful evidence, but copying its classes risks reintroducing history/live coupling, invalid providers, stale launch procedures, and fixed-layout assumptions.

**Rule:** rebuild from the current design and use this file to avoid known failures. Historical source is reference material, not a component library.

## 21. @State on a class reference does not observe @Published changes

`@State` is designed for value types. When applied to a class reference (such as an `ObservableObject`), `@State` only triggers view re-renders when the reference itself is reassigned — not when the object's `@Published` properties change. A live model that publishes updates on a timer will silently fail to update the UI if the view owns it via `@State`.

**Rule:** use `@StateObject` (to own) or `@ObservedObject` (to observe) for `ObservableObject` instances in SwiftUI views. Reserve `@State` for value types whose identity is the value itself.

## 22. Factory functions that snapshot state are not reactive

A static factory like `LiveMetricCard.cpu(_ model:)` that reads `model.reading` at construction time and embeds it in a config struct captures a single snapshot. Even if the containing view re-renders, the card struct holds stale values unless the factory is called again.

**Rule:** either make the factory return a view that observes the model (via `@ObservedObject`), or ensure the caller re-invokes the factory on every body evaluation by wiring the model through `@StateObject`/`@ObservedObject` so SwiftUI re-evaluates the body.

## 23. Unit strings must not render for unavailable values

## 24. run_commands accepts an array of command strings, not a JSON query

A previous session repeatedly failed because `run_commands` was invoked with a
`query` parameter or a serialized JSON array instead of the correct schema.
The verified working schema is:

```json
{
  "commands": ["pwd"]
}
```

**Rule:** always pass commands as a plain JSON array under the `commands` key.
Do not wrap it in a `query` field or serialize it as a shell string. Inspect the
actual tool schema before invoking if uncertain.

## 26. LLDB verification attaches a debugger and corrupts the application lifecycle

A previous session used `lldb -n Macroscope -o "p (char*)[[NSRunningApplication currentApplication] executablePath]" -o "quit"` to verify the running executable path. This attaches LLDB to the target process through debugserver, leaving the process in a traced state (status `SX`). The traced process:

- Could not be terminated normally by `pkill` or launchctl.
- Could not activate via Dock click or Command-Tab.
- Would not quit via Command-Q.
- Would not relaunch cleanly because Launch Services saw a stale traced instance.
- Required killing both the Macroscope process and the LLDB helper process.

**Rule:** never use LLDB or debugserver for ordinary executable-identity verification. Use `ps` to read the executable path from the running process command line instead. LLDB is appropriate for interactive debugging only, not for build-identity checks.

## 27. Tee to a build subdirectory before the build creates it fails silently

Writing build output to `${BUILD_DIR}/build.log` inside a pipeline (`| tee
${BUILD_DIR}/build.log`) fails because `xcodebuild -derivedDataPath` creates the
build directory as a side effect of the build — it does not exist at pipeline
setup time. The `tee` command returns a non-zero exit status, which kills the
pipeline under `set -e`, even though `xcodebuild` itself may have succeeded.

**Rule:** redirect build output to a temp path (`/tmp/...`) first, then copy it
into the build directory after `xcodebuild` completes and the directory exists.

Displaying a unit next to `N/A` (e.g. `N/A%`) is semantically wrong — the unit belongs to a measured quantity, not to an absent one. The card must conditionally render the unit based on `MetricState`.

**Rule:** always pair availability state with conditional unit rendering in the card's presentation contract.
## 28. GPU telemetry source is undocumented but readable

The AGXAcceleratorG17X IORegistry service exposes PerformanceStatistics with Device Utilization %, Renderer Utilization %, and Tiler Utilization % fields. Readable without privileges (IOReportLegendPublic=Yes). Values respond to GPU workload.

Field semantics, scale, and aggregation are NOT documented. Device and Renderer utilization are equal on M5 Pro. Tiler measures a separate engine.

**Rule:** do not present undocumented GPU percentages as authoritative. Keep GPU implementation isolated behind a capability boundary until semantics are established.

## 29. No public API exists for host-wide GPU utilization

Activity Monitor uses an internal SMGPUMonitor class, not a public framework. Metal counters (MTLCommonCounterSetStageUtilization) are process-specific only. No sysctl, no public framework, no documented API provides host-wide GPU utilization.

**Rule:** do not assume Metal provides host-wide GPU telemetry. The only path is IORegistry read-only inspection of AGXAccelerator PerformanceStatistics, which is undocumented.

## 30. Apple Silicon GPU idle is never truly zero

Device/Renderer/Tiler fluctuate (0-40% on M5 Pro idle) due to display compositing for the built-in Retina XDR display. Zero readings do not mean GPU absence.

**Rule:** establish idle baseline before claiming workload changed utilization. A +10% change from 20% idle is meaningful; +5% from 2% may be noise.
## 32. GPU workload generator must do real compute, not just submit buffers

The original gpu-load-test submitted millions of trivial command buffers per second (2.6M in 30s) but Activity Monitor showed no GPU activity increase. Root cause: the compute kernel processed only 1,024 floats with a simple `sin+cos` operation, completing each command in microseconds. The GPU never sat busy.

**Correction**: Replace with a kernel that dispatches 4M threads, each doing 300 dependent floating-point iterations (sin/cos/tanh dependency chain that prevents compiler optimization), reading from an input buffer and writing to an output buffer. Output verification confirms 100% of elements changed. Post-workload IORegistry readings show Device=100%.

**Rule**: Command-buffer completion count is not evidence of GPU work. The kernel must do computationally meaningful work that cannot be optimized away, and output must be verified to prove the GPU executed it.


Direct IOKit Swift bindings failed to compile through Swift Package Manager on this project. The `IOServiceGetNextObject` function was not found in scope despite `import IOKit`. The working solution uses `Process` with `Pipe()` to run `/usr/sbin/ioreg` and parse the output via regex. This is still read-only IORegistry access, just through the command-line tool rather than the framework API.

**Rule:** when Swift/IOKit interop fails through SPM, subprocess ioreg is a valid fallback for read-only IORegistry inspection. It produces identical data and avoids framework linking issues.

