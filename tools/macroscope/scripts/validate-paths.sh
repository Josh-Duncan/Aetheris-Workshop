#!/usr/bin/env bash
# validate-paths.sh — Verify all indexed source/test/tool paths exist.
#
# Reads code-index.json and tool-index.json, extracts all path fields,
# and reports whether each path exists on the filesystem.
#
# Usage: ./scripts/validate-paths.sh
# Exit 0 = all paths exist. Exit 1 = one or more paths are missing.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

INDEX_DIR="${PROJECT_ROOT}"
EXIT_CODE=0

echo "==> Validating indexed paths (project root: ${PROJECT_ROOT})"
echo ""

# Helper: check a path relative to project root
check_path()
{
    local rel_path="$1"
    local label="$2"
    local full_path="${PROJECT_ROOT}/${rel_path}"
    if [ -e "${full_path}" ]; then
        echo "  [OK]   ${label}: ${rel_path}"
    else
        echo "  [MISS] ${label}: ${rel_path}  (expected at ${full_path})"
        EXIT_CODE=1
    fi
}

# ── Source paths from code-index.json ─────────────────────────────────
echo "--- Source paths ---"
while IFS='|' read -r id path label; do
    [ -z "${id}" ] && continue
    check_path "${path}" "${id}"
done < <(python3 -c "
import json, sys
with open('${INDEX_DIR}/code-index.json') as f:
    idx = json.load(f)
for c in idx.get('components', []):
    sp = c.get('sourcePath', '')
    if sp:
        print(f\"{c['id']}|{sp}|source\")
    tp = c.get('testPath', '')
    if tp:
        print(f\"{c['id']}|{tp}|test\")
" | sort -u)

# ── Tool paths from tool-index.json ───────────────────────────────────
echo ""
echo "--- Tool paths ---"
while IFS='|' read -r id path label; do
    [ -z "${id}" ] && continue
    check_path "${path}" "${id}"
done < <(python3 -c "
import json
with open('${INDEX_DIR}/tool-index.json') as f:
    idx = json.load(f)
for t in idx.get('tools', []):
    p = t.get('path', '')
    if p:
        print(f\"{t['id']}|{p}|tool\")
" | sort -u)

# ── Key project files ─────────────────────────────────────────────────
echo ""
echo "--- Key project files ---"
for p in \
    "bootstrap.json" \
    "design.md" \
    "AGENTS.md" \
    "status.json" \
    "README.md" \
    "LESSONS.md" \
    "Package.swift" \
    "Info.plist" \
    "Macroscope.xcodeproj/project.xcproj" \
; do
    check_path "${p}" "project"
done

echo ""
if [ "${EXIT_CODE}" -eq 0 ]; then
    echo "==> All indexed paths validated."
else
    echo "==> SOME paths are missing — see [MISS] lines above."
fi
exit "${EXIT_CODE}"