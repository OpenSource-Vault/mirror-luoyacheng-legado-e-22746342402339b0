# P0–P5 — shared UI follow-up

Baseline: 6f66100e284cea143a003d93de415c7441372dff.
- P0-A: Preserve the device-confirmed import path. P0-B: visible search status, retry and error logs; continue discovery cover batches with existing permission; clear pending detail action on cancellation. Live authorized search/detail/TOC/body remains a device gate.
- P1: Shared rounded popup and reader control surface, native permission and Files dialogs unchanged.
- P2: shared themed navigation material and persisted glass preference. Native iOS 26 glass via SwiftUI when compiled with Xcode 26; material fallback on older systems; accessibility Reduce Transparency uses opaque surface.
- P3: optional floating four-item navigation; compact collapsible day/night theme controls; numeric step controls and reading panel live preview.
- P4: preserve independent navigation stacks and reduce motion; soften tab transition and animate live panel changes.
- P5: connect settings to actual navigation/appearance behavior, no placeholder controls. Original feature parity, complex source rules, full nested dialog audit and device animation review remain open.
- Stage E only: no release, no claim of compilation or device verification until CI results exist. Existing network authorization, source grants and local-import behavior preserved.
