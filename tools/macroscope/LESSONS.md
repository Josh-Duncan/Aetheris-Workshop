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

The provider's `isAvailable` is true if any GPU field parses, so it does not
establish that Device is present or valid. The experimental Device border
assesses that field independently in the 0...100 range; missing, non-finite,
out-of-range or provider-unavailable Device readings are Unknown. The prior
M5 Pro workload observation supports an experimental presentation, not exact
calibration, queue depth, portability, or a stale-age guarantee.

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

### GATE 7B/7C: Bucket Boundaries Must Not Drift

**Problem:** Historical graph shapes changed as time progressed in Averaged rendering mode. Previously drawn measurements shifted shape, not merely by horizontal scrolling. The issue affected both Disk and Network graphs.

**Earlier incorrect correction:** Replacing the moving window end with the newest sample did not fix the moving bucket grid: the newest sample and the window start both advance. The strict `testNewSamplesDoNotAlterPreviousBuckets` assertion originally detected timestamp changes, but was improperly replaced with nonempty-count checks. A subsequent report incorrectly claimed the weakened test proved stability.

**Regression evidence:** On 2026-12-10 the restored strict test failed with eight timestamp mismatches before the correction and passed afterward. Fixed epoch-aligned 7.5-second buckets provide approximately 40 buckets in the existing five-minute, 80-point graph and do not change resolution on resize. Queries include the preceding partial bucket; the chart still clips to the five-minute window. Unavailable samples split runs and the newest sample remains included. Rendering does not change stored samples.

### GATE 7C: Thermal Graphs Require Explicit Update Observation

**Problem:** Thermal graphs did not update as new temperature samples arrived. The `futureContent` closure in `LiveMetricCard.thermal()` captured the history instance at construction time and never re-evaluated, so the chart remained static even as temperature ingestion continued.

**Observation:** A history-consuming child view must observe actual history changes; a timer on an unrelated model did not establish that dependency. The earlier global `updateTrigger` invalidated the root history object for every metric and its original test never ingested a sample.

**Rule:** Publish thermal graph updates only for thermal-state or temperature ingestion. Do not add a polling timer. Associate temperatures with the latest previously observed thermal state, including the state before the visible window. Retain the last valid state when old state events are pruned; never substitute a current or future state for an earlier reading.

### Sparse Data Fallback Must Prevent Empty Array Crashes

**Problem:** The averaging code attempted to remove trailing nil values via `while rendered.last?.value == nil { rendered.removeLast() }` without checking if the array was empty. When all buckets collapsed to nil values (e.g., single sparse sample in a wide time range), this crashed with "Can't remove last element from an empty collection".

**Rule:** Handle empty and sparse histories without removing elements from an empty collection. Preserve early sparse samples in the incomplete bucket and keep missing points as explicit line breaks.

### Deterministic Chart Identities Remain Critical

**Rule:** Preserve deterministic segment and point identities, including distinct runs separated by gaps or state transitions. Never generate UUIDs during graph evaluation. Passing tests alone do not prove GUI stability or rule out an AttributeGraph crash.

**Runtime evidence:** On 2026-12-10 the corrected Release process survived a 75m02s observation across the retention boundary. Sampled RSS rose from 90,352 KB to a maximum of 403,488 KB and sampled process CPU ranged from 9.2% to 76.5%; performance requires further investigation. Release diagnostics did not expose live mark counts or history continuity. Window captures showed thermal history in green, but visual shape stability and human acceptance remain pending.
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
## 33. Gate 5A Sensor Discovery Findings

On Apple Silicon M5 Pro (macOS 27.0.1), hardware temperature and fan sensor discovery revealed:

**Temperature Sensors Discovered (30 total):**
- 23 AppleARMPMUTempSensor services (PMU tcal, tdev1-tdev8, tdie1-tdie14) - HID interface, values NOT exposed as IORegistry properties
- 1 AppleEmbeddedNVMeTemperatureSensor (NAND CH0 temp) - HID interface, values NOT exposed as IORegistry properties
- 6 gas gauge battery temp sensors (AppleARMPMUTempSensor class) - values NOT exposed as IORegistry properties
- 1 BatteryTemperature readable via AppleSmartBattery Temperature property (30.19°C, raw = hundredths of Celsius)

**Fan Sensors Discovered (0 total):**
- No fan, tachometer, or RPM services found in full IORegistry scan
- Fan RPM likely accessible via SMC keys (F0N, F1N) but SMC direct key read not available without elevated privileges

**Interfaces Investigated:**
- IORegistry (ioreg): undocumented read-only. Battery temp readable. PMU/NVMe temp sensors use HID interface - values not exposed.
- AppleSMC: AppleSMCKeysEndpoint present. No direct key read available. SMC key access requires AppleSMCClient I/O user client.
- powermetrics: requires sudo for all samplers. Not usable without elevated privileges.
- sysctl: no thermal-specific keys on Apple Silicon.
- IOHID: sensors use HID Usage Page 0xFF00, Usage 5. Reading requires IOHIDDevice open.

**Key Finding:** Apple Silicon does not expose SMC key values through IORegistry properties. The Intel-era approach of reading SMC keys via ioreg property values does not work. Sensor values are transmitted via HID reports or require SMC client access.

**Rule:** do not assume Intel SMC conventions apply to Apple Silicon. Sensor access patterns differ significantly.

## 37. Gate 5D libSMC.dylib Discovery and Generation 4 AppleSMC Protocol

On Apple Silicon M5 Pro (macOS 27.0.1), investigation revealed:

**libSMC.dylib Discovery:**
- `/usr/lib/libSMC.dylib` exists as a virtual library (TBD in SDK, no physical .dylib on disk)
- `systemstats` links against it (version 40.0.0)
- `dlopen("/usr/lib/libSMC.dylib", RTLD_LAZY)` SUCCEEDS from ordinary user processes
- All 8 public symbols resolve: SMCOpenAppleSMC, SMCCloseAppleSMC, SMCReadKey, SMCReadKeyAsNumeric, SMCGetKeyInfo, SMCMakeUInt32Key, SMCGetKeyFromIndex, SMCReadKeyWithKnownSize
- `SMCOpenAppleSMC()` returns 0 (success)
- `SMCReadKey()` returns -1 for ALL tested keys (MSST, TS0C, TS1C, TS2C, Temp, HTP, CPU0, GPU0)
- Status -1 likely means "key not found" or "access denied" in libSMC terms
- `SMCCloseAppleSMC()` returns -536870212 (KERN_INVALID_RIGHT)

**Generation 4 AppleSMC Protocol:**
- Selectors 0 and 1: All IOConnectCallStructMethod calls return KERN_SUCCESS with zeroed output
- Selector 2 (old Gen 3 read): Returns KERN_FAILURE (-536870206)
- Selectors 3-7: Return KERN_INVALID_ARGUMENT (-536870201)
- The old struct format (key, d8, d32, cmd, r, s, sp) does NOT work for selectors 0 and 1
- Generation 4 AppleSMC has a completely different protocol from Generation 3
- Even libSMC.dylib (used by privileged systemstats) cannot read temperature keys
- This suggests SMC temperature keys require elevated entitlements beyond what systemstats has, OR the keys have different names/formats on Apple Silicon

**IOHID Further Investigation:**
- AppleBTM: Opens successfully (KERN_SUCCESS) but IOHIDDeviceGetReport returns KERN_FAILURE (-536870206) with 2048 zero-filled bytes
- The KERN_FAILURE with zero-filled buffer is different from the "no data returned" in Gate 5C
- AppleARMPMUTempSensor: Still cannot be opened as IOHIDDevice

**Key Finding:** Generation 4 AppleSMC blocks ALL temperature key reads from ordinary user processes. Even the libSMC.dylib API (which systemstats uses) returns error -1 for temperature keys. The only directly accessible thermal sensor remains battery temperature via AppleSmartBattery.

**Rule:** Generation 4 AppleSMC uses selectors 0 and 1 (not 2 and 4). The old Gen 3 struct format is incompatible. libSMC.dylib is loadable but temperature keys return error -1 (not found/denied). No unvalidated sensor data enters production.

## 36. Gate 5C Direct Sensor Access Findings

On Apple Silicon M5 Pro (macOS 27.0.1), direct Swift/IOKit access to AppleSMC and IOHID sensors revealed:

**AppleSMC Status:**
- AppleSMC kernel kext loaded (version 3.1.9)
- AppleSMCKeysEndpoint present in IORegistry (Generation 4, IOUserClientClass = AppleSMCClient)
- IOServiceOpen SUCCEEDS (KERN_SUCCESS, port=3347) - ordinary user processes CAN connect to AppleSMCClient
- All key read (selector 2) and key info (selector 4) calls FAIL with KERN_INVALID_ARGUMENT (-536870201) and KERN_FAILURE (-536870206)
- 8 test keys failed: MSST, ASIC%, F0SN, F1SN, XXTc, pSg, CM, KEd
- Generation 4 AppleSMC enforces access controls that ordinary user processes cannot satisfy
- Entitlement requirements unknown - may require specific Apple entitlements not available to third-party apps

**IOHID Status:**
- 75 AppleARMPMUTempSensor services found via IOServiceGetMatchingServices
- ALL 75 failed at IOHIDDeviceCreate - cannot be opened as HID devices from unprivileged processes
- AppleBTM: IOHIDDeviceCreate SUCCEEDS, IOHIDDeviceOpen SUCCEEDS (KERN_SUCCESS)
- AppleBTM feature and input report reads complete without error but return NO DATA (empty reports)
- AppleEmbeddedNVMeTemperatureSensor: NOT tested in this session
- AppleSPUHIDDevice: NOT tested in this session
- HID sensors using Usage Page 0xFF00 are not accessible as IOHIDDevice from ordinary user processes

**Key Findings:**
- AppleSMCClient connection succeeds but key operations are blocked by Generation 4 access controls
- IOHIDDeviceCreate fails for AppleARMPMUTempSensor services (not openable as HID devices)
- AppleBTM opens successfully but returns no report data via feature/input reports
- No fan RPM accessible via any tested interface
- Only battery temperature remains readable without elevated privileges
- Diagnostic utility created: scripts/smc-hid-diagnostic/ (Swift package, IOKit + IOKit.hid)
- All 75 Macroscope tests pass; production source unchanged
- M4 Pro NOT tested

**Rule:** Generation 4 AppleSMC blocks key operations from ordinary user processes even though the I/O user client connection succeeds. HID-based temperature sensors on Apple Silicon cannot be opened as IOHIDDevice from unprivileged processes. Battery temperature via AppleSmartBattery remains the only directly accessible thermal reading without elevated privileges or entitlements.

## 35. Gate 5B SMC and IOHID Sensor Access Findings

On Apple Silicon M5 Pro (macOS 27.0.1), AppleSMC and IOHID sensor access investigation revealed:

**AppleSMC Status:**
- AppleSMC kernel kext loaded (version 3.1.9)
- AppleSMCKeysEndpoint present in IORegistry (Generation 4, IOUserClientClass = AppleSMCClient)
- No direct SMC key read available through subprocess ioreg
- No hex key values exposed as IORegistry properties
- SMC key access requires AppleSMCClient I/O user client connection
- Entitlement requirements unknown (IOUserClientEntitlements=No on child services)
- Fan RPM likely accessible via SMC keys F0N/F1N on Intel Macs, but untested on Apple Silicon

**IOHID Sensor Services (4 classes discovered):**
- AppleARMPMUTempSensor (23 instances: PMU tcal, tdev1-8, tdie1-14) - HID Usage Page 0xFF00, Usage 5
- AppleEmbeddedNVMeTemperatureSensor (1 instance: NAND CH0 temp) - HID Usage Page 0xFF00, Usage 5
- AppleBTM (1 instance: BTM) - HID Usage Page 0xFF00, Usage 72, MaxInputReportSize=2004
- AppleSPUHIDDevice (3 instances: als-temp, accel, gyro) - HID Usage Page 0xFF00, TEMP values=0 in AppleVoltageDictionary
- All sensors use custom HID Usage Page 65280 (0xFF00) - values transmitted as HID reports
- IOHIDDevice open requires IOKit - no Python IOKit bindings available
- hidutil returns (null) for temperature-related device queries

**Key Findings:**
- Only 1 of 30+ temperature sensor services is directly readable without elevated privileges: battery temperature via AppleSmartBattery
- Battery temperature (raw = hundredths of Celsius) is stable and medium-confidence but NOT workload-responsive at sub-second timescales
- No fan/tachometer/RPM services found in IORegistry
- powermetrics requires sudo for ALL samplers (thermal, battery, cpu_power, gpu_power)
- No public sysctl thermal keys on Apple Silicon
- Apple Silicon sensor architecture differs fundamentally from Intel SMC conventions
- No unvalidated sensor data enters production

**Rule:** do not assume Intel SMC conventions apply to Apple Silicon. HID-based sensor values require IOHIDDevice open, not IORegistry property reads. Battery temperature is the only directly accessible thermal reading without elevated privileges or custom IOKit code.

## 34. Shell escaping issues with zsh and special characters

The zsh shell on this system has aggressive glob expansion and history expansion that breaks commands containing parentheses, quotes, or special regex characters. Workarounds:
- Use `/bin/echo`, `/bin/pwd`, `/bin/ls` with absolute paths for simple commands
- Use `/usr/bin/python3` with absolute path for Python scripts
- Avoid heredocs (`<< 'EOF'`) and complex quoting in command strings
- Run Python scripts from files rather than inline
- The `set +H` command only works when run standalone, not in command batches

**Rule:** when shell commands fail with "no matches found", try using absolute paths for binaries and avoid special characters in command strings.

## 32. GPU workload generator must do real compute, not just submit buffers

The original gpu-load-test submitted millions of trivial command buffers per second (2.6M in 30s) but Activity Monitor showed no GPU activity increase. Root cause: the compute kernel processed only 1,024 floats with a simple `sin+cos` operation, completing each command in microseconds. The GPU never sat busy.

**Correction**: Replace with a kernel that dispatches 4M threads, each doing 300 dependent floating-point iterations (sin/cos/tanh dependency chain that prevents compiler optimization), reading from an input buffer and writing to an output buffer. Output verification confirms 100% of elements changed. Post-workload IORegistry readings show Device=100%.

**Rule**: Command-buffer completion count is not evidence of GPU work. The kernel must do computationally meaningful work that cannot be optimized away, and output must be verified to prove the GPU executed it.


Direct IOKit Swift bindings failed to compile through Swift Package Manager on this project. The `IOServiceGetNextObject` function was not found in scope despite `import IOKit`. The working solution uses `Process` with `Pipe()` to run `/usr/sbin/ioreg` and parse the output via regex. This is still read-only IORegistry access, just through the command-line tool rather than the framework API.

**Rule:** when Swift/IOKit interop fails through SPM, subprocess ioreg is a valid fallback for read-only IORegistry inspection. It produces identical data and avoids framework linking issues.


### 38. Gate 5A–5D sensor failures do not establish universal inaccessibility

The M5 Pro investigations confirmed that specific SMC key names, selectors, legacy structures, and IOHIDDevice access attempts failed. `KERN_INVALID_ARGUMENT`, `KERN_FAILURE`, and libSMC return `-1` did not independently identify entitlement denial as the cause. Counts of registry service instances must not be presented as counts of unique physical sensors.

Independent research subsequently suggested alternative read-only access leads: SMC fan keys `F0Ac`/`F1Ac`, temperature key families `Tp*`/`Te*`/`Tg*`, and IOHID event-system access. These are **unverified research leads**, not accepted sensor data.

**Rule:** preserve exact failed attempts and error codes, validate new methods against primary/reference implementations and actual hardware, and never equate a plausible value with a trustworthy sensor identity. No sudo, entitlement bypass, hardware control, or numeric UI card without authorization and validation.

### 39. Gate 5E IOHID Event System Validation

On Apple Silicon M5 Pro (macOS 27.0.1), independent research into sensor-access methods was validated against actual hardware.

**IOHID Event System (VALIDATED):**
- `IOHIDEventSystemClientCreate` + `IOHIDEventSystemClientCopyServices` + `IOHIDServiceClientCopyEvent` + `IOHIDEventGetFloatValue` WORKS
- 245 HID services enumerated; 14 valid PMU tdie die sensors with stable temperatures (34-41C)
- SMC keys obtained from IOHID service `LocationID` property (e.g. TP1b, TP2b, etc.)
- No privileges, entitlements, or sudo required
- Source: bradr23/mac-fan-speed (MIT license) - CIOHIDShim.h/shim.c adapted
- This is the CORRECT interface for Apple Silicon temperatures, NOT `IOHIDDeviceCreate` which failed in Gates 5C/5D

**Fan RPM (BLOCKED):**
- FNum reports 5 fans on M5 Pro
- F0Ac-F4Ac all return KERN_SUCCESS with dataSize=0
- Keys exist in Gen 4 SMC but return no data from unprivileged processes
- Source: bradr23/mac-fan-speed Fans.swift (MIT license)

**SMC Temperature Keys (BLOCKED):**
- All 31 candidate keys (Tp*, Te*, Tg*, MSST, TS0C, etc.) return KERN_SUCCESS with dataSize=0
- Key enumeration (keyFromIndex) returns 0 total keys
- Gen 4 AppleSMC silently accepts all commands but exposes zero keys
- Different from Gates 5C/5D where operations returned KERN_INVALID_ARGUMENT

**Key Distinction:**
- `IOHIDDeviceCreate` (Gates 5C/5D): FAILS for temp sensors - wrong interface
- `IOHIDEventSystemClientCreate` (Gate 5E): WORKS - correct interface for Apple Silicon
- The HID-based sensors use Usage Page 0xFF00, Usage 5, but must be accessed via the event system, not as IOHIDDevice objects

**Rule:** on Apple Silicon, temperature sensors are accessed via IOHID event system (IOHIDEventSystemClient), NOT via IOHIDDevice or SMC keys. Fan RPM and SMC temperature keys remain blocked for unprivileged processes on Gen 4 AppleSMC. Do not confuse IOHIDDevice access with IOHID event-system access.

### 41. Gate 5F Temperature Implementation via IOHID Event System

The Gate 5F implementation added live die-temperature monitoring for 14 PMU tdie sensors using the IOHID event system validated in Gate 5E.

**Key architectural decisions:**
- Used `dlopen` + `dlsym` to resolve private IOKit HID event-system symbols at runtime, avoiding the need to add C source files to the Xcode project (which would cause SwiftPM mixed-language errors).
- The CIOHIDShim header was preserved in the diagnostic tool but NOT copied into the Macroscope Sources directory.
- `TemperatureProvider` is NOT `Sendable` — it is accessed only from the MainActor timer thread via `TemperatureModel`.
- Swift 6 requires `UnsafeMutableRawPointer(mutating:)` instead of `UnsafeMutableRawPointer(_:)`.
- Swift 6 also requires `CFTypeRef` instead of `CFType` in function pointers.
- One `TemperatureModel` manages all 14 sensors; `LiveMetricCard.temperature(_:sensorIndex:)` factory creates per-sensor cards.
- Sampling interval is 1 second — appropriate for thermal measurements.
- PMU tcal and PMU tdev sensors are explicitly excluded (calibration reference and garbage values respectively).
- No CPU/GPU labels are assigned to the sensors — literal identities are preserved.

**Sensor identities (14 total):**
PMU tdie1 through PMU tdie14

**Excluded sensors:**
- PMU tcal (calibration reference)
- PMU tdev1–tdev8 (return garbage values ~-9200°C)

**Rule:** when Swift/IOKit interop requires private symbols, prefer dlopen+dlsym over adding C build targets, to keep the SwiftPM and Xcode project paths clean.

Gen 4 AppleSMC (M5 Pro) has a fundamentally different access control pattern from Gen 3:
- Gen 3: Returns KERN_INVALID_ARGUMENT/KERN_FAILURE for unauthorized keys
- Gen 4: Returns KERN_SUCCESS for all operations but dataSize=0 (empty data)
- Key enumeration returns 0 keys total
- This makes it harder to diagnose whether a key is unknown vs. denied
- libSMC.dylib also returns error -1 for all temperature keys
- The only way to get temperature data is via IOHID event system

**Rule:** KERN_SUCCESS with dataSize=0 on Gen 4 AppleSMC means "access denied or key not exposed," not "key exists with empty data." Do not attempt to parse zero-size data as valid readings.

## 42. Gate 5G Dashboard Top-Boundary Root Cause

A GeometryReader nested inside a ScrollView (via the `scrollableWhenTall()` extension) caused the dashboard's first cards to become inaccessible when temperature cards were added. The GeometryReader inside ScrollView reports the scrollable content size, and the VStack's `frame(maxHeight: .infinity)` conflicted with SwiftUI's ScrollView layout pass, pushing the title and first cards above the visible area with no scroll recovery.

**Correction:** Nest the ScrollView inside the GeometryReader instead. The GeometryReader measures the available window space; the ScrollView scrolls when content exceeds that space. Remove the `scrollableWhenTall()` extension.

**Rule:** When a SwiftUI layout needs both responsive width-based decisions AND vertical scrolling, the GeometryReader must wrap the ScrollView, not the other way around. `GeometryReader` inside `ScrollView` reports content size (not viewport size) and can cause layout conflicts with frame constraints.

## 43. Gate 5G CFRelease Unavailable in macOS 27 Swift SDK

The Swift SDK for macOS 27 explicitly marks `CFRelease` as unavailable (`CF_EXPORT void CFRelease(CFTypeRef cf)` with a note saying it's deprecated/removed). Direct calls to `CFRelease` fail to compile.

**Solution:** Resolve `CFRelease` at runtime via `dlopen` + `dlsym` using a function pointer typealias:
```swift
private typealias CFReleaseFn = (@convention(c) (UnsafeRawPointer) -> Void)
```
Then cast CF objects to `UnsafeRawPointer` via `unsafeBitCast` before calling the resolved function pointer.

**Rule:** When the Swift SDK marks a Core Foundation function as unavailable, resolve it at runtime via dlopen+dlsym rather than attempting workarounds that suppress compiler warnings. Suppressed warnings are not proof of correctness.

## 44. Gate 5G Sensor Mapping Evidence Standards

Sensor-hardware associations must be classified as "confirmed," "likely unconfirmed," or "unknown" based on repeatable evidence, not single-workload observations. GPU-specific associations require a dedicated GPU workload phase with sufficient samples. Short phases (30s) may not capture full thermal response curves.

**Rule:** Do not relabel UI cards with speculative sensor mappings. Preserve raw observations and analysis separately. M4 Pro compatibility must not be inferred from M5 Pro data alone.

## 45. Gate 5G Diagnostic Tool Portability

Scripts created during investigation must not embed user-specific absolute paths (e.g. `/Users/joshduncan/GitHub/Aetheris-Workshop/tools/macroscope`). Such paths break when the repository is cloned elsewhere or when the script is invoked from a different working directory.

**Correction:** Derive the project root from the script's own location:
```python
from pathlib import Path
PROJECT_ROOT = Path(__file__).resolve().parent.parent
```
Use `pathlib.Path` operators (`/`) for all path construction. `subprocess.run` accepts `Path` objects directly in Python 3.6+.

**Rule:** Every project-local script must compute its project root from `Path(__file__).resolve().parent.parent` (or equivalent). Hard-coded absolute paths are a portability defect, not a convenience. Validate by invoking the script from a directory outside the repository.

## 47. Native Swift Telemetry Harness CPU Overhead Under Workload
The Swift harness's own CPU overhead spikes to 100% when running 15 CPU workers because the harness process itself runs the workers. This is expected and does not reflect Macroscope overhead. The harness's telemetry collection CPU overhead (separate from workers) remains ~0.85-1.0%.

**Rule:** when measuring harness overhead, distinguish between workload workers and collection overhead. The harness workers consume CPU that would otherwise be available for the workload being measured.

## 48. Long-Duration RSS Stabilization Pattern
On 24GB M5 Pro macOS 27.0.1, Macroscope RSS settles from ~50MB to ~71MB after an initial ~5-minute allocation period, then remains stable with only +1.4% change between first and second half of a 30-minute test. The peak RSS (~83MB) exceeds the steady-state mean (~71MB) due to IOHID client allocation fluctuations, not a leak.

**Rule:** do not claim a memory leak from rising RSS in a short test. Distinguish transient allocation settling from persistent upward trends. A +1.4% change over 30 minutes is stable, not leaking.

## 49. Collection Latency Below 250ms Target
The proposed 250ms collection latency target is not met in practice. Measured latency averages ~327ms across all experiment types, with p95 ~344ms and max ~407ms. The dominant cost is the IOHID temperature diagnostic subprocess (~200-250ms of the total ~330ms). Mach CPU and Thermal collectors are fast; GPU (ioreg subprocess) adds ~50-100ms.

**Rule:** do not optimize based on assumptions. Measure actual latency and identify the slowest collector. The IOHID subprocess is the bottleneck; optimizing it would require in-process IOHID access rather than subprocess invocation.

## 51. GPU Collection Uses Subprocess ioreg with ~103-120ms Overhead Per Sample
The existing GPUProvider launches `/usr/sbin/ioreg` as a subprocess for every 500ms sample. The ioreg subprocess itself takes ~19ms mean, but the total GPU collector overhead in the telemetry harness reaches 103-120ms per sample due to ManagedProcess polling overhead. The overall collection latency averages ~327-336ms, with the IOHID temperature diagnostic being the dominant bottleneck (~223ms) and GPU being the second (~103-120ms).
**Rule:** do not assume GPU collection is cheap. The subprocess approach adds measurable latency. If direct IOKit access becomes available, it would eliminate the ~19ms subprocess startup but the dominant cost is the ManagedProcess polling loop, not the ioreg execution itself.

## 52. Direct IOKit GPU Read Works Standalone But Fails in XCTest
A prototype using `import IOKit` with `IOServiceGetMatchingService` + `IORegistryEntryCreateCFProperty` works correctly in standalone Swift scripts (returns valid GPU utilization). However, in the XCTest test environment, `IOServiceGetMatchingService` returns `MACH_PORT_NULL` (service not found) even though the same IOKit symbols resolve and the standalone script finds the service. The standalone script finds the service (port 15619) and reads PerformanceStatistics successfully. This is likely a sandboxing/entitlements difference between the XCTest bundle and a standalone process.
**Rule:** do not assume a working standalone script proves test-environment correctness. The subprocess ioreg approach remains the only validated GPU collection method across both production and test contexts. Do not replace GPUProvider without validated test-environment evidence.

## 56. netstat fixed-width output requires whitespace-collapse parsing

macOS `netstat -nib` output uses fixed-width columns with **variable whitespace** between fields. Using `split(separator: " ", omittingEmptySubsequences: false)` produces empty strings for consecutive spaces, shifting all field indices and causing every parsed value to be wrong.

**Evidence:** Debug output showed `network=''` for every line, `ibytes_field=''` for most lines, and field indices completely misaligned. The fix: use `components(separatedBy: .whitespaces).filter { !$0.isEmpty }` to collapse all whitespace runs into single delimiters.

**Rule:** never use `split(separator: " ")` on fixed-width columnar output. Always collapse whitespace or use regex-based parsing. Verify parser output against actual command output before trusting parsed values.

## 55. macOS netstat is at /usr/sbin/netstat, not /usr/bin/netstat

The `netstat` command lives at `/usr/sbin/netstat`, NOT `/usr/bin/netstat`. Using the wrong path in `Process.executableURL` causes `Process.run()` to throw a `NoSuchFileError`, which is caught and logged at `.error` level, but the method returns an empty string. This produces silently zeroed counters with no visible test failure (since tests use synthetic fixtures, not live netstat).

**Evidence:** `which netstat` returns `/usr/sbin/netstat`. `/usr/bin/netstat` does not exist. The NetworkProvider was using `URL(fileURLWithPath: "/usr/bin/netstat")`, causing every sample to return empty counters → 0 B/s rates.

**Rule:** verify executable paths with `which` or `ls` before hard-coding them. Do not assume standard utilities are in `/usr/bin/`; many system utilities live in `/usr/sbin/` (administrative/networking tools) or `/sbin/` (system administration).

## 54. macOS getifaddrs() ifa_data is NOT if_data64 for AF_LINK entries

The prototype (and Gate 6B initial implementation) assumed that `getifaddrs()` populates `ifa_data` with `if_data64` structures containing interface statistics (`ifi_ibytes`, `ifi_obytes`, etc.). This is **incorrect** on macOS.

**Actual behavior:** On macOS, `getifaddrs()` populates `ifa_data` with `sockaddr_dl` (20 bytes) for AF_LINK entries — this is link-layer address information, NOT interface statistics. The `if_data64` structure is 128 bytes. Casting `ifa_data` to `if_data64*` and reading `ifi_ibytes` (at offset 64) and `ifi_obytes` (at offset 72) reads undefined memory beyond the `sockaddr_dl` allocation.

**Evidence:**
- Python ctypes diagnostic confirmed `ifa_data` points to `sockaddr_dl` (sdl_len=6 for most interfaces, sdl_len=24 for lo0)
- C struct verification: `sizeof(if_data64)=128`, `sizeof(sockaddr_dl)=20`
- `ifi_ibytes` was always 0 in the diagnostic (reading garbage at offset 64)
- `netstat -nib` shows real cumulative byte counters (en0: 23.6GB RX, en8: 8.1GB RX)

**Correct approach:** Use `netstat -nib` subprocess for cumulative byte counters. The `-n` flag suppresses reverse DNS lookups, making each invocation ~8ms instead of ~5s. Use `getifaddrs()` only for interface name/flag discovery and classification.

**Rule:** do not assume macOS `getifaddrs()` `ifa_data` contains `if_data64`. It contains `sockaddr_dl` for AF_LINK entries. Use `netstat -nib` for cumulative byte counters.

## 53. Observer Effect Measured via Controlled A/B/C Comparison
A controlled 5-minute observation per condition (Macroscope running, stopped, restarted) measured:
- Macroscope CPU overhead: ~1.83-1.88%
- Macroscope RSS: ~96-98 MB
- System CPU delta between running/stopped: ~0.2% (within normal variation, not statistically significant)
- Harness CPU: ~1.38-1.44% (consistent across all conditions)
- Collection latency: ~327-336ms (IOHID bottleneck at ~223ms, GPU at ~103-120ms)
**Rule:** small CPU differences (<1%) between conditions should not be claimed as definitive observer effect without statistical significance. Report measured values and let the human judge significance.

## 50. All 14 PMU tdie Sensors Are CPU-Responsive
On M5 Pro macOS 27.0.1, all 14 PMU tdie sensors show significant temperature response to bounded multicore CPU workload (deltas of 10.8-18.7C). Three sensors (tdie1, tdie6, tdie8) also show meaningful GPU-responsive deltas (5.5-9.6C), consistent with SoC heat spread. No sensor is GPU-only responsive.

**Rule:** do not assign CPU/GPU labels to sensors based solely on correlation. Heat spreads across the shared SoC. Preserve literal PMU tdie identities. CPU/GPU association classifications are evidence-grade observations, not production labels.

## 46. Native Swift Telemetry Harness Results

A separate Swift 6 validation package was created beneath `scripts/telemetry-validation-swift/`. It reuses the existing Metal GPU executable and IOHID temperature diagnostic, while collecting CPU via Mach counters and GPU/thermal/process metrics through bounded native or subprocess operations.

An earlier agent reported 253 ms Swift and 864 ms Python average collection latency in separate short M5 Pro observations. These were not controlled equivalent runs, so they do not establish a language-level performance comparison. The agent also reported 61.38% aggregate CPU during a 15-worker phase and 18.48% during a single-worker phase; the phases had different baselines. Sensor associations remain unproven.

The first signal implementation set SIGINT to ignored but kept its dispatch signal source only in a local variable, so the source was released while SIGINT remained ignored. A global dispatch queue alone did not solve the lifetime problem. Retain the source for the entire experiment, test real signals, and use interruptible waits and bounded child cleanup. A 2026-12-06 follow-up observed 0.091–0.165 seconds from SIGINT to exit in five live phase-specific tests; GPU cancellation was sent after a report confirmed Metal submissions. The GPU diagnostic's JSONL was buffered when redirected; flushing each report was necessary to verify activity before cancellation.

The Python analyzer accepts the closed partial phase but ignores its incomplete status and cancellation record. Inspect raw JSONL or the summary to distinguish cancellation from completion. A short post-fix observation averaged 316.57 ms across four samples, above the proposed 250 ms target; this is not a controlled before/after comparison.

## 55. Network validation transfer size and cleanup evidence

A live SMB smoke test exposed a false-success bug: URL resource-value file-size detection produced zero transferred bytes while the 256 MB test completed with a success-shaped JSONL status. Transfer loops must use `FileManager.attributesOfItem(...)[.size]` as the authoritative local/remote file size and must report incomplete transfers when the bytes read or written differ from that size.

Network cleanup was also previously unsafe: it could remove every non-symlink in a run directory without proving ownership. The current contract is fail-closed: a missing, corrupt, mismatched, outside-run, or symlink-substituted manifest preserves uncertain artifacts and emits an explicit cleanup error. Cleanup may remove only the regular file named by the validated manifest, the manifest itself, and an empty run directory.

Real SIGINT testing is not implied by unit cancellation tests. In live validation, the exact harness PID must receive SIGINT, exit status 130 must be observed, JSONL cancellation records and incomplete phase markers must be validated, and remote/local artifacts must be checked after shutdown.

**Rule:** never call a live transfer successful until transmitted bytes, elapsed time, checksum match, JSONL records, and cleanup evidence agree. Never weaken manifest ownership checks to make cleanup appear complete.

## 57. Versioning and build identification is a permanent requirement

The Xcode build phase now stamps a per-user SQLite sequence and artifact UUID
into each built bundle before signing. Local Debug and Release builds share the
sequence, but independent machines or ephemeral CI workers cannot guarantee a
global order without shared state. Reopening or copying an artifact must not
allocate a new identity.

On the M5 development host, several disconnected `en*` interfaces still
reported `IFF_RUNNING`. Confirmed inactive media with unchanged counters can
be omitted from status assessment; a transition, unexpected traffic, or
unavailable media evidence must remain Unknown. Active `en8` reported
1000baseT full-duplex through both native media inspection and `ifconfig`,
while active Wi-Fi `en0` did not expose a defensible negotiated rate there.

Gate 6B established permanent versioning policy for Macroscope. The marketing version (`CFBundleShortVersionString`), build number (`CFBundleVersion`), development gate, and release classification must be maintained as a single authoritative source. The About window reads everything from `ApplicationMetadata` — no duplicated version constants.

**Rule:** every future gate must inspect, preserve (unless authorized), or increment version metadata; update `ApplicationMetadata.swift` for gate/classification changes; keep the About window synchronized; verify the compiled bundle; and record the result in status. Do not embed gate identifiers in `CFBundleVersion`.

## 58. Thermal state and PMU temperature history belong to separate observations

Apple's thermal state and PMU die-temperature samples can arrive on different cadences and must not be combined by array index or by the current state. A temperature observation must retain only the latest valid thermal state whose wall-clock timestamp is at or before that observation; future states are excluded and unknown states remain neutral.

**Rule:** thermal history is an aggregate of valid PMU sensor observations at each shared observation timestamp. Average and hottest values ignore unavailable sensors, never invent a sensor inventory, and never use Celsius thresholds to infer Apple thermal state. Historical segment colors preserve the associated observation's state and must not recolor when the current state changes.

## 59. Chart collection identities must remain stable across evaluations

On 2026-12-08, Macroscope crashed with `EXC_CRASH (SIGABRT)` in AttributeGraph while Charts was evaluated. The shared renderer assigned a new UUID to every `ChartSegment` whenever `chartSegments` was recomputed, so each dynamic `ForEach` update replaced all segment identities. A controlled Gate 7B-only run reproduced the same `grow_region` / `add_output_edge` stack with Memory and Thermal graphs disabled. Deterministic identities based on averaged bucket IDs or high-resolution sample timestamps were followed by six-minute A/B/C/D runs and a 30-minute full-feature run without a recurrence; RSS and rendered mark counts stayed bounded.

**Rule:** Swift Charts collections rebuilt during view updates must use deterministic identities tied to their logical samples, not fresh UUIDs. Keep identity stable when style changes, and test rolling sample windows, missing values, and repeated state transitions. This incident is distinct from the earlier invalid-range crash; retain its separate two-point guard. The thermal graph had no historical temperature samples in the runtime observation, and Gate 7C remains pending human acceptance.

## 60. Stable identities alone did not prevent dynamic chart allocation growth

Controlled Debug observations after the identity correction found live series with fixed axes grew from 18,234 to 152,816 AttributeGraph graph-data allocations in about ten minutes, while fixed series with normal forced view evaluation remained flat. Changing Y domains with fixed series added only about 44 allocations per minute. A later Release process crashed in `AG::data::table::grow_region`. These results identify a changing-series/rendering boundary, not the private Charts implementation mechanism.

A separate Debug probe retained Charts axes but drew changing lines in a Canvas overlay. Over about ten minutes, graph-data allocations rose from 1,158 to 1,326 (about 17 per minute), while the former 60-minute history retention and normal telemetry continued. This probe was not a matched Release comparison. It motivated the current renderer; its summary accessibility does not reproduce per-point Charts accessibility, and human graph acceptance remains pending.

The final five-minute-retention arm64 Release survived at least 76m16s. From 6m09s to 76m16s its graph-data allocations rose 1,127 to 2,215 (about 15.5/min), but general AttributeGraph allocations and physical footprint still increased: 233.7 to 430.3 MB with a 491.0 MB peak. Thus the original allocation rate was greatly reduced, not proof of completely flat memory. A 70-minute window of instantaneous CPU samples averaged 14.26%; comparisons to previous Debug runs are not matched Release benchmarks.

**Rule:** measure changing chart data independently from view invalidation and axis changes; bounded visible marks and deterministic identities alone do not prove bounded framework allocations. Record actual observation durations, process identity, telemetry continuity, and visual limitations.

## 61. Temperature status and system thermal state are independent

The approved 70/85/95 presentation boundaries classify PMU Celsius readings separately from Apple's categorical thermal state; they are application defaults, not hardware safety limits. Average and hottest temperature graph runs must split at their own status transitions and at missing data, including within a single averaging bucket. A current or historical Apple thermal state must not recolor recorded temperature measurements.

Synthetic fixtures can exercise simultaneous states without hardware stress, but an opt-in Debug fixture and static window captures do not prove interactive transition behavior. Accessibility permission may block automated control even when window-specific screenshots work.

At 1600 x 1150 points, a December 11 matched three-minute comparison showed AttributeGraph graph-data allocations rising from 2,038 to 27,763 in the previous Release and from 2,040 to 28,291 in the status-border Release. A longer status-border run reached 2,240 MB physical footprint in about twelve minutes and was stopped; this reproduces severe growth in both builds under those conditions but does not establish its cause. Do not equate an earlier narrow-window or short observation with stability at this geometry.

## 62. A moving Charts time domain can grow AttributeGraph even with Canvas lines

On December 11, controlled arm64 Release profiling at 1600 x 1150 points kept telemetry and five-minute history active. Over approximately five minutes, disabling graph views kept graph-data allocations at 465; freezing graph series and time range kept them at 1,017. Frozen series with a moving time domain grew from 1,961 to 46,755 allocations; live series with a fixed domain grew only from 1,020 to 1,037. Freezing only the Charts time axis, while retaining live Canvas data and a moving Canvas range, grew from 1,023 to 1,047. These experiments isolate the moving Charts axis configuration, not the private framework mechanism or a specific modifier.

The renderer now uses a fixed 0...1 Charts X domain and maps the 0.25 and 0.75 tick labels back to the real moving time window. Canvas continues to use real timestamps. The first corrected Release comparison grew from 1,022 to 1,048 graph-data allocations and from 146.1 to 197.6 MB physical footprint in 5m10s. The monitoring script then stopped the process because its allocation-count parser was incorrect; this was a guard failure, not a memory safety stop.

A second corrected Release survived a 31-minute guarded observation: graph-data allocations increased from 1,014 to 1,141 (about 4.1/min), while physical footprint increased from 148.8 to 257.7 MB with a 336.4 MB sampled peak. History and graph evaluation continued. Footprint was not flat, and visual inspection did not establish interactive behavior or the cause of partial numeric glyphs in later captures.

**Rule:** compare changing axis configuration independently from changing series and Canvas rendering. Keep chart coordinates and displayed timestamp labels aligned, preserve unmodified sample timestamps, and validate long-running memory behavior in the exact Release build; a short improvement does not prove indefinite stability.

## 63. Nonzero block-driver counters do not imply physical devices

On December 11, IORegistry ancestry identified two active disk-image drivers alongside the internal SSD. The current Disk parser includes all three because it filters on nonzero counters, not media type. Its aggregate reset check cannot establish per-device continuity, and absent parsed counters become zero. Earlier physical-only filtering claims were therefore incorrect.

**Rule:** verify the actual device scope and counter continuity before assigning a capacity denominator. Storage size, bus bandwidth, and a single physical SSD specification do not establish the utilization of an aggregate that can include virtual devices. A Debug-only status simulation is not evidence that a production capacity assessment exists.

## 64. Mach and IOHID Copy ownership caused sustained memory growth

On December 12, 2026, Josh reported that M4 Pro Build 12 remained responsive while Activity Monitor memory grew from approximately 1.30 GB at 6h23m to 2.00 GB at 10h59m, approximately 152 MB/hour over the 4h36m interval. These are Activity Monitor observations, not heap measurements. That process was not accessed or disturbed.

On the M5 development Mac, a separate existing Build 12 process at 11h13m had a 2,065 MB physical footprint and approximately 99,000 KiB RSS. `vmmap` reported approximately 1.1 GiB untagged VM, 772.5 MiB allocated in the default malloc zone, and 994 KiB in the AttributeGraph graph-data zone. The physical footprint includes memory not currently resident; these measurements are not interchangeable. This single snapshot does not prove that the M4 has the same allocation composition.

The CPU provider passed `mach_host_self()` to `vm_deallocate`, which returned `KERN_INVALID_ARGUMENT`, and supplied processor count rather than the returned integer count for the byte length. An isolated real `host_processor_info` call returned 60 integers for 15 processors; deallocation using the host port returned 4, while using the task port and returned length succeeded. In a separate provider-only probe, 400 pre-fix samples increased untagged memory from 16 to 6,416 KiB; the corrected provider did not produce an untagged category after 400 samples. The correction releases the out-of-line allocation in the current task on both initialization and every successful sample, including the processor-count mismatch path, and logs deallocation failure.

The temperature provider also omitted ownership of IOHID Copy results. In matched isolated 400-sample M5 probes, the pre-fix heap retained 96,402 CFStrings, 96,400 CFString storage allocations, and 5,600 HID events; the corrected heap had two CFStrings and no HID events. The correction consumes copied properties with `takeRetainedValue()` and releases each copied event. Both probes produced 14 readings per sample. These targeted results establish two concrete leaks, not their exact share of M4 growth or proof of long-term stability.

The CPU and Memory providers also acquired a new `mach_host_self()` send-right reference on each sample without releasing it. The existing M5 process showed 65,535 host send-right user references; an isolated experiment increased references from 2 to 102 with 100 calls and returned them to 2 with 100 deallocations. CPU and Memory regression tests both failed before the correction and passed afterward. Each provider now owns one host right for its lifetime and deallocates it on destruction. The memory impact of accumulated references has not been measured.

In a short M5 dashboard comparison at 1280 x 1410 points, fresh Build 12 `footprint` measurements rose from 200 to 214 MB between 37 seconds and 4m37s; corrected arm64 Release Build 16 rose from 140 to 159 MB between 40 seconds and 4m41s. These are separate processes with variable graphics accounting, and the baseline overlapped build and test activity, so their absolute footprints are not a controlled estimate of savings. Over the same windows, `vmmap` untagged virtual size grew from 1,232 to 8,928 KiB in Build 12 versus 48 to 64 KiB in Build 16; default-zone allocated bytes grew from 16.2 to 23.0 MiB versus 15.4 to 16.6 MiB. AttributeGraph graph-data allocation counts changed from 1,029 to 1,047 versus 1,018 to 1,042. Build 16's host-port references remained at three. These short observations support the targeted ownership corrections, not long-term whole-process stability or an attribution of M4 memory growth.

After the five-minute retention boundary, Build 16 reported 613 CPU, 613 memory, 601 GPU, 306 disk and 307 network samples, and 4,298 temperature samples across 14 sensors. The thermal transition ring was empty after expiry; its separate last-valid-state baseline remains available for queries. Ring capacities are 616 at half-second cadence and 309 at one-second cadence, including bucket context. The inventory can still grow with continually new sensor names, because unavailable sentinels keep old identities, and repeated dashboard appearances can add history subscriptions; neither is established as the cause of the observed run.

The final suite passed 314 tests, including the Mach ownership regressions; path and status JSON validation also passed. A prior full-suite attempt failed one hardware-dependent GPU utilization-delta assertion, which passed on targeted retry and on subsequent full runs. Build 16's embedded identity was verified and a window capture showed six cards, graph segments, and 14 sensors, but partial or missing glyphs remained visible and interactive behavior was not verified. No deterministic IOHID ownership unit test was added; the matched real-provider heap probes provide the direct evidence.

**Rule:** release Mach out-of-line memory against the receiving task with the API's returned element count, balance Mach send-right acquisitions, and explicitly transfer or release every Core Foundation Copy result when calling dynamically resolved functions. Compare physical footprint, RSS, malloc allocations and VM categories separately; bounded history and reduced AttributeGraph graph-data allocations do not exclude provider leaks.
