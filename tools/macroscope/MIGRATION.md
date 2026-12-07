# Macroscope Status Fan-out

## Purpose and standard

The original committed `status.json` exceeded 70 KB. This optional fan-out follows the Aetheris Coding Project Standard's “Optional status.json fan-out”: the root file is a small index, project-wide state lives in `status/project.json`, authorship and authorization in `status/provenance.json`, and current component state in one file per component under `status/components/`. Historical gate and session evidence remains available in individually indexed files.

The canonical standard and templates are in the local Aetheris reference mirror at `docs/standards/coding-project-standard.md` and `docs/standards/templates/coding-project/`. The fan-out is an optional extension; it does not change observed-state, evidence, `not_run`, or authorship requirements.

## Navigation

- `status.json`: project identity, current phase, aggregate validation, next checkpoint, file-mutability map, explicit relative file pointers, and reconstruction/validation metadata.
- `status/project.json`: repository observation, documentation state, tooling evidence, and prior migration history.
- `status/provenance.json`: original human authorization values and the append-only authorship ledger.
- `status/implementation.json`: component-to-file pointer index.
- `status/components/*.json`: one component record for each justified design/project component. Implemented states are retained as observed; unbuilt components use `not_started` and keep the original implementation value in `implementationState`.
- `status/disposition.json`: prototype disposition and reconciliation history.
- `status/gates/*.json`, `status/sessions/*.json`: historical evidence; read only when relevant.

The root index uses explicit file paths rather than directory-only pointers. Its `files` map keeps the mutability policy discoverable. `mutable: false` restricts agent edits unless explicit human authorization is given; it does not prevent human-authorized changes. `design.md` remains the architecture authority; `AGENTS.md` is the operating contract and `bootstrap.json` is the orientation entry point.

## Lossless reconstruction

`scripts/validate-status-migration.py` reconstructs each original top-level field through JSON pointers recorded in `status.json`. The original `implementation` object is reassembled from the component records. The utility checks JSON syntax and duplicate object keys, all pointers and file reachability, gate/session coverage, component identifiers, user-specific absolute paths, and recursive equality. Object-key order and whitespace are ignored; scalar types, nulls, and array order must match exactly.

From the repository root, recover the original committed source without overwriting the modular index, then run:

```bash
git show 0dc4ae8aacb91ce12eb25578b9dd898fca9e7865:tools/macroscope/status.json > /tmp/macroscope-status-original-0dc4ae8.json
python3 tools/macroscope/scripts/validate-status-migration.py --source /tmp/macroscope-status-original-0dc4ae8.json --source-commit 0dc4ae8aacb91ce12eb25578b9dd898fca9e7865
```

The temporary snapshot is outside tracked project files. The reusable utility is registered in `tool-index.json`.

## Verified result

At `2026-12-06T21:16:45-08:00`, the complete reconstruction comparison passed:

| Measure | Result |
|---|---:|
| Source commit | `0dc4ae8aacb91ce12eb25578b9dd898fca9e7865` |
| Original bytes | 72,686 |
| Original SHA-256 | `faa653a6a7ee0c3c0714ab8d1198ce55ae7b580ee55e2e9a6b46eb33a2780674` |
| Original top-level fields | 36 |
| Reconstructed SHA-256 (canonical JSON) | `ef6836149933ec387705b4444ce2445edc168a85893b7e15e38691ed5b942796` |
| Detail JSON files | 40 |
| Component files | 15 |
| Missing/additional fields | 0 / 0 |
| Changed values/types/nulls/array order | 0 / 0 / 0 / 0 |
| Unresolved mismatches | 0 |

This comparison includes `toolingEvidence`, authorization and repository observations, all gate and session records, the next checkpoint, null-valued evidence, timestamps, and literal sensor identifiers. In particular, the `mergeIntoMain` restriction remains verbatim in `status/provenance.json`.

The root index is 10,138 bytes, about 86% smaller than the original. Exact equality is established by reconstruction and deep comparison, not by JSON parsing or a list of field names.

## Regression scope

This status correction adds documentation, JSON status records, and a Python validation utility only. Macroscope production source and existing tests are not modified. Current indexed-path and regression-test results are recorded in the root index's `migration.regressionValidation`; historical gate results remain agent-reported or human-confirmed exactly as originally recorded.
