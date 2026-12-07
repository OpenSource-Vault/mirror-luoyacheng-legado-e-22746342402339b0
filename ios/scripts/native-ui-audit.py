#!/usr/bin/env python3
"""Narrow source regression guard, not a runtime/UI test."""
from pathlib import Path
import re

root = Path(__file__).resolve().parent.parent
app = root / "App"
sources = {p.name: p.read_text() for p in app.glob("*.swift")}
all_source = "\n".join(sources.values())
for old in ("ReaderBottomBarSurface", "originalBottomBar", "ReaderOriginalPopup", "ReaderPopupRow", "ReaderHeaderSearch", "ReaderTabEntrance"):
    assert not re.search(r"\b" + old + r"\b", all_source), f"Obsolete UI symbol: {old}"
root_view = sources["ReaderApp.swift"]
for required in ("TabView(selection:$section)", "NavigationStack", ".tabItem", ".listStyle(.insetGrouped)"):
    assert required in root_view, required
for old_setting in ("reader.ui.liquidGlass", "reader.ui.floatingTabBar"):
    assert old_setting not in root_view, old_setting
for file in ("BookSearchView.swift", "BookDetailView.swift", "ExploreView.swift", "OriginalRSSHomeView.swift", "SourceManagerView.swift"):
    assert ".searchable(" in sources[file], file
    assert ".listStyle(.insetGrouped)" in sources[file], file
for required in (".glassEffect(.regular", ".glassEffect(.clear", "GlassEffectContainer", ".buttonStyle(.glass)", ".buttonStyle(.glassProminent)", "accessibilityReduceTransparency"):
    assert required in sources["ReaderUIComponents.swift"], required
assert "UIDesignRequiresCompatibility" not in (root / "project.yml").read_text()
# Root-only tab visibility and shared floating rule action bars.
for name in ("ReaderApp.swift", "ExploreView.swift", "OriginalRSSHomeView.swift"):
    assert "readerThemedNavigation(root:true)" in sources[name], name
assert "readerThemedNavigation(root:!selecting)" in sources["BookDetailView.swift"]
assert ".toolbar(root ? .automatic:.hidden,for:.tabBar)" in sources["ReaderUIComponents.swift"]
for name in ("OriginalDictionaryView.swift","OriginalTXTTOCRuleView.swift","CleanupSettingsView.swift"):
    assert ".readerBatchBar()" in sources[name], name
assert "ReaderCacheExportView" in sources["BookDetailView.swift"]
print("Native UI source guard passed; runtime rendering and device usability not tested.")
