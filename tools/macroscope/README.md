# Macroscope

Standalone native macOS 27+ monitoring application in `Aetheris-Workshop/tools/macroscope/`, branch `macroscope`.

## Current state

Gate 0 native app is human-accepted. Gate 1 reusable `LiveMetricCard` and live CPU are implemented. Root cause of `N/A` persistence (`@State` on `ObservableObject`) has been fixed by changing to `@StateObject`. `N/A%` formatting corrected to `N/A` (unit hidden when unavailable). All 17 tests pass. Native build succeeds. **Human acceptance remains pending** — Josh must verify CPU transitions from `N/A` to a real percentage without interaction and that the card remains readable on resize. See `status.json` for evidence.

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

## Next

Human acceptance: confirm CPU transitions from `N/A` to a measured percentage automatically, remains live, and card resizes cleanly. Then add Memory in Gate 2. No graphs/history yet.
