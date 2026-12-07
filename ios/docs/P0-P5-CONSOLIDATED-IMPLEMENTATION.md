# P0-B and P1–P5 consolidated implementation

Baseline c5983d82d868db0315253270e6f113e12aae7d17; prior run 47757156948 passed Swift tests, simulator and unsigned ARM64. This is an implementation candidate, not a full acceptance or release claim.

- P0-A: no changes to import parsing, persistence, authorization, or file-selection workflows; only shared navigation appearance on some import-related screens.
- P0-B: guard search delivery after cancellation; add deterministic cancellation regression; invalidate changed-source search results; resume incomplete cover batches only on permitted follow-up; verify source snapshot and lease before publishing discovery/detail results; explicit category cancel and retry; visible chapter cancel state. Existing same-source grants and bounded anonymous covers preserved.
- P1/P2: extend shared themed navigation across backup, media, RSS, diagnostics, rule tools, source editing and other nested screens; small app-owned appearance sheets share material/opaque accessibility fallback. Native system permission, authentication, destructive confirmation, Files and share dialogs remain native intentionally.
- P3: compact numeric controls for brightness, auto-page interval, comic zoom; range-bound buttons and VoiceOver adjustment. Keep seek/progress sliders for continuous timeline control. Detail TOC filtering and reverse order; reader bookmark filtering.
- P4: motion-aware search/discovery/detail popup transitions; no animation on every result delivery; existing Reduce Motion and Reduce Transparency behavior kept. Device frame rate not measured.
- P5: actionable failed-source selection, searchable detail directory and bookmarks, real controls rather than placeholders. Full Android parity remains independently tracked in CCSSNE-UNFINISHED and DEFERRED-PARITY.

Acceptance: run same-commit CI, then iPhone light/dark and accessibility, search→detail→TOC→body on authorized live sources, cancellation/retry, import regression, all nested screens, and performance recording. Private real-source inputs are not uploaded. Complex Android Java/JS, cross-origin permissions, and complete original-feature parity are not proven closed. No automatic grant escalation and no release.
