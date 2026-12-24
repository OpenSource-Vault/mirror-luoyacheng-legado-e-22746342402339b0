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
assert ".toolbar(.visible,for:.navigationBar)" in sources["ReaderUIComponents.swift"]
# RC.11 regression: a stack outside TabView compiles, but root titles,
# search fields and toolbar controls disappear at runtime.
assert re.search(r"TabView\(selection:\$section\)\s*\{\s*ForEach\(availableSections\)\s*\{item in\s*NavigationStack\s*\{\s*destination\(item\)", root_view)
assert not re.search(r"NavigationStack\s*\{\s*TabView\(selection:\$section\)", root_view)
shelf = sources["BookDetailView.swift"]
for required in ("shelfGroupMenu", "书架排序", "搜索书源", "shelfMenu", "筛选书架", ".fullScreenCover(item:$openingBook"):
    assert required in shelf, required
reader = sources["ChapterReaderView.swift"]
for required in (".overlay(alignment:.top)", ".toolbar(.hidden,for:.tabBar)", ".toolbar(.hidden,for:.navigationBar)", 'readerHeaderAction("chevron.left")', 'readerHeaderAction("arrow.clockwise")', 'readerHeaderAction("arrow.down.to.line")', 'ReaderAnchoredMenu(title:"更多"', 'accessibilityIdentifier("reader.close")', "ReaderCompactSlider"):
    assert required in reader, required
assert 'DiscoverSubscriptionHub(records:$sources' in root_view
assert 'ReadingStatisticsView(repository:repository' in root_view
assert 'rootNavigation:true' in root_view
assert '.readerThemedNavigation(root:rootNavigation)' in sources['BookSearchView.swift']
assert 'case shelf,discover,statistics,search,profile' in root_view
assert 'ReaderPageTurnSurface' in reader
if '.onChange(of:page)' in reader:
    assert 'inlineSelection=false' not in reader.split('.onChange(of:page)')[1].split('.onChange(')[0]
for name in ("OriginalDictionaryView.swift","OriginalTXTTOCRuleView.swift","CleanupSettingsView.swift"):
    assert ".readerBatchBar()" in sources[name], name
assert "ReaderCacheExportView" in sources["BookDetailView.swift"]
print("Native UI source guard passed; runtime rendering and device usability not tested.")
