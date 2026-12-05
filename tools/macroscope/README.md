# Macroscope

Standalone native macOS 27+ monitoring application in `Aetheris-Workshop/tools/macroscope/`, branch `macroscope`.

## Current state

Gate 0 native app is human-accepted. Gate 1 reusable `LiveMetricCard` and live CPU are implemented. Root cause of `N/A` persistence (`@State` on `ObservableObject`) has been fixed by changing to `@StateObject`. `N/A%` formatting corrected to `N/A` (unit hidden when unavailable). All 17 tests pass. Native build succeeds. **Human acceptance remains pending** — Josh must verify CPU transitions from `N/A` to a real percentage without interaction and that the card remains readable on resize. See `status.json` for evidence.

## Orientation

Read `bootstrap.json`, then follow its read order. `design.md` owns architecture; `AGENTS.md` agent behavior; `status.json` observed state; `LESSONS.md` durable lessons.

## Proven commands (agent-reported for Gate 1)

From this project root:

```sh
swift build
swift test
xcodebuild build -project Macroscope.xcodeproj -scheme Macroscope -configuration Debug -destination 'platform=macOS' -derivedDataPath /tmp/macroscope-xcode-build
```

Agent-reported native app path: `/tmp/macroscope-xcode-build/Build/Products/Debug/Macroscope.app`. Always terminate stale Macroscope processes and verify the running executable path before GUI acceptance.

## Next

Human acceptance: confirm CPU transitions from `N/A` to a measured percentage automatically, remains live, and card resizes cleanly. Then add Memory in Gate 2. No graphs/history yet.
