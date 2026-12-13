# Macroscope — Design

## 1. Purpose

Macroscope is a standalone native macOS system-monitoring application. It presents trustworthy current system telemetry first and, after the live layer is accepted, synchronized historical trends. It is a public tool in the Aetheris Workshop, not an Aetheris runtime dependency.

The rebuild exists because the prototype repeatedly passed builds and tests while failing human-visible acceptance. The new design therefore treats runtime identity, direct live-state publication, responsive geometry, metric semantics, and human observation as first-class architecture.

## 2. Platform and project boundary

- Native Swift application for Apple Silicon, targeting **macOS 27.0 or newer**. Xcode target, test target, package manifest (if present), effective build settings, and built app metadata must agree.
- SwiftUI for composition, with AppKit where required for precise window and launch behavior.
- Swift Charts may be introduced only after the live layer is complete and accepted.
- All authoritative files live below `Aetheris-Workshop/tools/macroscope/`.
- External build directories are disposable output only.
- One source tree, one test tree, and one native application identity.

## 3. Product invariants

1. **Live telemetry is independent of history.** Current-value publication never depends on graph state, selected range, retained samples, persistence, or historical queries.
2. **Window geometry drives presentation.** The window is freely resizable in both dimensions; cards reflow, resize, and change information density without clipping.
3. **Metric semantics precede presentation.** A number is not displayed until its meaning, units, aggregation, availability, and validation method are defined.
4. **Unavailable is not zero.** Unsupported, denied, stale, faulted, and not-yet-sampled states remain distinguishable.
5. **Human-visible behavior is a gate.** Source intent, build success, tests, and screenshots do not substitute for observing the exact current app instance.
6. **Observer effect is bounded.** Collection and rendering must not materially distort the workload being observed.

## 4. Live-first architecture

### 4.1 Required path

```text
Metric Provider
    -> typed live reading and availability
    -> Live Metric Model
    -> reusable Live Metric Card
```

Each provider owns collection and interpretation of one metric family. Each live model owns current state needed by the UI. Each card renders supplied state and does not know how the metric was collected.

### 4.2 Later historical path

After all desired live metrics and resizing are accepted:

```text
Provider output
    -> History Ingestor
    -> bounded in-memory history
    -> History Query abstraction
    -> graph representation inside the existing card
```

Future persistence may implement the same query contract. History is a consumer, not the authority for live state.

### 4.3 Prohibited coupling

- A graph range cannot start, stop, or change provider sampling.
- Empty history cannot hide or reset a live value.
- A persistence failure cannot stop current telemetry.
- A card cannot query a provider or database directly.
- Historical rendering cannot dictate dashboard geometry.

## 5. Reusable live-card system

A shared card component owns:

- surface, border, corner, spacing, and accent tokens;
- title and availability state;
- stable current-value typography;
- compact, medium, and expanded content representations;
- accessibility label and summary;
- an optional future historical-content slot.

The card does not own final position or dashboard dimensions.

### 5.1 Information density

A metric may present:

- **compact:** short label, current value, availability/state;
- **medium:** title, current value, one truthful detail line;
- **expanded:** primary value plus meaningful breakdowns, diagnostics, or future graph.

Use available geometry to select the richest representation that fits. Extra space must reveal useful information, not merely enlarge whitespace.

### 5.2 Stable values

Digit growth, unit changes, positive/negative signs, and transitions to `N/A` must not shift neighboring controls unpredictably. Use stable field widths or alignment appropriate to the design.

### 5.3 Performance status assessment

Every metric tile border communicates an assessed `Normal`, `Warning`, `Elevated`, `Critical`, or `Unknown` status. Use green, yellow, orange, red, and gray respectively. Gray means only unknown or unavailable; missing data, invalid configuration, invalid capacity, non-finite values, or stale readings must never fall back to `Normal`.

The reusable assessment is a pure, deterministic mapping from a validated observation, its meaningful capacity where required, and a metric-specific threshold configuration to one of these statuses. For ordered warning, elevated, and critical boundaries `W < E < C`, classify values below `W` as Normal, `[W, E)` as Warning, `[E, C)` as Elevated, and `>= C` as Critical. Boundaries are inclusive at the more severe status. Missing or invalid thresholds produce Unknown. Do not clamp an invalid observation into a valid status.

Percentage utilization must be relative to meaningful, validated capacity: whole-host CPU capacity; a human-approved memory utilization or pressure definition; GPU capacity with validated semantics; disk device capacity or validated pressure; and negotiated network bandwidth or another validated capacity. Rate-only disk or network readings do not establish saturation. If the denominator or capacity evidence is unavailable, the status is Unknown. Assess every PMU sensor independently in Celsius using separately approved temperature criteria; percentage thresholds cannot be reused as Celsius thresholds without explicit physical-risk approval.

Apple `ProcessInfo` thermal state is a separate categorical assessment: Nominal/green, Fair/yellow, Serious/orange, Critical/red, and Unknown/unavailable/gray. The Thermal tile's state text, border, and current-state indicator follow that reported state. PMU numeric values and their borders instead follow each sensor's own temperature assessment, never Apple thermal state.

The five-minute thermal history remains unchanged. Its average PMU series is solid and its hottest PMU series dashed. Each historical line segment is colored by the temperature status assessed from the recorded temperature sample(s), not by current or historical Apple thermal state. Averaging splits runs at temperature-status transitions and missing data; the existing Canvas renderer remains in place.

The approved configurable defaults are Warning 70, Elevated 85 and Critical 95; they apply to valid utilization percentages and separately to valid PMU temperatures in degrees Celsius. These are Macroscope presentation defaults, not hardware safety limits. There is no Settings interface or persistence. CPU uses aggregate busy/total processor time; Memory uses active plus wired bytes relative to physical RAM, not OS pressure. GPU capacity semantics remain unvalidated; Disk lacks a validated capacity or pressure reference, so its live border is Unknown. Network displays aggregate throughput but its labeled border assesses the most-utilized eligible Ethernet interface against its negotiated full-duplex speed; Wi-Fi does not set that border. If Ethernet selection cannot be established reliably, the border is Unknown. Explicitly unavailable, invalid, non-finite, stale, and invalid-capacity inputs are Unknown. No stale-age limit is approved, and most live readings do not carry timestamps, so time-based staleness cannot yet be detected automatically. The evaluator supports a supplied stale indication without inventing a timeout. No hysteresis or sustained-duration rule is implemented; the former three-sample comment had no corresponding shared implementation or specified scope.

## 6. Responsive dashboard

The dashboard layout owns geometry.

- Wide windows may use several columns.
- Medium windows reduce column count while preserving card usability.
- Narrow windows use a one-column flow.
- Wide/short and narrow/tall windows are separate geometry cases.
- Vertical scrolling is allowed when content genuinely exceeds height, but it cannot replace reflow or conceal clipped header controls.
- Cards may define minimum usable dimensions but must not impose a fixed dashboard width or height.
- Continuous resizing must remain usable between test anchors.

Initial visual validation anchors include compact, narrow/tall, medium, wide/short, and large-window cases. The final matrix belongs in tests once the scaffold exists.

The six primary cards share one responsive grid, ordered CPU, Memory, Thermal, GPU, Disk I/O, and Network I/O. The adaptive PMU sensor grid follows it. All cards use the shared font-measured minimum width; graph-only content is removed when a card is too narrow and restored with its existing history and rendering mode when space returns.

Non-thermal card identities use one injectable palette and remain independent of status color. The previously approved identity colors were CPU cyan `#22D3EE`, Memory violet `#C084FC`, GPU indigo `#818CF8`, Disk blue `#38BDF8`, and Network purple `#A78BFA`. The subsequent refinement used CPU `#22D3EE`, Memory `#C084FC`, GPU `#818CF8`, Disk `#2563EB`, and Network `#EC4899`. The newly approved defaults are CPU `#22D3EE`, Memory `#2563EB`, GPU `#EC4899`, Disk `#C084FC`, and Network `#818CF8`. Existing Memory and GPU graph-series colors remain unchanged. Disk Read and Network Receive remain cyan `#22D3EE`; Disk Write and Network Transmit remain purple `#A78BFA`. GPU Tiler remains independently purple. For available non-thermal readings, primary numeric values retain their metric identity color regardless of status-border color; unavailable values remain gray. Settings and persistence are not implemented.

Status borders use only the assessment mapping in section 5.3, never the metric identity palette. Apple thermal-state colors remain Nominal/green, Fair/yellow, Serious/orange, Critical/red, and Unknown/unavailable/gray. The Thermal tile's text, border, and current indicator agree with the current Apple state. Each PMU sensor's value and border use its own temperature status, independent of Apple state. Historical average/hottest temperature lines use status assessed from their recorded temperatures, with average solid and hottest dashed; they never inherit current or historical Apple state. Debug builds can opt into visibly labeled synthetic dashboard fixtures using `MACROSCOPE_SIMULATE_STATUS`; normal Release builds exclude the fixture.

## 7. Metric requirements and acceptance order

### 7.1 CPU

- Define whole-system utilization semantics and sampling interval.
- Use elapsed time correctly for cumulative counters.
- Validate direction and rough magnitude against Activity Monitor under idle and bounded load.
- Prove current values update visibly in the exact running build.

### 7.2 Memory

- Present physical memory total and one or more explicitly named components.
- Do not label `active + wired` as generic Activity Monitor `Memory Used`.
- If a combined utilization percentage is used, document its numerator and denominator in code and UI help.
- Treat pressure, compressed memory, cached files, swap, app memory, and wired memory as distinct concepts.
- Validate displayed values against Activity Monitor while acknowledging semantic differences.

### 7.3 Thermal

- Public thermal state may be presented when supported.
- Actual sensor temperatures are a separate capability and must not be inferred from a categorical thermal state.
- Unsupported sensors remain unavailable.

### 7.4 GPU

- Do not present experimental AGX/IOKit values as authoritative until source, units, range, aggregation, portability, and behavior under real GPU load are understood.
- Keep undocumented interfaces isolated behind a capability boundary.

### 7.5 Fans and actual temperatures

- Fan RPM and actual temperatures are desired live metrics.
- Use only validated read-only capability paths.
- Fan control is out of scope.
- Absence of a supported path is an honest unavailable state, not a fabricated zero.

### 7.6 Disk

- Rebuild from first principles; do not reuse the prototype provider.
- Define whether values are host-wide or device-specific and whether they represent logical or physical I/O.
- Validate counter deltas, elapsed time, reset handling, units, and aggregation against Activity Monitor under bounded activity.

### 7.7 Network

- Rebuild from first principles; do not reuse the prototype provider.
- Define included interfaces and exclusions, interface lifecycle, counter reset/wrap behavior, and decimal/binary unit policy.
- Validate receive/transmit values against an independent macOS reference under bounded traffic.

## 8. Build identity

The native app must have one deterministic build/launch procedure rooted in the project.

A valid GUI evidence chain includes:

- project path;
- branch and commit or working-tree state;
- exact build command;
- explicit disposable output path;
- exact generated app path;
- termination of older processes;
- launch of that exact bundle;
- verification of the running executable path;
- runtime observation tied to that instance.

Repeatable project-local automation may be added after the scaffold is proven. Automation is not a substitute for understanding the chain it executes.

## 9. Implementation gates

### Gate 0 — Clean native identity

One project, one app, one executable identity, verified build and launch path.

### Gate 1 — Responsive live-card shell

Reusable cards and adaptive dashboard work with fixture values through continuous resizing.

### Gates 2–8 — Live metrics

CPU, memory, thermal, GPU, fan/temperature, disk, and network are added in that order unless a human changes the priority. Each metric requires semantics, tests, independent comparison where possible, exact-build GUI observation, and status evidence.

### Gate 9 — Live acceptance

All desired live metrics, unavailable states, stable numeric fields, and resize behavior are human-accepted. Observer effect is measured with the live UI functioning.

### Gate 10 — History

Add bounded in-memory history as a separate consumer of provider output. Live UI remains functional if history is disabled or empty.

The current default is five minutes in memory, shared with the graph display duration through `HistoryConfig`. Fixed-capacity ring buffers allow one averaging-bucket interval of boundary context; a prior valid thermal state is retained when needed. Periodic time pruning is a secondary limit, so stale samples can remain until the next 30-second pass. Existing sampling cadences and hard capacity ceilings remain unchanged. A future numeric duration setting may supply this configuration and persist it, but neither a Settings interface nor historical persistence is implemented.

### Gate 11 — Graphs

Add historical representations inside existing cards. Graph rendering adapts to card geometry and preserves truthful gaps and availability states.

The current renderer uses Swift Charts for axes and a bounded SwiftUI Canvas overlay for historical line segments. Stable point and segment identities and epoch-aligned averaging are retained; temperature-series colors now use recorded temperature status rather than historical Apple thermal state. The Canvas exposes a latest-value accessibility summary, not the former per-point Charts accessibility.

### Gate 12 — Time ranges

Future range selection remains deferred; the current display and retention use the same five-minute default. A future numeric duration setting is intended to configure both. Startup domains show unsampled time honestly.

### Gate 13 — Persistence and external access

After the live and graph layers are stable, add SQLite under Application Support behind a history/query abstraction. The database is internal, not the compatibility contract. Planned supported surfaces are CSV/JSON export, a Macroscope CLI, and possibly a justified local IPC/API. No network service is enabled by default.

## 10. Time and rate correctness

- Use monotonic time for elapsed intervals and ordering.
- Convert Mach absolute ticks with `mach_timebase_info`; ticks are not nanoseconds.
- Map to wall time only through a documented session anchor when required for display.
- Rate calculations use actual elapsed time, not an assumed cadence.
- Counter resets, wraparound, sleep/wake, and first-sample behavior produce unavailable/gap states rather than spikes.

## 11. Concurrency and publication

- Hardware sampling runs off the main actor.
- Live state is published to the UI at a controlled cadence.
- Collection cadence and UI publication cadence are independent.
- Expensive historical rendering is introduced only after profiling.
- Newest-value buffering is preferred when the UI falls behind; telemetry collection must not create unbounded queues.

## 12. Testing and validation

Required categories as relevant to each gate:

- metric and unit math;
- provider contract and availability;
- deterministic counter-delta fixtures;
- live model publication;
- card density selection;
- continuous resize and clipping checks;
- stable-value layout transitions;
- accessibility labels and keyboard behavior;
- independent hardware comparison;
- build and executable-identity verification;
- observer-effect measurement;
- later: history, graph, range, decimation, persistence, migration, and export tests.

Do not weaken a failing test merely to pass a gate.

## 13. Deferred decisions

Signing, notarization, App Store strategy, remote monitoring, private sensor distribution policy, persistent retention defaults, export schema, and local API design remain deferred until their prerequisites are met.