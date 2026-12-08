# Macroscope Agent Instructions

This file is the operating contract for every human or coding agent working on Macroscope.

## Orientation and authority

Read in this order:
1. `bootstrap.json`
2. `code-index.json` — navigation index for source and test components
3. `tool-index.json` — index of proven developer utilities
4. `AGENTS.md`
5. `status.json`
6. `design.md`
7. `LESSONS.md`
8. `README.md`

Authority order:
- Explicit human instruction
- `design.md` for product requirements and architecture
- `status.json` for currently observed implementation and validation state
- `LESSONS.md` for durable prototype evidence and failure modes
- `README.md` for concise human orientation and proven commands only

When documents conflict, stop and surface the conflict. Do not silently choose the most convenient interpretation.

### Modular status navigation

`status.json` is the lightweight index. Follow its explicit relative file pointers to the project, provenance, component, gate, and session records relevant to the task. Routine orientation does not require loading every historical gate or session file. Do not treat a directory pointer as a complete record.

The index's `files` map uses `mutable: false` to restrict agent edits unless explicit human authorization is given; it is not a permanent ban on human-authorized changes. `design.md` remains the architecture authority, while `AGENTS.md` is the operating contract and `bootstrap.json` is the orientation entry point.

## Repository boundary

All authoritative Macroscope project files, source, tests, configuration, fixtures, and development automation live beneath `Aetheris-Workshop/tools/macroscope/`.

External locations such as `/tmp/macroscope-xcode-build` may contain disposable build output only. They are never authoritative project state. Do not create a second source tree, alternate project, or parallel implementation outside `tools/macroscope/`.

## Reset boundary

The prototype implementation was deliberately retired because build/test success repeatedly diverged from the human-visible application. Do not copy prototype classes into the new implementation merely because they compile or appear to work. Reimplement from `design.md` and preserve applicable lessons from `LESSONS.md`.

Before editing source on a reset branch:
- Inspect the branch and complete Git status.
- Confirm the working directory is `tools/macroscope/`.
- Confirm which files are present after the human-led cleanup.
- Update `status.json` with observed state rather than expected state.
- Do not assume the reset is complete because this documentation package exists.

## Required implementation sequence

The authoritative gate definitions and ordering live **only** in `design.md`, section 9. Do not maintain a second enumerated gate sequence here.

Before implementing a gate, read that section and the observed current state in `status.json`. Complete the current gate's evidence and human acceptance requirements before advancing. Gate 1 combines the reusable live-card component and live CPU; Gate 2 reuses the same component for Memory. History, graphs, graph ranges, persistence, and external interfaces remain deferred until their prerequisites are met.

## Live-state independence

Live telemetry must use a direct path: provider → live metric model → reusable metric card.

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
- Terminate old Macroscope processes safely.
- Clean or use an explicitly selected disposable DerivedData location.
- Build the intended project from `tools/macroscope/`.
- Launch the exact generated `.app` bundle.
- Verify the running executable path **without leaving a debugger attached**.
- Bring that instance to the foreground.
- Observe the required behavior in the actual GUI.
- Record the executable path, build command, and observation in `status.json`.

Never use a stale process or pre-existing bundle as evidence for current source. Routine identity checks must not attach LLDB or leave `debugserver` running.

## Evidence and acceptance

Validation is layered:
- Build proves build only.
- Automated tests prove only exercised behavior.
- Process launch proves launch only.
- A screenshot proves only the captured instant.
- A current-value badge does not prove history.
- A resizable window does not prove responsive reflow.
- A sensor API returning a number does not prove its meaning or accuracy.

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
- Do not add build/run commands to `README.md` until they have succeeded against the current implementation.

## Index maintenance

Future agents **must**:
- Read `bootstrap.json` first, then `code-index.json` before searching source files.
- Read `tool-index.json` before creating any new utility or script.
- Reuse proven tooling from `tool-index.json` rather than reinventing it.
- Update `code-index.json` when source or test files move, are renamed, or are removed.
- Update `tool-index.json` when tools are created, renamed, or deprecated.
- Validate indexed paths using `./scripts/validate-paths.sh` before reporting completion.

### Versioning and build identification (permanent requirement)

Every Macroscope development gate must produce a formally versioned, identifiable build. The following rules apply to **all future gates**:

1. **Inspect** the current `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist` and the Xcode project before any build.
2. **Preserve** the marketing version unless a version change is explicitly authorized by human instruction.
3. **Increment** the build number (`CFBundleVersion` / `CURRENT_PROJECT_VERSION`) for each new distributable build. Do **not** increment for local debug builds that are not intended for distribution.
4. **Update** the `developmentGate` constant in `ApplicationMetadata.swift` when a new gate is human-accepted.
5. **Update** the `releaseClassification` constant in `ApplicationMetadata.swift` only when explicitly authorized (Experimental → Beta → Release Candidate → Stable).
6. **Keep** the About window synchronized with bundle metadata — no duplicated version constants anywhere in the codebase.
7. **Verify** the version and build in the actual compiled application using `defaults read` on the built `.app/Contents/Info.plist`.
8. **Record** the resulting version, build, gate, and validation evidence in modular status records.

Versioning policy:
- **Marketing version** (`CFBundleShortVersionString`): represents the application release version. Does not change for every gate.
- **Build number** (`CFBundleVersion` / `CURRENT_PROJECT_VERSION`): identifies a specific distributable build. Must increase for each new distributable build.
- **Development gate** (`ApplicationMetadata.developmentGate`): identifies the validated implementation milestone. Updated when a new gate is human-accepted.
- **Release classification** (`ApplicationMetadata.releaseClassification`): identifies Experimental, Beta, Release Candidate, or Stable status.

Never embed the gate identifier in `CFBundleVersion`. Keep bundle metadata and development-milestone tracking separate.

Do not create competing authority documents. `design.md` remains the sole architecture authority. `status.json` remains observed state/evidence only.

## Known tool failures and recovery

Before complex file operations or creating helper scripts, consult `tool-index.json` and `LESSONS.md`. Reuse an existing validated tool if it can do the job. Do not rediscover a documented failure in each new agent chat.

### Known issue: shell heredocs

Multiline shell heredocs have repeatedly failed in the current Cline/Kat execution environment. **Do not use heredocs as the default file-creation method.** A heredoc may be reconsidered only after identifying and verifying a changed failure condition.

Instead:
1. Check `tool-index.json` for an existing project-local file-writing or editing utility.
2. Use a validated editor or file-writing tool appropriate to the current tool schema.
3. Verify the resulting file exists, read it back, and validate its syntax/content before relying on it.
4. If no suitable tool exists, create and validate one reusable solution only when justified; document and index it rather than accumulating one-off workarounds.

### General recovery rule

- After **two failures for the same reason**, stop repeating the method.
- Inspect the exact error, actual tool schema, existing utilities, and documented lessons.
- Change approach only when the alternative is supported by evidence.
- Never send serialized JSON or array syntax as literal shell commands. For Cline's `run_commands`, a previously verified schema used `{"commands":["pwd"]}`; inspect the active schema rather than assuming it is unchanged.
- Do not infer that a command succeeded merely because a tool returned without an error. Read back generated files and verify outputs.
- Record durable new failure modes in `LESSONS.md`, and register validated reusable utilities in `tool-index.json`.

## Session completion report

At the end of autonomous work, report:
- Local start and finish time with timezone.
- Branch and working directory.
- Completed work and files changed.
- Exact build/test commands and results.
- Running executable path for GUI validation.
- Human-visible or automated validation actually performed.
- Unresolved failures and risks.
- Status/README/LESSONS updates.
- Agent/model/harness provenance when known.

Completion means repository state, documentation, tests, build evidence, and current GUI evidence agree.
