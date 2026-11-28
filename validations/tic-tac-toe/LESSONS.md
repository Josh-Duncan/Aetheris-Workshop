# Lessons Learned

These are durable lessons from previous attempts to build and validate the Tic-Tac-Toe harness fixture.

## Repository authority

- `design.md` is the sole authority for project architecture and requirements.
- `bootstrap.json` is an orientation mechanism and pointer map. It must not independently define architecture.
- `status.json` records observed project, component, file, and validation state. It must not duplicate the architecture defined by `design.md`.
- `AGENTS.md` defines agent behavior.
- `README.md` provides human orientation and contains only commands that have actually been proven.
- `LESSONS.md` preserves durable lessons and previous failure modes.

## Documentation changes

- A decision made in conversation is not repository state.
- Architectural changes are not complete until the persisted repository has been updated and reread.
- Update `design.md` first when architecture changes.
- Reconcile derivative documentation after changing architecture.
- Do not duplicate architectural facts such as target framework or supported platforms throughout status records.
- Never claim that documentation was updated or synchronized without verifying the persisted files.

## Project structure

- A previous implementation successfully compiled while targeting the wrong .NET framework. Successful compilation does not establish architectural correctness.
- The required framework and architecture must always come from the current `design.md`, not from historical implementations or previous documentation.
- Multiple competing source and project trees were previously created. This damaged agent orientation and caused work to alternate between incompatible projects.
- Maintain exactly one authoritative source tree and one authoritative test tree.
- Generated `bin` and `obj` content is build output and evidence, not source of truth.

## Agent orientation

- Agents should orient from the repository rather than reconstructing project architecture from conversation history.
- Validated components and files should not be relitigated unless the current task affects them, a dependency changed, or objective evidence demonstrates that recorded state is stale.
- Conflicting documentation should be surfaced rather than silently reconciled.
- When architectural information conflicts, `design.md` is authoritative.

## Agent tool use

- Local coding models can use native agent tools but may substitute unnecessary scripts, shell commands, or repeated tool calls when orientation is weak.
- Prefer native read, search, edit, and filesystem tools for repository operations when available.
- Terminal execution should be purposeful and produce useful evidence.
- Repeated orientation or tool calls without new evidence should be treated as a harness or model reliability problem and diagnosed rather than allowed to continue indefinitely.

## Failure handling

- Diagnose the actual output of a failed operation before trying another approach.
- Do not repeatedly execute equivalent operations with different flags, configurations, or paths without evidence supporting the change.
- Distinguish repository-state problems, model behavior, harness behavior, and inference-server behavior.
- Do not execute stale binaries after current source fails compilation and present the result as current validation.
- Do not assume GNU-specific command behavior on macOS.

## Declared stack is not negotiable to dodge a failure

- The declared stack in `design.md` (here: C#, .NET 11, `net11.0`) is fixed. When a restore, build, test, or run fails, the correct response is to diagnose the failing layer and fix it within the declared stack — not to install a different runtime/SDK, pull in alternate frameworks, or rewrite the project in another language.
- Substituting the stack to get past a blocker produces an artifact that no longer validates the thing the fixture exists to validate. A missing prerequisite is a halt-and-report condition requiring human authorization, never a licence to self-install or re-stack.
- This generalizes the earlier wrong-framework lesson: compiling or passing under a substituted stack is not evidence that the declared stack works.

## Documentation floor is unconditional

- Documentation is not optional "if non-trivial." The floor is: every source file carries a file-level comment, and every public type and member carries a documentation comment (for this C# project, XML `///` per the `design.md` language profile). "Non-trivial" guidance describes where *additional* depth is most valuable; it never licenses leaving a public member or a file undocumented.
- Weak models tend to document only the obviously complex members and skip the simple ones, leaving a patchy public surface. The floor exists specifically to remove that judgement call.

## Verify a documentation/review task against the actual files, not the edits

- For any task phrased as "ensure/review/fix/verify" a property (such as "make sure every file is commented"), making the edits is not the same as the property being present. Reporting success because the edits were applied is a fidelity failure.
- Re-open each affected file after the change and confirm the property is actually present in the persisted file before reporting completion. This is the documented completion-behavior requirement, not an optional extra.
