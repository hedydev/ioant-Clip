# ioant-Clip 1.0 release gates

Owner-approved direction: local-first collection app for Mac, iPhone and iPad, with optional iCloud; screenshot and recording collection planned. Google Drive remains paused. This is a release checklist, not evidence that any gate has passed.

1. Product: resolve Dock icon issue; validate iPad layout and visible-device startup; real Safari/Chrome/share capture; screenshot and recording scope; onboarding, help, export/import.
2. Data: measure UI latency and memory for large libraries; validate offline and interrupted sync, conflict and deletion retention, media limits, backup/restore and upgrades. Do not advertise permanent cloud deletion until validated.
3. Distribution: preserve current Development enrollment, bundle IDs and signed daily data. Design a separate Mac App Sandbox / App Store signing lane, inspect native messaging and App Group compatibility; verify release entitlements, Production CloudKit schema and account binding, privacy manifests and archive identity. No production promotion or submission without explicit review.
4. Device: install/test signed release candidates on actual Mac, iPhone and iPad; check startup, capture, offline reading, sync, permissions, localization, accessibility and icon. Simulator and compilation success alone are not physical-device acceptance.
5. Store: support and privacy URLs, in-app access, accurate privacy labels, age and export compliance, screenshots and metadata, product pricing and multi-platform purchase decision. Confirm current Apple requirements before submission.

Current known issue: daily macOS Dock icon appears generic. Inspect actual running bundle before replacing assets or clearing cache. The read-only task `.openclaw/tasks/clip-mac-icon-inspect.json` checks bundle icon metadata, compiled file and decode; it is not visual acceptance. Existing `scripts/test_app_icons.py` validates source dimensions and embedded assets. No rebuild or cache deletion in the inspection.

Release evidence must identify exact source commit, build version, signed archive and platform; development and production environments are not interchangeable.

## Mac icon evidence (2026-11-29)

The daily signed Development app's Info.plist declares `CFBundleIconFile=AppIcon` and `CFBundleIconName=AppIcon`. The compiled `AppIcon.icns` (9,713 bytes) and `Assets.car` (61,640 bytes) exist; source and bundle validation and `sips` decoding passed in operation `clip_release_icon_inspect_20261129`, source `26a599f259b155e8183d7e7b90d5f5752db915f5`. The observed icon issue remains open: file presence and decode do not prove brand artwork is shown by Dock or that the running process uses a fresh icon. Compare actual rendered icon and test graceful relaunch before any cache mutation. Future relaunches verify embedded icon resources before terminating the existing client.

## Screenshot first stage
Mac toolbar action and Command-Shift-S open Apple's system picker for one display or window; capture uses ScreenCaptureKit, encodes PNG off the UI thread, and saves via existing NotePart/LibraryStore. Cancel creates nothing. Initial safety bounds: 16 MiB encoded PNG and 24 million pixels. iCloud follows existing explicit enrollment; no new background upload. Region selection, recording and iOS media import are separate tasks. Do not mark complete until signed client permission/picker, capture, cancellation, offline reading and sync have been verified on real Mac.

### Region screenshot
Choose a display with the system picker, then drag on a frozen preview and confirm Save. Source-pixel mapping clamps and handles reversed drags. No live overlay capture; cancel discards the in-memory image. Existing screenshot bounds apply to the selected display. Region crop and screenshot are separate choices in the toolbar menu. Recording remains out of scope.

## Screenshot corrective stage — reported live failure

Owner reported the previous screen sharing picker only showed Share and region screenshot was not available in actual use. Replace that flow in the daily Mac development build with explicit visible region/window/main-display actions, invoking the OS screenshot tool with interactive selection/window modes and private temporary PNG output. Request screen capture permission only on the explicit action; hide Clip during capture, restore afterward, validate dimensions and size, then persist through existing library mutation. Escape with no output and no error creates no clip. No automatic capture, clipboard mutation or global shortcut. Region directly drags on the desktop; no frozen preview modal. App Sandbox distribution behavior is not yet verified, so this adapter is not an App Store acceptance claim. Actual on-screen capture and cancellation still require user/device verification; compilation cannot close the reported issue.
