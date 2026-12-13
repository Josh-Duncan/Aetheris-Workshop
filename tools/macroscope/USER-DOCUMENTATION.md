# Macroscope User Guide

Macroscope is a standalone native macOS system-monitoring application for Apple Silicon. It shows live system telemetry in a responsive, resizable dashboard.

This is an **experimental** application (Version 0.1.0, Build 1). It is not a released product. Some metrics are experimental and their exact numerical accuracy has not been validated across all Apple Silicon generations.

---

## 1. Overview and Purpose

Macroscope presents current system telemetry first and, where available, synchronized historical trends below each metric. It is designed to be:

- **Trustworthy**: unavailable states are shown as N/A, never as fabricated zeros.
- **Responsive**: the dashboard reflows as you resize the window.
- **Lightweight**: it runs in the menu bar area without dominating system resources.

### What Macroscope Is Not

- It is not a fan controller.
- It does not persist data to disk.
- It does not expose settings panels (Settings functionality is planned but not yet implemented).
- It does not provide CPU/GPU temperature labels for the PMU die sensors (sensor identities are shown as discovered, not mapped).

---

## 2. Dashboard Layout and Navigation

### Structure

The main window contains a single scrollable dashboard arranged in sections:

1. **Title** — "Macroscope" in small monospaced type at the top.
2. **Main telemetry cards** — CPU, Memory, Thermal, and GPU displayed in a row (wide windows) or stacked (narrow windows).
3. **Disk I/O card** — host-wide read/write throughput.
4. **Network I/O card** — host-wide receive/transmit throughput.
5. **Die Temperatures section** — one card per validated PMU tdie sensor, arranged in rows of up to 7 cards.

### Responsive Layout

The window is freely resizable in both width and height. Cards reflow automatically:

| Window Width | Layout |
|---|---|
| >= 780 pt | 4 cards in one row |
| >= 540 pt | 3 cards in a row, GPU below |
| >= 400 pt | 2 rows of 2 cards |
| < 400 pt | All cards stacked vertically |

The minimum window size is 340 x 200 points. Below this, cards become difficult to read.

Temperature sensors display in rows of up to 7 cards. If fewer than 4 sensors are found, they display in a single row. If none are found, a single "No sensors" card is shown.

### About Window

Choose **Macroscope > About Macroscope** from the menu to see the application name, version, build number, development gate, and release classification.

---

## 3. CPU Measurements

**Card title:** CPU  
**Unit:** %  
**Accent color:** Cyan

Shows the aggregate host CPU utilization as a percentage. This is the percentage of total CPU time across all logical processors that was non-idle during the sampling interval.

### How It Works

- **Source:** `host_processor_info` with `PROCESSOR_CPU_LOAD_INFO` from the Mach kernel.
- **Sampling interval:** 500 milliseconds.
- **First sample:** unavailable (a baseline is required).
- **Counter resets:** detected and reported as unavailable rather than spiking.

### Secondary Detail

The card displays "aggregate host" beneath the value to indicate this is a whole-system measurement, not per-core.

### Historical Graph

When available, a graph below the value shows CPU utilization over the last five minutes. The Y-axis is fixed at 0–100%.

---

## 4. Memory Measurements

**Card title:** Memory  
**Unit:** %  
**Accent color:** Purple

Shows physical memory utilization as a percentage, with used and total memory displayed as a secondary detail in decimal gigabytes (GB, where 1 GB = 10⁹ bytes).

### How It Works

- **Source:** `host_statistics64(HOST_VM_INFO64)` for active and wired page counts; `sysctl hw.memsize` for total physical memory; `sysctl hw.pagesize` for page size.
- **Used memory formula:** `(active + wired) × page_size`
  - **Active pages** are currently being touched by the CPU.
  - **Wired pages** are locked in physical memory and cannot be paged out.
  - Compressed pages are intentionally excluded because they overlap with active/wired and would cause double counting.
- **Sampling interval:** 500 milliseconds.
- **First sample:** unavailable (baseline required).

### Important Distinction

The displayed "Memory Used" value is **not equivalent** to Activity Monitor's "Memory Used." Activity Monitor reports a different calculation that includes compressed memory separately. Macroscope shows `(active + wired) × page_size` as a clear "memory in use" measure.

### Secondary Detail

The card displays a line such as "12.8 GB / 24.0 GB" showing used memory over total physical memory.

### Historical Graph

When available, a graph below the value shows memory utilization over the last five minutes. The Y-axis is fixed at 0–100%.

---

## 5. Apple Thermal State

**Card title:** Thermal  
**Unit:** (none — categorical)  
**Accent color:** Changes with severity (green / yellow / orange / red)

Shows the macOS system thermal state as a categorical label. This is **not a temperature measurement**.

### Thermal State Values

| State | Color | Meaning |
|---|---|---|
| Nominal | Green | Temperature is within normal operating range |
| Fair | Yellow | Temperature is slightly elevated; system is managing heat |
| Serious | Orange | Temperature is high; system is taking aggressive thermal management actions |
| Critical | Red | Temperature is critically high; significant performance impact expected |
| N/A | Gray | State is unavailable (very rare) |

### How It Works

- **Source:** `ProcessInfo.processInfo.thermalState`, observed via `thermalStateDidChangeNotification`.
- **Updates:** The state updates immediately when macOS sends a thermal state change notification — there is no fixed polling interval.
- **First sample:** the initial state is read immediately at app launch.

### Historical Graph

When available, a thermal history graph shows two lines:

- **Average** (solid line) — the average of all valid PMU tdie sensor temperatures at each sample point.
- **Hottest** (dashed line) — the highest single sensor temperature at each sample point.

When thermal state coloring is enabled, segments of the line are colored according to the thermal state that was active at that time (green = Nominal, yellow = Fair, orange = Serious, red = Critical). A legend is displayed when state coloring is active.

---

## 6. PMU Die-Temperature Measurements

**Card title format:** PMU tdie1, PMU tdie2, … PMU tdie14  
**Unit:** °C  
**Accent color:** Green

Shows live die-temperature readings from validated PMU thermal sensors. Up to 14 sensors may be displayed depending on the hardware.

### What These Sensors Are

These are raw die-temperature sensors discovered on Apple Silicon via the IOHID event system. They are identified by their literal sensor names (PMU tdie1 through PMU tdie14). The sensors are read at 1-second intervals.

### What These Sensors Are Not

- **They are not labeled as CPU or GPU temperatures.** The specific hardware association of each sensor (which CPU cluster or GPU zone it corresponds to) has not been established. Do not assume tdie1 is the CPU and tdie2 is the GPU.
- **They are not the same as macOS thermal state.** Thermal state is a categorical system condition; these are raw temperature readings in degrees Celsius.

### Sensor Exclusions

The following sensor types are intentionally excluded:
- **PMU tcal** — a calibration reference, not a temperature sensor.
- **PMU tdev1–tdev8** — return invalid/garbage values (~−9200 °C) and are excluded.

### How It Works

- **Source:** IOHID event system (`IOHIDEventSystemClientCreate` → `IOHIDServiceClientCopyEvent` → `IOHIDEventGetFloatValue`).
- **Validation:** readings must be finite and between −50 °C and 150 °C to be considered valid.
- **Sampling interval:** 1 second.
- **Unavailable sensors** show N/A with a gray value. Previously discovered sensors that disappear are retained in the display as N/A.

---

## 7. Experimental GPU Metrics

**Card title:** GPU — Experimental  
**Unit:** %  
**Accent color:** Orange

Shows GPU utilization readings from an undocumented macOS interface. The "Experimental" label in the title indicates that these values are discovery evidence, not authoritative measurements.

### Three Utilization Fields

| Field | Description |
|---|---|
| **Device** | Overall GPU engine utilization |
| **Renderer** | Renderer engine utilization |
| **Tiler** | Tiler engine utilization (separate from Device and Renderer) |

The primary card value shows the Device utilization percentage. The secondary detail line shows all three values when available, for example:

```
Device 23%  Renderer 23%  Tiler 8%
```

### How It Works

- **Source:** Read-only IORegistry inspection of the `AGXAccelerator` service's `PerformanceStatistics` dictionary, accessed via a subprocess call to `/usr/sbin/ioreg`.
- **Sampling interval:** 500 milliseconds.
- **First sample:** unavailable (the IORegistry service must be discovered first).
- **Unavailable:** shows N/A when the IORegistry service is not found.

### Important Caveats

- **These percentages are not calibrated.** The exact scale, semantics, and aggregation of these values are undocumented by Apple. On M5 Pro, Device and Renderer utilization have been observed to be equal; Tiler measures a separate engine.
- **GPU idle is never truly zero.** On machines with built-in displays, Device/Renderer/Tiler fluctuate (0–40% on M5 Pro at idle) due to display compositing. A small change from a high idle baseline may be noise.
- **M4 Pro compatibility is unverified.** The implementation was tested on M5 Pro. Behavior on other Apple Silicon generations may differ.
- **A GPU workload is required to see meaningful changes.** Under normal desktop use, values may appear flat.

### Historical Graph

When available, the graph shows three toggleable series: Device, Renderer, and Tiler. Each uses a distinct color from the palette. The Y-axis is fixed at 0–100%.

---

## 8. Disk Read/Write Throughput

**Card title:** Disk I/O  
**Unit:** (none — auto-scaled)  
**Accent color:** Orange

Shows host-wide physical disk I/O throughput as a total (Read + Write), with separate Read and Write rates shown as secondary detail.

### Primary Value

The large displayed number is the **total throughput**: Read rate + Write rate, calculated from unrounded numeric values and formatted only after the sum. This avoids rounding errors that would occur if each rate were rounded separately before summing.

### Secondary Detail

The card shows two lines beneath the primary value:
```
Read: 102.4 KB/s
Write: 4.1 KB/s
```

### Units

Decimal SI units are used throughout:
- B/s (bytes per second)
- KB/s (1,000 bytes per second)
- MB/s (1,000,000 bytes per second)
- GB/s (1,000,000,000 bytes per second)

### How It Works

- **Source:** Cumulative physical disk I/O counters from `IOBlockStorageDriver.Statistics` in the IORegistry, accessed via `/usr/sbin/ioreg`.
- **Counters:** Bytes (Read), Bytes (Write), Operations (Read), Operations (Write), and timing/error/retry counters.
- **Filtering:** Devices with zero cumulative activity (disk images, inactive USB card readers) are excluded.
- **Aggregation:** All eligible physical devices are summed for a host-wide total.
- **Sampling interval:** 1 second.
- **Counter resets:** detected and reported as unavailable.

### Historical Graph

When available, the graph shows two series: Read and Write throughput. The Y-axis auto-scales based on the measured values.

---

## 9. Network Receive/Transmit Throughput

**Card title:** Network I/O  
**Unit:** (none — auto-scaled)  
**Accent color:** Blue

Shows host-wide network throughput as a total (Receive + Transmit), with separate Receive and Transmit rates shown as secondary detail.

### Primary Value

The large displayed number is the **total throughput**: Receive rate + Transmit rate, calculated from unrounded numeric values and formatted only after the sum.

### Secondary Detail

The card shows two lines beneath the primary value:
```
Recv: 1.2 MB/s
Xmit: 340 KB/s
```

### Units

Decimal SI units are used throughout (same as Disk I/O).

### Interface Aggregation

Only eligible physical interfaces contribute to the total:
- **Included:** `en*` interfaces (Ethernet and Wi-Fi) that are operational.
- **Excluded:**
  - `lo0` (loopback — local traffic only)
  - `utun*` (VPN tunnels — traffic also appears on underlying physical interfaces)
  - `awdl0` (AWDL — double-counts Wi-Fi traffic on en0)
  - `bridge*` (bridge — member interfaces counted separately)
  - `anpi*`, `nan0`, `llw0` (virtual/USB-only interfaces)
  - `ap1` (access point mode)
  - `gif*`, `stf0` (tunnel interfaces)

### How It Works

- **Source:** `netstat -nib` subprocess output. The `-n` flag suppresses reverse DNS lookups, making each invocation ~8 ms instead of ~5 seconds.
- **Counters:** Cumulative `Ibytes` (receive) and `Obytes` (transmit) per interface.
- **Interface discovery:** `getifaddrs()` is used for interface names and flags; `netstat -nib` provides the byte counters.
- **Sampling interval:** 1 second.
- **Counter resets:** detected and reported as unavailable.

### Known Limitations

- Exact numerical agreement with Activity Monitor has not been established; sampling windows and counter scopes may differ.
- On systems where `en0` is inactive and `awdl0` is the primary wireless interface, traffic on `awdl0` is excluded and may be missed.
- 64-bit counters make wraparound extremely unlikely in practice.

### Historical Graph

When available, the graph shows two series: Receive and Transmit throughput. The Y-axis auto-scales based on the measured values.

---

## 10. Historical Graph Behavior

All metric cards (except individual temperature sensors) display a historical graph below the current value when telemetry is available.

### Architecture

- **Axes:** Provided by Swift Charts.
- **Line segments:** Drawn by a SwiftUI Canvas overlay on top of the Chart.
- **Data source:** Bounded in-memory ring buffers, shared between live ingestion and graph display.
- **Live values are independent of history.** The current-value badge updates regardless of graph state, selected range, or retained samples.

### Missing Data

Unavailable samples create gaps in the graph line rather than dropping to zero. A break in the line means "no data was available at this point," not "the value was zero."

### Graph Height and Density

The graph adapts its visual density to the available rendering height:
- **Expanded (>= 120 pt):** Full axes, labels, and legend (when multiple series are present).
- **Compact (>= 60 pt):** Fewer axis ticks, no legend.
- **Minimal (< 60 pt):** Sparkline only, no axes or legend.

The default rendering height is 80 points (compact mode).

### Thermal Graph Legend

When thermal state coloring is enabled, a legend appears below the graph showing:
- **Average —** (solid line) and **Hottest - -** (dashed line)
- Color swatches for Nominal (green), Fair (yellow), Serious (orange), and Critical (red)

---

## 11. Avg versus HiRes Controls

Each graph tile (Memory, GPU, Disk I/O, Network I/O, and Thermal) includes a small toggle button in its bottom-right corner:

| Mode | Label | Behavior |
|---|---|---|
| **Avg** | Averaged | Groups samples into 7.5-second time buckets and renders the mean value per bucket. Produces a smoother curve with approximately 40 points across the five-minute window. |
| **HiRes** | High Resolution | Renders every sampled data point without smoothing. Shows the raw measurement cadence. |

### When to Use Each Mode

- **Avg** is useful for spotting trends and patterns across the full five-minute window, especially when the metric fluctuates rapidly.
- **HiRes** is useful for seeing exact sample values and timing, such as verifying that a specific event produced an expected spike.

### Note on Avg Mode

Averaging uses epoch-aligned 7.5-second buckets. The leading partial bucket (the current incomplete bucket) is retained as boundary context so that the most recent data is not delayed. Historical shape stability has been validated: adding new samples does not alter the values of previously rendered buckets.

---

## 12. Five-Minute Default History Duration

The historical graph and the in-memory retention buffer both default to a **five-minute** window. This means:

- The graph always shows the most recent five minutes of data.
- Samples older than five minutes (plus a small boundary buffer) are automatically evicted from memory.
- The same five-minute duration is used for both display and retention; there is no separate setting for each.

### Why Five Minutes

Five minutes provides enough history to observe trends (e.g., a process ramping up CPU usage) while keeping memory usage bounded. The ring buffer capacity is computed from the duration and the metric's sampling interval, with a maximum safety cap.

### Future Settings

A numeric duration setting is planned for a future release. It would allow users to configure both the graph display duration and the retention depth. Neither a Settings interface nor historical persistence is currently implemented.

### Startup Behavior

When Macroscope first starts, the graph areas show unsampled time honestly — no data points are displayed until the first sample is collected. CPU and Memory show unavailable for the first ~500 ms; Disk and Network show unavailable for the first ~1 s (each requires a baseline sample before a rate can be computed).

---

## 13. Current Experimental Limitations

### GPU Metrics
- Source is undocumented (IORegistry `PerformanceStatistics` on `AGXAccelerator`).
- Exact percentage calibration is unverified.
- M4 Pro compatibility is unverified.
- GPU idle fluctuates due to display compositing; zero readings do not mean the GPU is absent.

### PMU Die Temperatures
- Sensor identities are literal labels (PMU tdie1–tdie14). No CPU/GPU mapping has been established.
- The "Show Individual Die Temperatures" setting is planned (Off by default) but not yet implemented.

### Fan RPM
- No trustworthy unprivileged reading has been established on Apple Silicon.
- Fan control is out of scope.

### Actual Temperatures (beyond PMU tdie)
- AppleSMC temperature keys are blocked for ordinary user processes on Generation 4 AppleSMC (M5 Pro and likely other recent hardware).
- The IOHID event system is the only directly accessible thermal sensor path for die temperatures.
- Battery temperature is readable but not displayed in the current UI.

### Numerical Calibration
- CPU and Memory values have been observed to be plausible against Activity Monitor but have not been rigorously calibrated under all conditions.
- Disk and Network values have not been established against independently synchronized physical references.

### Performance
- Initial monitoring overhead observations placed Macroscope at approximately 1.8–1.9% CPU and 96–98 MB RSS at steady state.
- Long-duration Release builds have shown RSS growth over extended periods (up to ~430 MB after ~70 minutes). This requires further investigation.
- Collection latency averages ~327 ms, dominated by the IOHID temperature subprocess (~223 ms) and GPU ioreg subprocess (~103–120 ms).

### Hardware Compatibility
- Development and validation have been performed on M5 Pro (macOS 27.0.1).
- M4 Pro initial validation has passed; extended observation is in progress.
- M1 external validation is pending.

---

## 14. Troubleshooting and Known Issues

### Cards Show N/A

- **CPU/Memory:** The first sample is always unavailable while a baseline is collected. Wait ~500 ms after launch.
- **GPU:** The IORegistry service may not be present on all hardware. If the GPU card shows N/A, the hardware may not expose the expected IORegistry keys.
- **Temperature sensors:** If no sensors are found, the hardware may not expose PMU tdie sensors via the IOHID event system. This is unexpected on M5 Pro but may occur on other generations.
- **Disk/Network:** The first sample requires a baseline. Wait ~1 second after launch.

### Graphs Not Updating

- Graphs update only when new samples are ingested. If a metric's live value is stable (e.g., CPU at a constant load), the graph may appear flat.
- Switch to **HiRes** mode to see individual sample points.
- For the thermal graph, ensure temperature sensors are reporting. If sensors are unavailable, the thermal graph has no data to render.

### Window Looks Clipped or Cards Are Inaccessible

- Ensure the window is at least 340 x 200 points.
- The dashboard is designed to reflow, not scroll, at normal sizes. If content exceeds the window height, scrolling is available.
- The title and first cards are always accessible at the top of the scrollable area.

### Values Seem Unusually High or Low

- Compare against Activity Monitor for CPU, Memory, Disk, and Network. Small differences are expected due to different sampling windows and counter scopes.
- GPU values are experimental and may not match Activity Monitor's GPU graph (which uses an internal, undocumented API).
- Memory values use `(active + wired) × page_size`, which is a different calculation than Activity Monitor's "Memory Used."

### High RSS or CPU After Extended Runtime

- Long-duration Release builds have shown RSS growth over tens of minutes. This is under investigation.
- If RSS or CPU appears unusually high, try restarting the application.
- Debug builds have higher resource usage than Release builds.

### No Network Activity Shown

- Ensure you have an active `en*` interface. If all eligible interfaces are inactive, the card shows N/A.
- VPN traffic may not appear if it is routed through `utun*` interfaces (which are excluded to avoid double-counting).

### Known Issues

1. **Extreme narrow layouts** (below 400 pt) with many temperature sensors are deferred and may not reflow optimally.
2. **Graph data allocations** have been observed to grow over extended runtime in Release builds. This is under investigation.
3. **Counter wraparound** is not explicitly handled for Disk and Network. With 64-bit counters, this is extremely unlikely in practice.
4. **Thermal graph state coloring** requires thermal state samples to be retained; if the visible window prunes all thermal samples, the graph falls back to the last valid state before the window.

---

## Appendix: Quick Reference

| Metric | Unit | Sampling | Source | Experimental? |
|---|---|---|---|---|
| CPU | % | 500 ms | Mach `host_processor_info` | No |
| Memory | % | 500 ms | Mach `host_statistics64` | No |
| Thermal State | Categorical | Event-driven | `ProcessInfo.thermalState` | No |
| GPU Device/Renderer/Tiler | % | 500 ms | IORegistry `AGXAccelerator` | Yes |
| PMU Die Temperatures | °C | 1 s | IOHID event system | Yes |
| Disk I/O | B/s (auto-scaled) | 1 s | IORegistry `IOBlockStorageDriver` | No |
| Network I/O | B/s (auto-scaled) | 1 s | `netstat -nib` | No |