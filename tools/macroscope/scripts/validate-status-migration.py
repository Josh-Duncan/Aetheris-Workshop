#!/usr/bin/env python3
"""Reconstruct and exactly compare Macroscope's modular status record."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from datetime import datetime
from pathlib import Path
from typing import Any


PROJECT_ROOT = Path(__file__).resolve().parents[1]
SESSION_KEYS = {
    "nativeSwiftTelemetryHarness",
    "independentSensorResearch",
    "macroscopeSensorMappingSession",
}
USER_PATH_PATTERN = re.compile(r"/(?:Users|home)/[^/\s]+")


class ValidationError(Exception):
    pass


def reject_duplicate_keys(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise ValidationError(f"duplicate JSON object key: {key}")
        result[key] = value
    return result


def load_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=reject_duplicate_keys)
    except (OSError, json.JSONDecodeError, ValidationError) as error:
        raise ValidationError(f"{path}: {error}") from error


def canonical_json(value: Any) -> bytes:
    return json.dumps(
        value,
        ensure_ascii=False,
        sort_keys=True,
        separators=(",", ":"),
    ).encode("utf-8")


def safe_project_path(relative_path: str) -> Path:
    candidate = Path(relative_path)
    if candidate.is_absolute() or ".." in candidate.parts:
        raise ValidationError(f"pointer path must be relative and contained: {relative_path}")
    resolved = (PROJECT_ROOT / candidate).resolve()
    try:
        resolved.relative_to(PROJECT_ROOT.resolve())
    except ValueError as error:
        raise ValidationError(f"pointer escapes project root: {relative_path}") from error
    return resolved


def resolve_pointer(reference: str) -> tuple[Any, Path]:
    if not isinstance(reference, str) or "#" not in reference:
        raise ValidationError(f"invalid file pointer: {reference!r}")
    relative_path, pointer = reference.split("#", 1)
    file_path = safe_project_path(relative_path)
    value = load_json(file_path)
    if pointer and not pointer.startswith("/"):
        raise ValidationError(f"invalid JSON pointer in {reference!r}")
    for encoded_token in pointer.split("/")[1:] if pointer else []:
        token = encoded_token.replace("~1", "/").replace("~0", "~")
        if isinstance(value, dict) and token in value:
            value = value[token]
        elif isinstance(value, list) and token.isdecimal() and int(token) < len(value):
            value = value[int(token)]
        else:
            raise ValidationError(f"unresolvable JSON pointer: {reference}")
    return value, file_path


def deep_differences(source: Any, rebuilt: Any, path: str = "$") -> list[dict[str, str]]:
    if source is None or rebuilt is None:
        if source is rebuilt:
            return []
        return [{"kind": "changed_null", "path": path}]
    if type(source) is not type(rebuilt):
        return [{"kind": "changed_type", "path": path}]
    if isinstance(source, dict):
        differences: list[dict[str, str]] = []
        for key in sorted(source.keys() - rebuilt.keys()):
            differences.append({"kind": "missing_field", "path": f"{path}.{key}"})
        for key in sorted(rebuilt.keys() - source.keys()):
            differences.append({"kind": "additional_field", "path": f"{path}.{key}"})
        for key in sorted(source.keys() & rebuilt.keys()):
            differences.extend(deep_differences(source[key], rebuilt[key], f"{path}.{key}"))
        return differences
    if isinstance(source, list):
        if len(source) != len(rebuilt):
            differences = [{"kind": "changed_array_length", "path": path}]
        else:
            differences = []
        if source != rebuilt and len(source) == len(rebuilt):
            source_items = sorted(canonical_json(item) for item in source)
            rebuilt_items = sorted(canonical_json(item) for item in rebuilt)
            if source_items == rebuilt_items:
                return [{"kind": "changed_array_order", "path": path}]
        for index, (source_item, rebuilt_item) in enumerate(zip(source, rebuilt)):
            differences.extend(deep_differences(source_item, rebuilt_item, f"{path}[{index}]"))
        return differences
    if source != rebuilt:
        return [{"kind": "changed_value", "path": path}]
    return []


def walk_strings(value: Any, path: str = "$"):
    if isinstance(value, dict):
        for key, child in value.items():
            yield from walk_strings(child, f"{path}.{key}")
    elif isinstance(value, list):
        for index, child in enumerate(value):
            yield from walk_strings(child, f"{path}[{index}]")
    elif isinstance(value, str):
        yield path, value


def collect_file_references(index: dict[str, Any]) -> tuple[set[str], dict[str, set[str]]]:
    pointers = index.get("statusPointers")
    if not isinstance(pointers, dict):
        raise ValidationError("$.statusPointers must be an object")

    direct_keys = (
        "projectStatusFile",
        "provenanceFile",
        "implementationIndexFile",
        "dispositionFile",
    )
    references: set[str] = set()
    indexed_paths: list[str] = []
    graph: dict[str, set[str]] = {"status.json": set()}
    for key in direct_keys:
        relative = pointers.get(key)
        if not isinstance(relative, str):
            raise ValidationError(f"$.statusPointers.{key} must be a file path")
        safe_project_path(relative)
        references.add(relative)
        indexed_paths.append(relative)
        graph["status.json"].add(relative)

    for group_name in ("components", "gates", "sessions"):
        group = pointers.get(group_name)
        if not isinstance(group, dict):
            raise ValidationError(f"$.statusPointers.{group_name} must be a file mapping")
        paths = list(group.values())
        if any(not isinstance(path, str) for path in paths):
            raise ValidationError(f"$.statusPointers.{group_name} values must be file paths")
        if len(paths) != len(set(paths)):
            raise ValidationError(f"duplicate file target in $.statusPointers.{group_name}")
        for relative in paths:
            safe_project_path(relative)
            references.add(relative)
            indexed_paths.append(relative)
            graph["status.json"].add(relative)
    if len(indexed_paths) != len(set(indexed_paths)):
        raise ValidationError("duplicate detail-file target across status pointers")

    implementation_index_path = pointers["implementationIndexFile"]
    implementation_index = load_json(safe_project_path(implementation_index_path))
    component_entries = implementation_index.get("components")
    if not isinstance(component_entries, dict):
        raise ValidationError(f"{implementation_index_path}#/components must be an object")
    component_files: set[str] = set()
    for component_id, entry in component_entries.items():
        if not isinstance(entry, dict) or not isinstance(entry.get("statusFile"), str):
            raise ValidationError(f"invalid component pointer for {component_id}")
        relative = entry["statusFile"]
        safe_project_path(relative)
        component_files.add(relative)
        references.add(relative)
        graph.setdefault(implementation_index_path, set()).add(relative)
    if set(pointers["components"].values()) != component_files:
        raise ValidationError("root component pointers disagree with status/implementation.json")

    return references, graph


def validate_pointer_graph(graph: dict[str, set[str]]) -> None:
    visiting: set[str] = set()
    visited: set[str] = set()

    def visit(node: str) -> None:
        if node in visiting:
            raise ValidationError(f"circular status pointer dependency at {node}")
        if node in visited:
            return
        visiting.add(node)
        for child in graph.get(node, set()):
            visit(child)
        visiting.remove(node)
        visited.add(node)

    for node in graph:
        visit(node)


def validate(args: argparse.Namespace) -> dict[str, Any]:
    source_path = args.source.resolve()
    source_bytes = source_path.read_bytes()
    source = load_json(source_path)
    if not isinstance(source, dict):
        raise ValidationError("source status must be a JSON object")

    index = load_json(PROJECT_ROOT / "status.json")
    if not isinstance(index, dict):
        raise ValidationError("root status.json must be a JSON object")

    references, graph = collect_file_references(index)
    validate_pointer_graph(graph)

    status_files = {
        str(path.relative_to(PROJECT_ROOT))
        for path in (PROJECT_ROOT / "status").rglob("*.json")
    }
    missing_files = sorted(references - status_files)
    orphaned_files = sorted(status_files - references)
    if missing_files or orphaned_files:
        raise ValidationError(
            f"status file reachability mismatch; missing={missing_files}, orphaned={orphaned_files}"
        )

    parsed_files = [PROJECT_ROOT / "status.json"]
    parsed_files.extend(safe_project_path(path) for path in sorted(status_files))
    records = {str(path.relative_to(PROJECT_ROOT)): load_json(path) for path in parsed_files}
    for relative, value in records.items():
        for json_path, text in walk_strings(value):
            if USER_PATH_PATTERN.search(text):
                raise ValidationError(f"user-specific absolute path at {relative}{json_path}")

    component_paths = index["statusPointers"]["components"]
    component_ids: list[str] = []
    implementation_keys: dict[str, tuple[str, str]] = {}
    component_index = load_json(safe_project_path(index["statusPointers"]["implementationIndexFile"]))[
        "components"
    ]
    for component_id, relative_path in component_paths.items():
        record = load_json(safe_project_path(relative_path))
        if record.get("component") != component_id:
            raise ValidationError(f"component identifier mismatch in {relative_path}")
        component_ids.append(record["component"])
        indexed = component_index.get(component_id, {})
        implementation_key = indexed.get("implementationKey")
        if record.get("implementationKey") != implementation_key:
            raise ValidationError(f"implementation key mismatch in {relative_path}")
        if not isinstance(implementation_key, str) or implementation_key in implementation_keys:
            raise ValidationError(f"duplicate or invalid implementation key: {implementation_key!r}")
        implementation_keys[implementation_key] = (
            relative_path,
            "implementationState" if "implementationState" in record else "state",
        )
    if len(component_ids) != len(set(component_ids)):
        raise ValidationError("duplicate component identifiers")

    gate_keys = set(index["statusPointers"]["gates"])
    source_gate_keys = {key for key in source if key.startswith("gate")}
    if gate_keys != source_gate_keys:
        raise ValidationError(
            f"gate pointer mismatch; missing={sorted(source_gate_keys - gate_keys)}, "
            f"additional={sorted(gate_keys - source_gate_keys)}"
        )
    if set(index["statusPointers"]["sessions"]) != SESSION_KEYS:
        raise ValidationError("session pointers do not cover the three recorded session objects")

    migration = index.get("migration", {})
    reconstruction = migration.get("reconstruction", {})
    source_keys = reconstruction.get("sourceTopLevelKeys")
    field_pointers = reconstruction.get("fieldPointers")
    if not isinstance(source_keys, list) or not isinstance(field_pointers, dict):
        raise ValidationError("$.migration.reconstruction is incomplete")
    if len(source_keys) != len(set(source_keys)):
        raise ValidationError("duplicate original top-level keys in reconstruction manifest")
    if set(source_keys) != set(source):
        raise ValidationError(
            f"source-key manifest mismatch; missing={sorted(set(source) - set(source_keys))}, "
            f"additional={sorted(set(source_keys) - set(source))}"
        )
    if "implementation" in field_pointers or set(field_pointers) | {"implementation"} != set(source_keys):
        raise ValidationError("field pointer map must cover every original key except implementation")
    if len(field_pointers.values()) != len(set(field_pointers.values())):
        raise ValidationError("duplicate authoritative field pointers in reconstruction map")

    rebuilt: dict[str, Any] = {}
    for original_key, reference in field_pointers.items():
        value, _ = resolve_pointer(reference)
        rebuilt[original_key] = value
    rebuilt_implementation: dict[str, Any] = {}
    for implementation_key, (relative_path, state_field) in implementation_keys.items():
        record = load_json(safe_project_path(relative_path))
        rebuilt_implementation[implementation_key] = record[state_field]
    rebuilt["implementation"] = rebuilt_implementation
    rebuilt = {key: rebuilt[key] for key in source_keys}

    differences = deep_differences(source, rebuilt)
    reconstructed_sha = hashlib.sha256(canonical_json(rebuilt)).hexdigest()
    source_sha = hashlib.sha256(source_bytes).hexdigest()

    expected_implementation_keys = set(source["implementation"])
    if set(implementation_keys) != expected_implementation_keys:
        raise ValidationError(
            f"component implementation coverage mismatch; "
            f"missing={sorted(expected_implementation_keys - set(implementation_keys))}, "
            f"additional={sorted(set(implementation_keys) - expected_implementation_keys)}"
        )

    return {
        "result": "PASS" if not differences else "FAIL",
        "verifiedAt": datetime.now().astimezone().isoformat(timespec="seconds"),
        "sourceCommit": args.source_commit,
        "sourceBytes": len(source_bytes),
        "sourceSha256": source_sha,
        "sourceTopLevelKeys": len(source),
        "detailFiles": len(status_files),
        "components": len(component_ids),
        "reconstructedSha256": reconstructed_sha,
        "missingFields": sum(item["kind"] == "missing_field" for item in differences),
        "additionalFields": sum(item["kind"] == "additional_field" for item in differences),
        "changedValues": sum(item["kind"] == "changed_value" for item in differences),
        "changedTypes": sum(item["kind"] == "changed_type" for item in differences),
        "changedNulls": sum(item["kind"] == "changed_null" for item in differences),
        "changedArrayOrdering": sum(item["kind"] == "changed_array_order" for item in differences),
        "unresolvedMismatches": len(differences),
        "differences": differences,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True, help="exact original status JSON snapshot")
    parser.add_argument("--source-commit", help="Git commit containing the original status.json")
    args = parser.parse_args()
    try:
        report = validate(args)
    except (OSError, ValidationError, KeyError, TypeError) as error:
        print(json.dumps({"result": "FAIL", "error": str(error)}, indent=2))
        return 1
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0 if report["result"] == "PASS" else 1


if __name__ == "__main__":
    sys.exit(main())
