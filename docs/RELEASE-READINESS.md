# ioant-Clip 1.0 release gates

Owner-approved direction: local-first collection app for Mac, iPhone and iPad, with optional iCloud; screenshot and recording collection planned. Google Drive remains paused. This is a release checklist, not evidence that any gate has passed.

1. Product: resolve Dock icon issue; validate iPad layout and visible-device startup; real Safari/Chrome/share capture; screenshot and recording scope; onboarding, help, export/import.
2. Data: measure UI latency and memory for large libraries; validate offline and interrupted sync, conflict and deletion retention, media limits, backup/restore and upgrades. Do not advertise permanent cloud deletion until validated.
3. Distribution: preserve current Development enrollment, bundle IDs and signed daily data. Design a separate Mac App Sandbox / App Store signing lane, inspect native messaging and App Group compatibility; verify release entitlements, Production CloudKit schema and account binding, privacy manifests and archive identity. No production promotion or submission without explicit review.
4. Device: install/test signed release candidates on actual Mac, iPhone and iPad; check startup, capture, offline reading, sync, permissions, localization, accessibility and icon. Simulator and compilation success alone are not physical-device acceptance.
5. Store: support and privacy URLs, in-app access, accurate privacy labels, age and export compliance, screenshots and metadata, product pricing and multi-platform purchase decision. Confirm current Apple requirements before submission.

Current known issue: daily macOS Dock icon appears generic. Inspect actual running bundle before replacing assets or clearing cache. The read-only task `.openclaw/tasks/clip-mac-icon-inspect.json` checks bundle icon metadata, compiled file and decode; it is not visual acceptance. Existing `scripts/test_app_icons.py` validates source dimensions and embedded assets. No rebuild or cache deletion in the inspection.

Release evidence must identify exact source commit, build version, signed archive and platform; development and production environments are not interchangeable.
