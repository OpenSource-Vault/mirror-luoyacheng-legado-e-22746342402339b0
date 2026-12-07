# Native UI reading pass

Baseline f082749 passed Stage E 47776418543 including simulator, ARM64, native SDK and binary checks. This change continues native controls rather than changing reading data or rule processing.

- Replace manual theme/page-turn selection frames with native bordered controls, preserve numeric theme labels and selection accessibility.
- Keep live reading preview (custom floating operation panel is intentional); native Regular/Clear surface, no transparency override when Reduce Transparency is enabled.
- Native grouped directory/bookmark selector and search, native toolbar image sizing; group interaction settings and theme/style/menu libraries.
- Settings sheet-opening rows share icon/title/subtitle/chevron rhythm, native confirmation buttons and adaptive detents. Spatial nine-zone configuration remains a grid to preserve function.

CI and device acceptance are separate; test light/dark, accessibility, reader pagination and preference retention, directory/search/bookmarks, and keyboard/safe area on device. No release requested for this change.
