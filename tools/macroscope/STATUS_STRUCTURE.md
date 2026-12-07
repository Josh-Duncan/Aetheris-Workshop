# Macroscope Status Quick Reference

`status.json` is the lightweight entry point. Follow its explicit relative file paths; read only the relevant project/component state during routine work and consult historical evidence as needed.

```text
tools/macroscope/
├── status.json                    # Index, aggregate validation, file policy, pointers
└── status/
    ├── project.json               # Project-wide observations and tooling evidence
    ├── provenance.json            # Human authorization and authorship ledger
    ├── implementation.json        # Component pointer index
    ├── disposition.json           # Prototype disposition and reconciliation history
    ├── components/                # One observed-state record per component
    ├── gates/                     # Historical gate evidence, individually indexed
    └── sessions/                  # Historical session records, individually indexed
```

## Reading sequence

1. Read `bootstrap.json` and follow its orientation order.
2. Read `status.json`.
3. Follow its component, project, or provenance pointers relevant to the task.
4. Open a specific gate or session file only when its historical evidence is needed.

Current component files are under `status/components/`: native app, responsive dashboard, CPU, memory, thermal state, GPU, fan RPM, temperature sensors, disk, network, history, graphs, graph ranges, persistence, and external access. Unbuilt components have `state: "not_started"` and preserve their original status in `implementationState`.

The root `files` map remains the discoverable mutability map. `mutable: false` is an agent-edit restriction unless explicit human authorization is given, not a permanent ban on human-authorized edits. Architecture remains in `design.md`.

## Exact migration validation

Recover the committed flat source outside the project, then run the registered validator from the repository root:

```bash
git show 0dc4ae8aacb91ce12eb25578b9dd898fca9e7865:tools/macroscope/status.json > /tmp/macroscope-status-original-0dc4ae8.json
python3 tools/macroscope/scripts/validate-status-migration.py --source /tmp/macroscope-status-original-0dc4ae8.json --source-commit 0dc4ae8aacb91ce12eb25578b9dd898fca9e7865
```

The validator performs recursive reconstruction and equality checks, validates all status JSON and pointers, and reports exact mismatch paths. It is registered in `tool-index.json`. See [MIGRATION.md](./MIGRATION.md) for the canonical standard and verified comparison report.
