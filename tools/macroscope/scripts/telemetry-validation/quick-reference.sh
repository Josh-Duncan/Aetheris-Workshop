#!/bin/bash
# Quick reference for telemetry-validation harness usage

set -e

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$PROJECT_ROOT"

echo "Telemetry Validation Harness — Quick Reference"
echo "=============================================="
echo ""
echo "Project: $PROJECT_ROOT"
echo ""

# Common modes
echo "1. Observation Mode (Baseline Idle)"
echo "   python3 scripts/telemetry-validation/harness.py --mode observe --baseline 60"
echo ""

echo "2. CPU Workload Test"
echo "   python3 scripts/telemetry-validation/harness.py --mode cpu \\"
echo "     --baseline 60 --workload 60 --recovery 60 \\"
echo "     --output /tmp/cpu-test.jsonl"
echo ""

echo "3. GPU Workload Test"
echo "   python3 scripts/telemetry-validation/harness.py --mode gpu \\"
echo "     --baseline 60 --workload 60 --recovery 60 \\"
echo "     --output /tmp/gpu-test.jsonl"
echo ""

echo "4. Sequential CPU + GPU Test"
echo "   python3 scripts/telemetry-validation/harness.py --mode sequential-cpu-gpu \\"
echo "     --baseline 60 --workload 60 --recovery 60 \\"
echo "     --output /tmp/cpu-gpu-test.jsonl"
echo ""

echo "5. Analyze Results"
echo "   python3 scripts/telemetry-validation/analyzer.py <output.jsonl>"
echo "   # or save to files:"
echo "   python3 scripts/telemetry-validation/analyzer.py <output.jsonl> \\"
echo "     --summary <summary.json> --report <report.md>"
echo ""

echo "6. Run Unit Tests"
echo "   python3 scripts/telemetry-validation/tests.py"
echo ""

echo "7. Smoke Test (Quick Validation)"
echo "   python3 scripts/telemetry-validation/harness.py --mode observe \\"
echo "     --baseline 10 --output /tmp/smoke-test.jsonl"
echo "   python3 scripts/telemetry-validation/analyzer.py /tmp/smoke-test.jsonl"
echo ""

echo "Common Options:"
echo "  --baseline SEC         Duration of baseline phase (default: 60)"
echo "  --workload SEC         Duration of workload phase (default: 60)"
echo "  --recovery SEC         Duration of recovery phase (default: 60)"
echo "  --sampling-interval    Telemetry collection interval in seconds (default: 1.0)"
echo "  --output FILE          Path to output JSONL file"
echo ""

echo "Requirements:"
echo "  ✓ smc-hid-event-diagnostic built: cd scripts/smc-hid-event-diagnostic && swift build -c debug"
echo "  ✓ gpu-load-test built:            cd scripts/gpu-load-test && swift build -c debug"
echo ""

echo "Documentation:"
echo "  - scripts/telemetry-validation/README.md   (Full guide)"
echo "  - scripts/telemetry-validation/VALIDATION.md (Validation results)"
echo "  - tool-index.json                          (Tool invocation details)"
echo "  - code-index.json                          (Component documentation)"
