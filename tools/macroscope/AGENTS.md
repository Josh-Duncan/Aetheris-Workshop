# Macroscope Agent Instructions

This file is the operating contract for every human or coding agent working on Macroscope.

## Orientation and authority

Read in this order:

1. `bootstrap.json`
2. `AGENTS.md`
3. `status.json`
4. `design.md`
5. `LESSONS.md`
6. `README.md`

Authority order:

1. Explicit human instruction
2. `design.md` for product requirements and architecture
3. `status.json` for currently observed implementation and validation state
4. `LESSONS.md` for durable prototype evidence and failure modes
5. `README.md` for concise human orientation and proven commands only

When documents conflict, stop and surface the conflict. Do not silently choose the most convenient interpretation.

## Repository boundary

All authoritative Macroscope project files, source, tests, configuration, fixtures, and development automation live beneath:

```text
Aetheris-Workshop/tools/macroscope/
```

External locations such as `/tmp/macroscope-xcode-build` may contain disposable build output only. They are never authoritative project state. Do not create a second source tree, alternate project, or parallel implementation outside `tools/macroscope/`.

## Reset boundary

The prototype implementation was deliberately retired because build/test success repeatedly diverged from the human-visible application. Do not copy prototype classes into the new implementation merely because they compile or appear to work. Reimplement from `design.md` and preserve applicable lessons from `LESSONS.md`.

Before editing source on a reset branch:

- inspect the branch and complete Git status;
- confirm the working directory is `tools/macroscope/`;
- confirm which files are present after the human-led cleanup;
- update `status.json` with observed state rather than expected state;
- do not assume the reset is complete because this documentation package exists.

## Required implementation sequence

The sequence in `design.md` is a product gate, not a suggestion:

1. deterministic native application scaffold and build identity;
2. reusable, dynamically resizing live-card shell;
3. live CPU;
4. live memory with explicit semantics;
5. live thermal state;
6. GPU only after source semantics are understood;
7. fan RPM and actual temperature only through validated capabilities;
8. disk rebuilt and independently validated;
9. network rebuilt and independently validated;
10. human acceptance of every desired live metric and resize behavior;
11. history subsystem;
12. graphs inside the same cards;
13. graph range controls;
14. persistence and supported external access later.

Do not implement history, charts, graph ranges, SQLite, export, or external APIs before the preceding gates are satisfied.

## Live-state independence

Live telemetry must use a direct path:

```text
provider -> live metric model -> reusable metric card
```

History is a later, separate consumer of provider output. Historical query state, graph range selection, empty history, graph rendering, and persistence must never control provider lifecycle or current-value publication.

## Responsive UI contract

The main window must be freely resizable in width and height.

- The dashboard owns geometry; metric cards do not impose a fixed dashboard size.
- Cards reflow rather than clip.
- Width and height both influence arrangement and information density.
- Additional space reveals useful detail rather than creating empty regions.
- Compact layouts preserve truthful current values and status; scrolling may supplement reflow but cannot substitute for it.
- Numeric fields must remain stable when digits, units, or availability states change.
- All metric cards use reusable components and shared visual tokens.

Validate continuously through resize, not only at a few screenshots.

## Build identity and launch validation

A successful build is not proof that the launched GUI came from that build. Multiple bundles with the same identifier previously existed and Launch Services could foreground a stale process.

Every GUI validation must:

1. terminate old Macroscope processes;
2. clean or use an explicitly selected disposable DerivedData location;
3. build the intended project from `tools/macroscope/`;
4. launch the exact generated `.app` bundle;
5. verify the running executable path;
6. bring that instance to the foreground;
7. observe the required behavior in the actual GUI;
8. record the executable path, build command, and observation in `status.json`.

Never use a stale process or pre-existing bundle as evidence for current source.

## Evidence and acceptance

Validation is layered:

- build proves build only;
- automated tests prove only exercised behavior;
- process launch proves launch only;
- a screenshot proves only the captured instant;
- a current-value badge does not prove history;
- a resizable window does not prove responsive reflow;
- a sensor API returning a number does not prove its meaning or accuracy.

Human-observed GUI behavior is required for claims about live updates, resizing, clipping, information density, and visual stability. Implausible telemetry must be root-caused, not clamped or cosmetically formatted.

## Telemetry rules

- Define each metric's semantics and units before presenting it.
- Represent unsupported or unavailable telemetry as unavailable, never as a real zero.
- Treat counter deltas, elapsed time, aggregation scope, resets, and wraparound as first-class correctness concerns.
- Compare CPU, memory, disk, and network values against independent macOS references under bounded conditions.
- Keep private or undocumented interfaces isolated behind capability boundaries.
- Fan control is out of scope; Macroscope is read-only.
- Minimize observer effect and measure it only after required UI behavior is functioning.

## Documentation and comments

Every source file must state its responsibility. Every public Swift type and member must have `///` documentation. Add reasoning comments for non-obvious contracts, edge cases, units, time conversions, availability behavior, and replacement of a failed prototype approach. Comments must describe current behavior, not implementation-session narration.

Architecture belongs in `design.md`; observed state belongs in `status.json`; durable failure-prevention knowledge belongs in `LESSONS.md`.

## Change discipline

- Make the smallest coherent change that advances the current gate.
- Do not add frameworks, dependencies, services, helper projects, or automation without a requirement.
- Do not self-install toolchains or substitute stacks to bypass a failure.
- Diagnose the layer that failed before changing code or configuration.
- Do not weaken tests to obtain a green result.
- Do not mark unrelated work validated.
- Do not add build/run commands to `README.md` until they have succeeded against the current reset implementation.

## Session completion report

At the end of autonomous work, report:

- local start and finish time with timezone;
- branch and working directory;
- completed work and files changed;
- exact build/test commands and results;
- running executable path for GUI validation;
- human-visible or automated validation actually performed;
- unresolved failures and risks;
- status/README/LESSONS updates;
- agent/model/harness provenance when known.

Completion means repository state, documentation, tests, build evidence, and current GUI evidence agree.