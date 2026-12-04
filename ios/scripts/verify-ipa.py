#!/usr/bin/env python3
"""Validate candidate archive layout and metadata; not an install test."""
import pathlib
import plistlib
import stat
import sys
import zipfile
path = pathlib.Path(sys.argv[1])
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
        "CFBundleVersion": "25",
        "ReaderReleaseChannel": "rc.1",
    }
    for key, value in expected.items():
        assert info.get(key) == value, (key, info.get(key))
    assert "iPhoneOS" in info.get("CFBundleSupportedPlatforms", [])
    assert set(info.get("UIDeviceFamily", [])) == {1, 2}
    assert info.get("MinimumOSVersion") == "17.0"
    assert prefix + "Reader" in names
    assert not any(n.endswith("/embedded.mobileprovision") or "/_CodeSignature/" in n for n in names)
print(f"Verified unsigned candidate structure: {path.name} ({path.stat().st_size} bytes)")
