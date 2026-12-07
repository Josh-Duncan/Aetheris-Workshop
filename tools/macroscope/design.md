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

### Gate 11 — Graphs

Add historical representations inside existing cards. Graph rendering adapts to card geometry and preserves truthful gaps and availability states.

### Gate 12 — Time ranges

Initial ranges: 1m, 5m, 15m, 30m, 1h; default 5m unless later evidence changes it. Range selection affects historical visualization only. Startup domains show unsampled time honestly.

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