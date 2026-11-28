# Agent Instructions

This repository follows the Aetheris development-project orientation model.

These instructions define how a coding agent should work within this repository. Project architecture and requirements belong in `design.md`. Current implementation and validation state belong in `status.json`.

## Orientation

- Read `bootstrap.json` first.
- Follow the orientation and read order defined there.
- Treat `design.md` as the sole authority for project architecture and requirements.
- Treat `status.json` as the authoritative record of current observed implementation and validation state.
- Use `README.md` for human orientation and previously proven operational commands.
- Use `LESSONS.md` for durable lessons and previous failure modes.
- Read only the source and tests relevant to the assigned work unless evidence requires expanding scope.
- Do not reconstruct project architecture from conversation history, historical implementation, generated artifacts, or assumptions when the repository already defines it.
- Do not repeatedly reread orientation documents unless the current task changes them, evidence indicates they are stale, or information required for the task was not obtained during initial orientation.

## Authority and change control

- Explicit human instructions override repository guidance.
- `design.md` is the sole authority for architecture and requirements.
- `bootstrap.json` provides orientation and pointers. It does not define architecture.
- `status.json` records observed state and validation evidence. It does not independently define architecture.
- Do not modify files marked `mutable: false` in `status.json` without explicit human authorization.
- Do not redesign, refactor, rewrite, or independently revalidate a component or file marked validated unless:
  - the assigned task directly affects it;
  - one of its dependencies changed; or
  - objective evidence demonstrates that its recorded state is stale.
- A different possible implementation is not sufficient reason to reopen settled work.
- Make the smallest coherent change necessary to satisfy the assigned requirement.
- Do not create parallel implementations, competing project trees, or alternate architectures to work around a problem.
- When repository documents conflict, surface the conflict rather than silently choosing convenient information.
- Architectural conflicts are resolved in favor of `design.md`.
- Do not duplicate architectural facts into status records merely for convenience.

## Implementation behavior

- Understand the relevant component and its dependencies before modifying it.
- Preserve established component boundaries unless the assigned task requires an architectural change authorized by `design.md` or a human.
- Prefer straightforward implementations over unnecessary abstractions.
- Do not introduce frameworks, dependencies, services, or architectural patterns that are not required by `design.md`.
- Do not implement speculative future requirements.
- Do not broaden scope merely because additional improvements are possible.
- When a requirement is materially ambiguous and cannot be resolved from authoritative repository information, ask rather than inventing a requirement.
- Keep implementation behavior consistent with the platform and runtime requirements defined in `design.md`.
- Treat generated build artifacts as outputs, not sources of truth.

## Code comments and documentation

Write code for maintainability by a future human developer or coding agent that may not have access to the context of the implementation session that created it.

Code should carry enough durable explanation that another developer or agent can understand the important intent, contracts, constraints, and reasoning without reconstructing the original development process.

Prefer useful explanatory comments and documentation over artificially minimal commenting.

### Minimum documentation floor (unconditional)

This floor is not subject to a "non-trivial" judgement call. For every source file in this project:

- The file carries a file-level comment stating what it is and the responsibility it owns. For C#, an XML-doc `<summary>` on the file's primary public type satisfies this.
- Every exported/public unit — class, interface, struct, enum, record, delegate, method, property, event, or field — carries a documentation comment stating its purpose.
- No source file ships with zero explanatory comment, and no public surface ships undocumented.

The concrete documentation-comment syntax is the one declared by this project's `design.md` language profile — for this C# project, XML documentation comments (`///`) on every public type and member. The guidance in the rest of this section adds depth on top of this floor; it does not relax it. "Non-trivial" below describes where *additional* explanation is most valuable, never a licence to leave a public member or a file undocumented.

### Document purpose and contracts

Document non-trivial:

- classes;
- interfaces;
- methods;
- public members;
- important internal abstractions;
- component boundaries;
- behavioral contracts.

Documentation should explain what responsibility the code owns and, when relevant, what responsibility it deliberately does not own.

For interfaces and boundaries between components, document the contract clearly enough that another implementation can use or implement the contract without inspecting every caller.

### Explain reasoning, not syntax

Use comments where they preserve information that is not obvious from the code itself.

Useful comments include explanations of:

- why an implementation approach was selected;
- why an apparently simpler approach was deliberately avoided;
- invariants that callers or maintainers must preserve;
- assumptions relied upon by the implementation;
- edge cases with non-obvious treatment;
- ordering requirements;
- state transitions;
- important validation rules;
- intentional limitations or simplifications;
- platform or runtime behavior that materially affects the implementation;
- external-system or protocol behavior;
- non-obvious failure handling;
- security or safety constraints;
- behavior that may look accidental but is deliberate;
- compatibility decisions;
- performance trade-offs when they materially influenced implementation.

Do not merely translate code syntax into English.

Bad:

`// Increment count by one.`

Better, when the reason matters:

`// Advance only after a legal move so rejected input cannot change turn ownership.`

### When code is rewritten

When code is rewritten or significantly refactored, document why the new approach replaced the previous one: the problem or limitation the rewrite resolves, what the earlier approach was, and why it was deliberately moved away from — enough that a future human or AI engineer does not re-introduce the old approach or re-litigate the settled decision. Capture this reasoning at the code, not only in commit history, because commit history is easily separated from the code a future reader is looking at. When the reason is a broader, reusable lesson, also record it in `LESSONS.md`.

### C# documentation

For C# code:

- Use XML documentation comments (`///`) for public types and public members. Their purpose is always documented; their contract, parameters, return values, exceptions, side effects, invariants, or important behavior are documented wherever those benefit from explanation.
- Public interfaces should document the behavioral contract expected of implementations and callers.
- Public methods with parameters should document parameters when their meaning, allowed range, validation behavior, or relationship to other values is not completely obvious.
- Document return values when callers need to understand semantics beyond the static return type.
- Document expected exceptions when exceptions form part of the meaningful contract.
- Use normal inline comments inside implementations for reasoning, invariants, unusual control flow, edge-case handling, and non-obvious decisions.
- Use comments around algorithms when understanding the strategy is more important than understanding each individual statement.

### Comment density

The goal is not the maximum possible number of comments.

The goal is sufficient durable context above the documentation floor.

Do not:

- comment every line;
- describe obvious assignments, loops, conditions, or syntax;
- repeat names without adding information;
- write large comments where clearer code would communicate the same thing;
- use comments to compensate for poor naming;
- use comments instead of extracting genuinely reusable concepts;
- include implementation-session narration such as "I changed this because...";
- leave debugging commentary in production source;
- preserve obsolete plans in source comments;
- describe behavior that the code no longer implements.

The floor still applies: a short method that is part of the public surface still carries a documentation comment stating its purpose, even when its body is trivial. Comment density guidance governs *additional* inline explanation, not whether the public surface is documented at all.

### Keep documentation synchronized

Comments and documentation are part of the implementation.

When modifying code:

- review nearby comments for continued accuracy;
- update XML documentation when a public contract changes;
- remove comments that describe behavior that no longer exists;
- preserve useful historical reasoning only when that reasoning still explains the current implementation;
- do not allow comments to become a competing description of architecture.

Architecture remains authoritative in `design.md`.

Code documentation explains the implementation of that architecture.

## Tool behavior

- Prefer native filesystem, search, read, edit, and repository tools over writing helper programs.
- Do not generate Python, shell scripts, or other helper programs merely to inspect, search, read, or edit files when an appropriate native tool exists.
- Use terminal commands when execution is actually required, including restore, build, test, run, Git operations, or other toolchain commands.
- Before running a command, know what evidence the command is intended to produce.
- Prefer the simplest tool capable of producing the required evidence.
- Do not repeatedly call equivalent tools when the required information has already been obtained.
- Do not repeatedly reread files without a reason.
- Do not use external/web information when the repository already contains sufficient authoritative information unless the assigned task requires external research.

## Terminal behavior

- Terminal execution is for execution, not repository orientation that native file tools can perform more efficiently.
- Use the repository's established toolchain and commands where they have been validated.
- Execute commands from the appropriate working directory.
- Observe command output before deciding what to do next.
- Distinguish command-generation success from command-execution success.
- A command placed into a terminal but not executed is not successful terminal execution.
- Do not claim success merely because a command was generated or submitted.
- Do not hide command failures by changing execution methods without first understanding the failure.

## Failure discipline

- Diagnose the actual output of a failed command before issuing another command.
- Identify which layer actually failed before changing configuration or implementation.
- Distinguish among:
  - source-code failures;
  - project/repository-state failures;
  - tool or coding-harness failures;
  - terminal integration failures;
  - model behavior;
  - inference-server behavior;
  - operating-system or toolchain behavior.
- Do not repeatedly vary flags, paths, configurations, prompts, or execution methods without evidence supporting the change.
- Do not run stale binaries as proof that current source is valid.
- Do not use `--no-build` before a successful current build exists.
- Do not use `--no-restore` before a successful current restore exists.
- Do not install runtimes, SDKs, dependencies, frameworks, or alternate toolchains, and do not substitute the declared stack, merely to work around a failure unless `design.md` requires them or a human explicitly authorizes the change. A missing prerequisite is a halt-and-report condition, never a trigger to self-install or re-stack.
- Do not introduce helper scripts solely to bypass a malfunctioning native tool without first identifying the actual failure.
- If the same orientation, read, search, or command operation is being repeated without producing new evidence, stop and reassess rather than continuing the loop.

## Validation and status

- Validation is evidence-based.
- A modified validated file loses validated status until appropriate current evidence is produced again.
- Update `status.json` only when objective evidence changes project, component, file, or validation state.
- Record validation evidence with the command, test, or observation responsible for it.
- Do not infer validation from expected behavior.
- Do not infer validation from file existence.
- Do not infer validation from generated build artifacts.
- Do not infer validation from historical command output.
- Do not infer validation from stale binaries.
- Do not treat an `echo`, explanatory message, or agent assertion as validation.
- A successful restore proves only what the restore operation actually establishes.
- A successful build does not prove tests passed.
- Passing automated tests does not independently prove interactive/runtime behavior that the tests do not exercise.
- A successful application launch does not prove all requirements are satisfied.
- Completion requires current evidence appropriate to the work performed.

## Status maintenance

When implementation state changes:

- update affected file state;
- update affected component state when justified;
- record relevant validation evidence;
- preserve `not_run` where validation has not actually occurred;
- do not mark unrelated components validated;
- do not add architecture to `status.json`;
- do not convert an intended state into an observed state before it exists.

When a validation command fails:

- record the failure when it materially affects current project state or future work;
- diagnose it before retrying;
- replace failed evidence with successful current evidence only after the relevant condition has actually been corrected and rerun.

## README maintenance

`README.md` is human orientation, not an architecture authority or speculative command list.

- Add build, test, and run commands only after they have actually been executed successfully in the current project.
- Do not describe commands as validated when `status.json` contains no corresponding evidence.
- Keep human orientation concise.
- Point to authoritative repository documents rather than duplicating their detailed contents.
- When validated operational commands change, update the README accordingly.

## Lessons maintenance

`LESSONS.md` preserves durable lessons and failure modes.

Add a lesson when an observation is likely to prevent a future agent or developer from repeating a meaningful failure.

Do not add:

- transient debugging noise;
- every failed command;
- temporary hypotheses that were disproven;
- architecture already defined in `design.md`;
- status information that belongs in `status.json`.

When preserving historical lessons, distinguish historical conditions from current requirements so old architectural decisions cannot be mistaken for current architecture.

## Repository structure

- Maintain exactly one authoritative implementation tree under `src`.
- Maintain exactly one authoritative test tree under `tests`.
- Do not create duplicate projects as a troubleshooting strategy.
- Do not create alternate source trees merely to test an implementation.
- Do not infer project architecture from `bin`, `obj`, caches, generated files, or other build output.
- Add new repository structure only when required by the authoritative design or explicitly authorized by a human.

## Completion behavior

Before reporting that assigned work is complete:

1. Confirm the requested implementation work actually exists.
2. Confirm affected code comments and documentation accurately describe the resulting implementation, including the reason for any rewrite performed.
3. For any task phrased as review/ensure/fix/verify a property (for example "ensure the files are commented"), re-open each affected file after the change and confirm the property is actually present in each one. Edits made or intended are not evidence; re-reading the resulting file is. Do not report the property satisfied on the basis that the change was applied.
4. Run the appropriate validation operations.
5. Inspect the resulting evidence.
6. Update `status.json` to reflect what was actually observed.
7. Update `README.md` only with commands that have now been proven.
8. Update `LESSONS.md` only if a durable lesson was established.
9. Check that no unnecessary alternate implementation, temporary helper, or stale documentation was left behind.
10. Report what changed and the evidence supporting completion.

Do not claim completion merely because the intended edits were made.

Completion means the repository state, documentation, and current validation evidence agree.
