#!/usr/bin/env python3
"""Validate candidate archive layout and metadata; not an install test."""
import pathlib
import plistlib
import stat
import sys
import zipfile
path = pathlib.Path(sys.argv[1])
channel = sys.argv[2] if len(sys.argv) > 2 else "rc.1"
build = sys.argv[3] if len(sys.argv) > 3 else "25"
assert channel in {"rc.1", "rc.2", "rc.3", "rc.4", "rc.5", "rc.6", "rc.7", "rc.8", "rc.9", "rc.10", "rc.11", "rc.12", "rc.13"}, "Unsupported candidate channel"
prefix = "Payload/Reader.app/"
with zipfile.ZipFile(path) as archive:
    infos = archive.infolist()
    names = [i.filename for i in infos]
    assert len(names) == len(set(names)), "Duplicate zip paths"
    for entry in infos:
        name = entry.filename
        assert name == "Payload/" or name.startswith(prefix), name
        assert not name.startswith("/") and "\\" not in name and ".." not in name.split("/"), name
        assert not stat.S_ISLNK(entry.external_attr >> 16), name
    assert archive.testzip() is None, "CRC check failed"
    info = plistlib.loads(archive.read(prefix + "Info.plist"))
    expected = {
        "CFBundleIdentifier": "org.opensourcevault.legado.reader",
        "CFBundleExecutable": "Reader",
        "CFBundleShortVersionString": "1.0.0",
        "CFBundleVersion": build,
        "ReaderReleaseChannel": channel,
    }
    for key, value in expected.items():
        assert info.get(key) == value, (key, info.get(key))
    assert "iPhoneOS" in info.get("CFBundleSupportedPlatforms", [])
    assert set(info.get("UIDeviceFamily", [])) == {1, 2}
    assert info.get("MinimumOSVersion") == "17.0"
    assert prefix + "Reader" in names
    if channel in {"rc.2", "rc.3", "rc.4", "rc.5", "rc.6", "rc.7", "rc.8", "rc.9", "rc.10", "rc.11", "rc.12", "rc.13"}:
        assert "org.opensourcevault.legado.reader.rule-refresh" in info.get("BGTaskSchedulerPermittedIdentifiers", [])
        assert {"audio", "fetch"}.issubset(info.get("UIBackgroundModes", []))
        assert not info.get("NSAppTransportSecurity", {}).get("NSAllowsArbitraryLoads", False)
        assert any("legado-reader" in item.get("CFBundleURLSchemes", []) for item in info.get("CFBundleURLTypes", []))
        assert archive.getinfo(prefix + "Reader").file_size > 0
    assert not any(n.endswith("/embedded.mobileprovision") or "/_CodeSignature/" in n for n in names)
print(f"Verified unsigned candidate structure: {path.name} ({path.stat().st_size} bytes)")
