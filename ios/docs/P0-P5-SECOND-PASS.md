# P0–P5 second pass

Baseline: 141069b8e0bcb7cf53417000fb5be25efd289d2f. Previous Stage E run 47698664718 passed Swift unit tests, simulator and unsigned ARM64 builds.

- P0-A: No import code changes.
- P0-B: Explicit cancellation of search, cover batches, discovery pages and detail loading; manual retry after cancellation. No changes to source authorization or transport policy.
- P1: Theme-aware shared popup surface and foreground, accessible escape, reduce-transparency dimming.
- P2/P3: Apply shared navigation chrome to nested reading, theme, font, layout, search and shelf screens. Match reading preview to current color scheme; compact numeric background opacity control.
- P4: Keep existing reduce-motion animations; remove extra full-screen blur from popup backdrop. Device performance not measured.
- P5: Search diagnostics summary with empty state and close action. No claim of complete original feature parity.

Device acceptance: test light/dark/system and reduce transparency/motion; search cancel, re-search, logs; discovery cancel and explicit retry; detail cancel and retry; chapter loading and live layout; verify import regression, native dialogs, nested navigation. Stage E only, no release. Complex source compatibility and broader parity remain open.
