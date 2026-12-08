# Macroscope 0.1.0 Gate 6B Documentation Update

Copy the files in this package to the matching repository paths under `tools/macroscope/`.

## Included

- `status.json` — release/hardware-validation checkpoint and next step
- `status/project.json` — release milestone, source-state caveat, and Gate 7A objective
- `status/validation/hardware/m5-pro.json` — development baseline
- `status/validation/hardware/m4-pro.json` — initial human validation passed; extended observation in progress
- `status/validation/hardware/m1.json` — external validation pending

## Important caveats preserved

- The artifact was built from an uncommitted working tree based on `43323f1`; the exact checkpoint commit is still pending.
- The M4 Pro report establishes launch, rendering, and visible telemetry behavior, not numerical calibration or long-duration stability.
- The M1 record remains pending.
- Serial numbers are intentionally omitted.
- The next implementation gate is 7A: bounded in-memory timestamped telemetry history; graphs remain deferred until that model is validated.
