# Roadmap

1. Verify Xcode macOS/iOS builds and extension capture end-to-end against ChatGPT: headings, tables, fenced code, lists, images, long conversation and partial selections.
2. Improve capture fidelity: preserve dimensions responsively, handle additional allowed images/assets, represent missing dynamic content explicitly, optimize large note storage, improve merged note reading layout.
3. Integrate Chrome/Edge native messaging on macOS for one-click saving, with origin allowlist and explicit local user intent. Add Safari Web Extension for macOS and iOS using a shared capture engine; evaluate platform share-sheet integration.
4. Design optional synchronization only after the local data format and rendering are stable.

No background clipboard monitoring, cloud backend or AI processing in the initial release.

## Current priority (2026-11-26)
Validate actual Safari and iOS share capture, maintain iCloud-only sync stability, improve UI/localization, prepare physical-device and release acceptance. Google Drive transport remains in the repository but OAuth, enrollment and all further Google Drive development are paused at the owner's request. Do not change an existing cloud enrollment.

Foreground iCloud scheduling: check every 15 seconds, poll an unchanged successful library at 60-second intervals, prioritize local revisions not confirmed by the last completed plan, retry failed cycles after 60 seconds, and allow immediate reconciliation after foreground-task cancellation. Never bypass enrollment, pause, account or history guards. Offline simulation tests use a fake transport; physical network interruption remains a separate acceptance gate.

## Current scope and priority (2026-11-29)
Owner has explicitly paused screen recording. Existing dormant media file/reference code remains; do not expose recording actions or develop recording-specific asset transfer until requested. Prioritize responsiveness of the existing library, iCloud reliability, capture fidelity, device acceptance and distribution readiness. Screenshot and icon appearance provisionally accepted by owner; duplicate bundle cleanup not independently rechecked. Latest signed screenshot menu build a289584 activated successfully with 46 original note IDs and unchanged library bytes. The latest full regression is still pending.

Performance stage 1: group immutable sync graph heads in a single pass for conflict checking, batch recording and projection; fetch all tags for each bounded list page in one query instead of N per-row queries. Preserve schema, sorting, conflict semantics, and library data. Add large-history equivalence and page/tag regression tests. No measured device latency claim yet; full-snapshot writes and main-thread capture inbox processing are follow-up targets.

Performance stage 2: move durable browser/share inbox file enumeration, payload decoding and SQLite transaction work to a single utility-priority worker per LibraryStore. The worker opens a separate existing database connection, rechecks UUID inside the write transaction, retains failed files, and publishes health and a single library refresh for each combined drain. Multiple windows cannot schedule competing drains. No schema migration, change to sync enrollment or background clipboard capture. The SQLite transaction still reads the current full snapshot for each distinct import; a targeted mutation path and device latency measurements remain follow-up work.

Performance stage 3 (targeted capture insertion): the inbox writer no longer loads all current note bodies or tag colors for each capture. It holds the existing write transaction, checks the initialized marker and note UUID again, validates the complete existing journal, constructs a scoped note delta and uses the same transaction diff writer. Other notes, colors, enrollment and revision history are unchanged; existing conflicts are preserved. The journal still contains historical payloads, so this is not a constant-time write or a full snapshot-free sync path. Test with 120 media-bearing clips, existing conflict, paused enrollment and durable inbox removal. No schema change or historical cleanup. The preceding stage's corrected build remains under validation.
