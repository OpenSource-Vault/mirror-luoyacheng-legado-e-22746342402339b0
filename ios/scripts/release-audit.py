#!/usr/bin/env python3
"""Static release checks and build evidence, not a real-device test."""
import json
import os
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parent.parent
project = (root / "project.yml").read_text()
package = (root / "Package.swift").read_text()
assert "ReaderReleaseChannel: rc.2" in project
assert "CURRENT_PROJECT_VERSION: 26" in project
assert "NSAllowsArbitraryLoads" not in project
assert 'TARGETED_DEVICE_FAMILY: "1,2"' in project
dependencies = [line for line in package.splitlines() if ".package(url:" in line]
assert len(dependencies) == 3 and all("exact:" in line or "revision:" in line for line in dependencies)
for name in ["Kanna-MIT.txt", "QuickJS-MIT.txt", "QuickJS-Swift-MIT.txt", "ZIPFoundation-MIT.txt"]:
    assert (root / "docs/licenses" / name).stat().st_size > 0
assert (root.parent / "LICENSE").stat().st_size > 0
assert (root / "Sources/JavaScriptRuntime/Resources/cryptojs.LICENSE.txt").stat().st_size > 0
for name in ["DEFERRED-PARITY.md", "STAGE-F-STATUS.md", "RC2-RELEASE-NOTES.md"]:
    assert (root / "docs" / name).stat().st_size > 0
testlog = (root / "swift-test.log").read_text(errors="replace")
matches = re.findall(r"Executed (\d+) tests?, with (\d+) failures?", testlog)
assert matches, "Missing Swift test totals"
count, failures = map(int, matches[-1])
assert count >= 277 and failures == 0, (count, failures)
for name in ["simulator-build.log", "device-build.log"]:
    assert "** BUILD SUCCEEDED **" in (root / name).read_text(errors="replace"), name
print(f"F automated entry gate passed: {count} tests, simulator and ARM64 builds.")
if "--evidence" in sys.argv:
    commit = os.environ["BUILD_SHA"]
    run = os.environ["BUILD_RUN"]
    assert re.fullmatch(r"[0-9a-f]{40}", commit) and run.isdigit()
    path = root / "dist/BUILD-INFO.json"
    path.write_text(json.dumps(dict(commit=commit, run=run, tests=count, simulator_build=True,
        arm64_build=True, candidate="1.0.0-rc.2", build="26",
        device_installation="not-tested", full_original_parity="deferred"), indent=2) + "\n")
