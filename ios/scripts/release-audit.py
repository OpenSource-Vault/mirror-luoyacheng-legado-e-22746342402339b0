#!/usr/bin/env python3
"""Static release checks and build evidence, not a real-device test."""
import json
import hashlib
import struct
import os
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parent.parent
project = (root / "project.yml").read_text()
package = (root / "Package.swift").read_text()
assert "ReaderReleaseChannel: rc.11" in project
assert "CURRENT_PROJECT_VERSION: 35" in project
assert "NSAllowsArbitraryLoads" not in project
assert 'TARGETED_DEVICE_FAMILY: "1,2"' in project
icon_source = (root / "Branding/ReaderIcon.webp").read_bytes()
assert hashlib.sha1(b"blob " + str(len(icon_source)).encode() + b"\0" + icon_source).hexdigest() == "da55f8083b717ebf70e310913fc9d1c65a1bd226", "Unexpected iOS icon source"
icon = (root / "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png").read_bytes()
assert icon[:8] == b"\x89PNG\r\n\x1a\n" and icon[12:16] == b"IHDR"
width, height, depth, color = struct.unpack(">IIBB", icon[16:26])
assert (width, height, depth, color) == (1024, 1024, 8, 2), "AppIcon must be 1024x1024 RGB, without alpha"
dependencies = [line for line in package.splitlines() if ".package(url:" in line]
assert len(dependencies) == 3 and all("exact:" in line or "revision:" in line for line in dependencies)
for name in ["Kanna-MIT.txt", "QuickJS-MIT.txt", "QuickJS-Swift-MIT.txt", "ZIPFoundation-MIT.txt"]:
    assert (root / "docs/licenses" / name).stat().st_size > 0
assert (root.parent / "LICENSE").stat().st_size > 0
assert (root / "Sources/JavaScriptRuntime/Resources/cryptojs.LICENSE.txt").stat().st_size > 0
for name in ["DEFERRED-PARITY.md", "STAGE-F-STATUS.md", "RC11-RELEASE-NOTES.md"]:
    assert (root / "docs" / name).stat().st_size > 0
testlog = (root / "swift-test.log").read_text(errors="replace")
matches = re.findall(r"Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures?", testlog)
assert matches, "Missing Swift test totals"
count, skipped, failures = (int(value or 0) for value in matches[-1])
passed = count - skipped - failures
assert count >= 438 and passed >= 434 and 0 <= skipped <= 4 and failures == 0, (count, skipped, failures)
# Do not silently accept unrelated skipped tests. These four tests require
# private input which must never be committed to this public candidate.
allowed_skips = {"testExternalCorpusOfflineAudit", "testExplicitCorpusBatch", "testExplicitFiveRealSources", "testPrivate464SourceFixture"}
actual_skips = re.findall(r"-\[[^\]]+ (test\w+)\] : Test skipped", testlog)
assert len(actual_skips) == skipped and set(actual_skips).issubset(allowed_skips), actual_skips
for name in ["simulator-build.log", "device-build.log"]:
    assert "** BUILD SUCCEEDED **" in (root / name).read_text(errors="replace"), name
assert "Native UI source guard passed" in (root / "native-ui-audit.log").read_text()
sdk_log = (root / "native-ui-binary.log").read_text()
sdk_majors = [int(x) for x in re.findall(r"^\s*sdk\s+(\d+)", sdk_log, re.M)]
assert sdk_majors and max(sdk_majors) >= 26, "Missing native UI binary SDK evidence"
print(f"F automated entry gate passed: {passed} passed, {skipped} skipped, {failures} failed, simulator and ARM64 builds.")
if "--evidence" in sys.argv:
    commit = os.environ["BUILD_SHA"]
    run = os.environ["BUILD_RUN"]
    assert re.fullmatch(r"[0-9a-f]{40}", commit) and run.isdigit()
    path = root / "dist/BUILD-INFO.json"
    path.write_text(json.dumps(dict(commit=commit, run=run, tests=count, tests_passed=passed, tests_skipped=skipped, tests_failed=failures, simulator_build=True,
        arm64_build=True, native_ui_source_guard=True, device_sdk_major=max(sdk_majors), candidate="1.0.0-rc.11", build="35",
        device_installation="not-tested", full_original_parity="deferred", real_E4="0/5", real_E5="0/464"), indent=2) + "\n")
