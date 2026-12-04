# Macroscope

Macroscope is a standalone native macOS system monitor being rebuilt from a retired prototype.

## Current state

The implementation reset is authorized. This package defines the clean starting contract; it does **not** prove that the source tree has already been deleted, rebuilt, compiled, tested, or launched. Read `status.json` for the observed state.

## Product direction

The rebuild is real-time first:

1. deterministic native app and verified build identity;
2. reusable cards that reflow and change information density with window geometry;
3. trustworthy live CPU, memory, thermal, GPU, fan/temperature, disk, and network telemetry;
4. human acceptance of live behavior and continuous resizing;
5. history and graphs only after the live layer is proven;
6. persistence and external query surfaces later.

Graph time ranges affect historical visualization only. They never control live collection or current-value publication.

## Project boundary

All authoritative project content belongs under:

```text
Aetheris-Workshop/tools/macroscope/
```

Disposable build products may live elsewhere, but external directories are never project state.

## Orientation

- `AGENTS.md` — coding-agent operating contract
- `status.json` — current observed state and validation evidence
- `design.md` — product requirements and architecture
- `LESSONS.md` — durable prototype findings and failure modes
- `bootstrap.json` — machine-readable orientation

## Build, test, and run

No commands are advertised yet. After the reset branch is inspected and a clean native scaffold is proven, record exact successful commands in `status.json`; only then add them here.

## Evidence rule

Passing tests and a successful build are necessary but not sufficient. Claims about live telemetry, reflow, clipping, value stability, or graph behavior require observation of the exact freshly built application instance.