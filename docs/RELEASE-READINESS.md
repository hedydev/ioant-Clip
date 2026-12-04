# ioant-Clip 1.0 release gates

Owner-approved direction: local-first collection app for Mac, iPhone and iPad, with optional iCloud; screenshot collection in scope; screen recording and Google Drive remain paused. This is a release checklist, not evidence that any gate has passed.

1. Product: resolve Dock icon issue; validate iPad layout and visible-device startup; real Safari/Chrome/share capture; screenshot and recording scope; onboarding, help, export/import.
2. Data: measure UI latency and memory for large libraries; validate offline and interrupted sync, conflict and deletion retention, media limits, backup/restore and upgrades. Do not advertise permanent cloud deletion until validated.
3. Distribution: preserve current Development enrollment, bundle IDs and signed daily data. Design a separate Mac App Sandbox / App Store signing lane, inspect native messaging and App Group compatibility; verify release entitlements, Production CloudKit schema and account binding, privacy manifests and archive identity. No production promotion or submission without explicit review.
4. Device: install/test signed release candidates on actual Mac, iPhone and iPad; check startup, capture, offline reading, sync, permissions, localization, accessibility and icon. Simulator and compilation success alone are not physical-device acceptance.
5. Store: support and privacy URLs, in-app access, accurate privacy labels, age and export compliance, screenshots and metadata, product pricing and multi-platform purchase decision. Confirm current Apple requirements before submission.

Current known issue: daily macOS Dock icon appears generic. Inspect actual running bundle before replacing assets or clearing cache. The read-only task `.openclaw/tasks/clip-mac-icon-inspect.json` checks bundle icon metadata, compiled file and decode; it is not visual acceptance. Existing `scripts/test_app_icons.py` validates source dimensions and embedded assets. No rebuild or cache deletion in the inspection.

Release evidence must identify exact source commit, build version, signed archive and platform; development and production environments are not interchangeable.

## Historical Mac icon evidence (2026-11-29)

The daily signed Development app's Info.plist declares `CFBundleIconFile=AppIcon` and `CFBundleIconName=AppIcon`. The compiled `AppIcon.icns` (9,713 bytes) and `Assets.car` (61,640 bytes) exist; source and bundle validation and `sips` decoding passed in operation `clip_release_icon_inspect_20261129`, source `26a599f259b155e8183d7e7b90d5f5752db915f5`. The observed icon issue remains open: file presence and decode do not prove brand artwork is shown by Dock or that the running process uses a fresh icon. Compare actual rendered icon and test graceful relaunch before any cache mutation. Future relaunches verify embedded icon resources before terminating the existing client.

## Screenshot first stage
Mac toolbar action and Command-Shift-S open Apple's system picker for one display or window; capture uses ScreenCaptureKit, encodes PNG off the UI thread, and saves via existing NotePart/LibraryStore. Cancel creates nothing. Initial safety bounds: 16 MiB encoded PNG and 24 million pixels. iCloud follows existing explicit enrollment; no new background upload. Region selection, recording and iOS media import are separate tasks. Do not mark complete until signed client permission/picker, capture, cancellation, offline reading and sync have been verified on real Mac.

### Region screenshot
Choose a display with the system picker, then drag on a frozen preview and confirm Save. Source-pixel mapping clamps and handles reversed drags. No live overlay capture; cancel discards the in-memory image. Existing screenshot bounds apply to the selected display. Region crop and screenshot are separate choices in the toolbar menu. Recording remains out of scope.

## Screenshot corrective stage — reported live failure

Owner reported the previous screen sharing picker only showed Share and region screenshot was not available in actual use. Replace that flow in the daily Mac development build with explicit visible region/window/main-display actions, invoking the OS screenshot tool with interactive selection/window modes and private temporary PNG output. Request screen capture permission only on the explicit action; hide Clip during capture, restore afterward, validate dimensions and size, then persist through existing library mutation. Escape with no output and no error creates no clip. No automatic capture, clipboard mutation or global shortcut. Region directly drags on the desktop; no frozen preview modal. App Sandbox distribution behavior is not yet verified, so this adapter is not an App Store acceptance claim. Actual on-screen capture and cancellation still require user/device verification; compilation cannot close the reported issue.

## 1.0 launch freeze — 2026-11-30

Owner approved release-focused work: freeze new features. Local-first V2 is the release storage direction; no V1 migration or deletion of existing test/daily data. Manual iCloud selection, optional cloud, independent local library. No production promotion or submission without explicit review.

Evidence at aa9eb91550d11ecd6e702c9720c10571dd625901:
- Local 10k collection pagination integrity, paired search and large offline WebKit rendering plus standard regression passed, clip_v2_reader_ab_validate_20261130 SHA256 814b9c7409ace5df8612bddb99836cb3d0e9bfdf4f3ac6b4834c47d48243f586. Retain set-based search provisionally: same DB P95 rare 237.74 -> 130.51ms, miss 255.75 -> 84.97ms, common 58.68 -> 84.83ms. Real UI FPS/RSS not measured. 2k synthetic blocks: preparation 625.39ms, media 576.93ms, links 647.10ms, navigation 318.69ms; very tall document (923110px), first viewport only checked, actual end-of-document access needs device acceptance.
- S6a native Development CloudKit conformance passed (isolated synthetic zone, not Production).
- S6b Mac publish/readback passed, iPhone account access failed. Registered dedicated test continuation prepared, not accepted on device.

| Release gate | Status | Required closure |
|---|---|---|
| Local storage / offline CRUD | Automated pass | signed daily/physical device acceptance |
| Capture fidelity | Partial | representative actual Chrome/Safari and iOS Share tests for ChatGPT, TikTok, YouTube, Spotify, Pinterest; no promise of DRM/protected video capture |
| Reader | Automated pass | very tall document end access, scroll, memory, SVG and video playback |
| CloudKit Development | Native base pass | Mac/iPhone/iPad, conflict and network loss, account switching |
| Production CloudKit | Blocked | separate audited schema/environment and release profile; never reuse Development as Production |
| Mac distribution | Blocked | App Sandbox, screenshot adapter and native host/App Group compatibility |
| iOS distribution | Pending | signed archive, extension identities, real iPhone and iPad/TestFlight |
| Privacy and store metadata | Pending | actual data/permission audit, privacy manifest and labels as applicable, support/privacy URLs, screenshots, age/export compliance |
| Public launch | Not authorized | owner review of release artifacts and explicit submission decision |

Unsigned Release-mode package preflight uses extension-enabled existing Development configuration, checks embedded bundle identities, versions, Safari/share resources, icons and localization; reports privacy manifest inventory and explicitly cannot certify distribution readiness. No portal updates, signing, installation, launch or production changes.

## 2026-11-30 ILS package-only integration

The existing Mac-hosted ILS project `ioant-clip` is now registered with three repository-owned Profiles: `macos-test` (Apple Development-signed DMG), `ios-simulator` (arm64 Simulator ZIP) and `ios-adhoc` (registered-device `release-testing` IPA). The importer recorded the actual local checkout and Apple Team without generating new Apple credentials or installing an app. Offline packaging contract tests passed (six tests). See `docs/ILS-BUILD.md`.

**No release gates in the table above change state as a result of this registration.** In particular, CloudKit is still Development-only in the extension-enabled build spec, App Group/provisioning validity and signed Release export remain unverified on physical devices, and Apple/TestFlight upload is not authorized. The Ad Hoc verifier fails closed if distribution signing changes the CloudKit environment without an audited matching runtime/configuration. Real app installation, iOS Safari/Share capture, macOS screenshot permission, Dock icon and persisted library continuity still require specific device acceptance.

## Commercial architecture approved 2026-12-01

Free local use without sign-in; proposed non-consumable lifetime Pro product `com.ioant.clip.pro.lifetime` with StoreKit 2 verified currentEntitlements, updates and explicit AppStore.sync. No locally persisted authorization flag or iCloud linkage. Product ID proposal is not an App Store Connect record. All existing build lanes leave ClipStoreProductID unset: no payments, feature locks or purchase prompts. Define Pro feature matrix and pricing before activation. Entitlement loss must not erase data or prevent retrieval/export of existing content.

Universal Purchase requires one App Store Connect record and common main bundle ID. Proposed Production ID com.ioant.clip subject to team availability. Keep existing Development com.ioant.clip.macos and com.ioant.clip.ios, daily data and credentials untouched. Production requires separate verified extension identifiers, profiles, App Group/CloudKit and native bridge routing; validate ILS archive checks. Verify StoreKit Sandbox purchases, restore, revocation, interrupted payment and cross-platform entitlement before enabling. No Apple portal changes, product creation or submission in this stage.

Cloud accounts remain OS-scoped; no simultaneous native private databases or account email retrieval. Plan local aliases/history with explicit reconnection and independent scoped queues, no auto-upload. Existing logical budget and estimated Clip usage are not iCloud total/free capacity. Preserve all local and remote content on account change.

Account history implementation: local hashed provider/namespace/account comparison key, alias, last measured Clip usage/count and date; bounded to 32 records, no raw Apple account ID in display history. OS account-change notification suspends active authorization; pending remote operations require reconciliation, no auto-reconnect or upload. Real account switching remains a physical-device acceptance gate.

## Universal Purchase identity transition — 2026-12-01

Owner confirmed registration and capability association for com.ioant.clip, com.ioant.clip.store.macos.safari, com.ioant.clip.store.ios.safari and com.ioant.clip.store.ios.share. Portal state is owner-reported, not independently profile-verified. Production generation uses these IDs; Development generation unchanged. Production extension compilation carries the same CLIP_CLOUDKIT_PRODUCTION condition as the parent. Group capture directory CaptureInbox-Production, evidence and language filenames are distinct; no migration, no read of daily queue. Production Mac does not publish language into Development native messaging directory. Same App Group is cooperative routing, not a security boundary between signed members. Real signed Safari/Share capture acceptance remains required. Chrome production native host routing and App Sandbox compatibility remain separate gates. Existing ILS test lanes unchanged; Store product stays disabled, production export not enabled, no portal changes or upload.

## Local StoreKit commerce validation

A dedicated `com.ioant.clip.commerce-harness` host uses the real ClipPurchaseController, isolated StoreKitTest configuration and generated temporary Xcode project. It does not open Clip storage or cloud, install the daily application, or create App Store Connect products. Test price 9.99 is a fixture, not a release price. Validate local non-consumable purchase, fresh-controller entitlement recovery, explicit AppStore.sync, refund and empty restore. Real Apple Sandbox multi-device/Universal Purchase remains a separate gate. Current development and production distribution lanes still omit ClipStoreProductID. Added unfinished transaction recovery at startup and unavailable-product retry UI; do not lock existing local content.

## Free / Pro feature policy

Free and unverified configured purchases allow 15 local SQLite clip rows, regardless of content size or filter; Pro has no local row limit. All creation paths use insertRecord inside BEGIN IMMEDIATE (including non-destructive merge which creates a new row, and cloud copies). Inbox entries blocked by the cap are retained without receipt or deletion. Existing over-limit content remains readable/editable/exportable/deletable. A newly opened cloud binding and new publish/resume-publish require Pro; purchase/restore never enables iCloud. Existing bound accounts retain recovery/withdraw/reconcile capability, retrieval is subject to the local limit. Already dispatched remote operations may complete; no destructive revocation. Existing .notConfigured test lanes intentionally remain unrestricted. Store activation requires reviewed paid configuration and signed transaction acceptance, not a cached boolean. Dedicated test host explicitly sets Info.plist key after first StoreKit local run failed to read product configuration; StoreKit service validation still pending.

### StoreKit local test diagnosis

The second local harness attempt read the product configuration without the previous missing Info.plist assertions, but failed with SKServiceErrorDomain / SKInternalErrorDomain code 2 in the Xcode testing environment. Next diagnostic uses the current async SKTestSession purchase API, explicit scheme reference, reset of the isolated test session and per-stage error evidence. This is not evidence of a production purchase or a verified fix. No portal, certificate, daily user store or cloud changes.

### iOS isolated cross-check — historical failed attempt

Mac diagnostic on Xcode 27.2 / macOS 27.0.1 proved local session and product loading succeeded, but simulated off-device purchase failed with StoreKitError.unknown (underlying SKServiceErrorDomain code 2). No restore or refund test was reached. A separate iOS harness now tests the production controller's in-app purchase method, validates fixture metadata and Xcode transaction environment, checks Free/Pro policy from signed evidence, then tests restore and refund. The script creates a dedicated simulator and cleans up only that simulator; daily devices are not targets. No release price, real payments or production activation. Actual outcomes require the run receipt.

### Compatible isolated simulator recovery

Initial iOS cross-check stopped before test launch: newest installed runtime `iOS-27-2-iPhone19-4` rejected iPhone 18 Pro (CoreSimulator code 403). The previous shell assignment also incorrectly recorded error text as a simulator ID. Use the existing daily iPhone's available runtime/device type pair solely as read-only selection evidence; create a separate uniquely named device; verify a valid successful UUID and exact owned name before any boot, shutdown or deletion. Three fixture tests cover the selection and cleanup guard. The original failure remains recorded. No purchase test ran in that attempt.

### Bounded staged StoreKit test recovery

Prior run `clip_storekit_compatible_sim_verify_20261202` created and booted a compatible isolated simulator, but timed out after 900s with no final transaction evidence. Its original receipt remains inconclusive; audit reconciliation released only its lock. Do not replay. Build-for-testing now runs before simulator creation; simulator boot and readiness are bounded independently; test-without-building runs with XCTest execution allowances and an independent 200s command bound. Stream stage markers and relevant errors, preserve tail on failure, require all five purchase/restore/refund proof markers. Three subprocess fixtures validate success/error/timeout. Cleanup is still scoped to the exact newly created simulator. A command timeout is not transaction success or evidence of an application defect; residual services require normal MCP review. No daily app, data or production store configuration change.

## 2026-12-02 StoreKit verification update

**iOS Simulator: passed.** On Xcode 27.2 / macOS 27.0.1, the isolated iPhone 18 Pro / iOS 27.2 harness completed both test targets:
- Unit transaction test passed: signed non-consumable purchase, currentEntitlements recovery with a fresh controller, explicit `AppStore.sync`, refund revocation and empty restore.
- UI test passed: launched the harness app, tapped its actual Pro purchase button and observed the app transition to Pro.
- `build-for-testing` passed; the dedicated simulator was verified and cleaned up by the harness. No daily simulator or installed Clip client was used.

**macOS: compile passed; purchase UI remains unverified.** The isolated macOS harness `build-for-testing` passed. Direct `SKTestSession.buyProduct` returned `SKServiceErrorDomain Code=2` / “Off-device purchase ... Unable to Complete Request”. A follow-up macOS UI test could not start because XCTest timed out while enabling automation mode (`XCTFuture Code=1000`). This is a test-host limitation, not evidence that the production purchase flow failed; macOS purchase acceptance remains open until UI automation is authorized or a signed development Mac test is completed.

The StoreKit fixture's $9.99 price is test data only. The proposed product ID `com.ioant.clip.pro.lifetime` is still not an App Store Connect product record. Production and ILS build lanes continue to omit `ClipStoreProductID`, so there are no real purchase prompts, payments or Pro locks. Do not activate the key until the owner creates and verifies the matching App Store Connect non-consumable product and approves Sandbox/TestFlight acceptance.

## 2026-12-05 — local Store package evidence

Both Production private candidate packages passed local validation: macOS 0.1.0 (472) at source `79b76177`, component PKG SHA256 `5f2b519ea48c67641427e47a4fff1198804309aa0754a44257aa2e2b82461764`; iOS 0.1.0 (477) at source `7ceeccdc`, IPA SHA256 `f9e7194623f720200bb14070e8dc2515460fec88b5128d07728254d74d982db4`. Local signed binaries and extension resources validated, not real runtime or Apple server acceptance. The candidates omit the live StoreKit product ID intentionally. No submission or release promotion. Preserve original receipts and distinguish source commit from later verifier commits. The next work is candidate integration testing, sandbox/capture verification, production schema review and actual StoreKit product/commerce acceptance.

## 2026-12-05 — integrated Mac export and Production Chrome routing

Integrated private macOS lane operation `clip_integrated_macos_candidate_20261205` passed at `c34159ef0a393b526f504da6dcaf206908a54f8c`, 0.1.0 (478), SHA256 `72e679eb9c827bdf83887ec756987f8fd6a6b58fc31e977464be5db8175a3e8e`. No uploads. Chrome host now supports explicit `--environment production` installation against the signed production bundle, using only the pre-existing macOS App Group and isolated CaptureInbox-Production, language and contact receipt. Development default remains unchanged. The host routes to ONE selected app; installation changes the Clip native host registration only on explicit request. The production sandbox reads group receipt evidence, not Chrome profile/private support files. A missing group or mismatched app fails closed, never falls back to daily storage. External host access to the OS-protected App Group, actual Chrome capture/registration, and runtime behavior are still unverified. No production host installation or permission grant is performed by fixture tests. Mac App Store distribution constraints for the separately installed native host must be reviewed before launch.

## 2026-12-05 — production permission and commerce boundary

Apple's current container guidance (https://developer.apple.com/documentation/xcode/protecting-local-app-data-using-containers) explains that on macOS 15+ a process outside an App Group may trigger user authorization when it accesses protected container data. Prior Chrome fixture success is not actual OS authorization. Do not grant broad disk access, bypass protections, or modify the live host during automated checks. The independent host installer must be reviewed against App Review Guidelines 2.4.5 and 2.5.2 before release; https://developer.apple.com/app-store/review/guidelines/. Preserve current daily Chrome routing pending explicit runtime acceptance. Screenshot adapter continues to require signed sandbox on-screen acceptance, not an automated capture of the user's desktop.

The owner-requested exact plain-text local Pro test marker is retained for development testing. Both the repository lookup and effective purchase-access computation compile out its authority when CLIP_CLOUDKIT_PRODUCTION is set. Production candidates without a real product remain Free; a configured production product requires verified StoreKit transaction evidence. The marker is not deleted or migrated; existing content stays readable. Validate both compile environments with separate synthetic fixture libraries. No live purchase, cloud account, or browser registration change.

## 2026-12-05 — required-reason privacy manifest (partial privacy gate)

Read-only source inventory `clip_privacy_source_audit_run_20261205` at `fa7cd18288df3681c5e64a0229f9f565b550383d` found app preference access, app-owned capture inbox timestamp sorting and local library lease fstat. The two systemUptime probes are DEBUG-only, not Release features; no direct disk-space or active-keyboard matches. Add the Production main-bundle required-reason resource on both platforms (macOS Contents/Resources, iOS app root). CA92.1 covers app-owned settings; C617.1 covers metadata in the app/group container. No required-reason usage found directly in the current extension source inventory; this is not a transitive binary audit. Package validation requires the exact reviewed manifest. Apple references: https://developer.apple.com/documentation/BundleResources/describing-use-of-required-reason-api and https://developer.apple.com/documentation/bundleresources/adding-a-privacy-manifest-to-your-app-or-third-party-sdk . Data collection and tracking declarations are intentionally not asserted by this required-reason-only change; review actual infrastructure logs, optional iCloud, remote media and user-selected Share URL network traffic before final privacy labels and full manifest. Do not upload or claim complete privacy compliance from source pattern matching. Existing previously exported candidates predate this resource and must not be substituted for a new acceptance build.
