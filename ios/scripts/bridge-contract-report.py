#!/usr/bin/env python3
"""Report indexed bridge gaps; pending coverage is not a CI failure."""
import collections
import json
from pathlib import Path

path = Path(__file__).resolve().parents[1] / "docs" / "CCSSNE-BRIDGE-CONTRACTS.json"
data = json.loads(path.read_text(encoding="utf-8"))
assert data["schemaVersion"] == 1
entries = data["entries"]
keys = [(row["owner"], row["method"]) for row in entries]
assert len(keys) == len(set(keys)), "duplicate bridge contract"
allowed = {"unmatched", "missing", "name-only", "signature-ok", "parity-tested"}
for row in entries:
    assert row["status"] in allowed, "invalid status"
    assert isinstance(row["overloads"], list)
    if row["status"] == "parity-tested":
        assert row["androidExecution"] == "passed" and row["iosExecution"] == "passed"
        assert row.get("androidEvidence") and row.get("iosEvidence"), "missing evidence"
counts = collections.Counter(row["status"] for row in entries)
print("## Bridge contract inventory")
print(f"Class/method entries: {len(entries)}; unique names: {len({row['method'] for row in entries})}")
for status in sorted(allowed):
    print(f"- {status}: {counts[status]}")
print("\n### Unresolved entries")
for row in entries:
    if row["status"] != "parity-tested":
        print(f"- {row['owner']}::{row['method']} — {row['status']} ({len(row['overloads'])} known signatures)")
print("\nThis inventory is not a runtime coverage percentage.")
