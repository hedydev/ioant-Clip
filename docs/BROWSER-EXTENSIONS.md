# Browser and share extensions

## Platform policy
- macOS: retain existing Chrome extension and key; add Safari Web Extension.
- iOS/iPadOS: Safari Web Extension for page/selection/answer capture; Chrome and other apps through Share Extension (only supplied text, URL, image or supported attachments; never promise DOM access).
- Extension settings list only applicable local capabilities. Distinguish bundled target, Safari system enablement, native host registration, last confirmed bridge communication and actual website authorization. No private Chrome profile scraping or automatic enablement.
- Safari macOS queries SFSafariExtensionManager.stateOfSafariExtension; iOS 26.2+ uses stateOfExtension; older iOS requires manual confirmation or a future shared receipt. Share sheet visibility isn't a global enabled flag. Chrome ping is diagnostic only, no page read, inbox write or app launch.
- Native share and Safari extensions use an App Group durable inbox, never modify notes.json directly. Main app imports using existing CaptureInbox and then existing consent-bound cloud sync. Keep review lanes isolated. No automatic clipboard/background browser collection.

## Registered Apple configuration (signed builds verified)
App Group group.com.ioant.clip; target identifiers com.ioant.clip.macos.safari, com.ioant.clip.ios.safari, com.ioant.clip.ios.share. Existing team and registered identifiers verified in signed builds. Attach group to both main App IDs and the new extension IDs. Preserve CloudKit entitlements on daily main targets; extensions use only required sandbox/group capabilities. Do not apply main app CloudKit Info.plist or entitlements globally to extension targets. Signed builds must verify each embedded extension and group. The daily signed builds now include all applicable extension targets.
 
## Delivery stages
1. Platform-specific settings and Chrome contact diagnostic.
2. Shared inbox writer and main app integration, Share Extension with explicit save, app group verification.
3. Safari adapter/targets sharing existing capture engine, capability detection for screenshot and clipboard APIs.
4. Real Chrome/Safari/share capture acceptance and signed daily app builds.

## ILS packaging: Safari inside App, Chrome as companion ZIP (2026-11-30)

The `ioant-clip` macOS Internal Test Profile now runs the extension-enabled XcodeGen build, verifies signed `com.ioant.clip.macos.safari` inside the main `.app`, and places a separate, stable-ID Manifest V3 Chrome/Edge ZIP plus an opt-in Native Messaging bridge under the DMG's `Chrome/` directory. The ZIP is also retained in the same ILS Build Job output for eventual multi-artifact download support; **the current ILS Build Job offers the DMG as its primary downloadable artifact**. No auto-install, Chrome profile changes, Chrome Web Store publishing, `.crx` signing or Safari enablement occurs as a result of packaging.

The iOS Ad Hoc IPA embeds `com.ioant.clip.ios.safari` and `com.ioant.clip.ios.share`, not a Chrome extension. Browser UI enablement, protected page permissions, Native Messaging connectivity and actual capture/inbox import require separate on-device testing. An unpacked Chrome extension can be loaded from the included ZIP after extraction and its bridge registered deliberately; see `docs/ILS-BUILD.md` and the package's `Chrome/README.txt`.

## Signed daily extension build
After both macOS and iOS signed extension builds passed, the daily Mac launcher targets CloudKitCaptureExtensions. The previous CloudKitDevelopment daily bundle is an explicitly recognized predecessor, with a verified backup and unchanged enrollment required at activation. `scripts/cloudkit/build_signed_development_mac.sh` now builds the extension-enabled artifact; unsigned regression remains separate. Simulator support uses its own extension artifact and verifies embedded entitlements before installation. No legacy user data is moved or deleted.

## Capture diagnostics and shared input
Safari ping records device-local activity without reading the page or creating a clip. A successful queue records only source, activity and timestamp; the share extension records only after explicit save. The settings page distinguishes these historical receipts from Safari's current enablement. Share accepts up to four supplied representations of text/HTTP(S) URLs and one image, de-duplicates repeated values, and rejects unsupported input rather than silently dropping it. The Chrome/Safari popup disables unsupported screenshot and clipboard actions. Synthetic protocol and import tests use a temporary library and never write the daily iCloud library. Actual browser permission and UI interaction remain separate acceptance gates.

## Inbox failure handling
Each capture inbox maintains independent retry and health state. Background errors surface as a non-modal status and retry at 15-second intervals rather than interrupting the user every second. Failed payloads are retained; only successfully saved captures are removed. The macOS signed entitlement must be authorized by its embedded provisioning profile for protected group access; verify both main and extension profiles. An existing development profile without group authorization may run the UI hotfix but is explicitly not considered full capture authorization.

Apple's provisioned `group.` entitlement requires `REGISTER_APP_GROUPS=YES` with automatic signing to refresh older macOS provisioning profiles. The generated extension project now explicitly sets this for its own targets. Verify embedded profile authorization separately from the signed entitlement; never revoke or delete unrelated profiles. See https://developer.apple.com/documentation/xcode/accessing-app-group-containers.

## Page layout v2
Preserve CSS clipping, wrapping, font and layout properties; omit tiny clipped accessibility-only labels, preserve safe inert form control geometry without typed values, and reconstruct literal generated text/decorative pseudo-elements. Do not inject original stylesheets or scripts. New whole-page text uses the filtered capture tree. Existing captures remain unchanged; recapture for the improved representation. Chrome and WebKit geometry regressions validate layout, not merely HTML presence. Live complex websites and remote webfonts can still differ from their original pixels; viewport snapshot remains the pixel-faithful alternative.


## Chromium action-popup latency — upstream investigation (2026-12-03)

Owner reports several seconds before any popup frame appears, including after reloading 0.4.16. On this Mac, Chrome 158.0.8127.89 was read from the application bundle. Chrome's actual profile registration could not be read because macOS denied access; do not bypass that protection. The independently installed Safari extension was verified at 0.4.14 before the 0.4.16 rebuild. This is not proof that Safari has the reported problem.

The 0.4.14 isolated Chrome action-popup fixture observed 1693/1081/480 ms menu detection with a simulated 2500 ms connection reply. Matched follow-up with 0.4.15 observed menu-ready marks 239–554 ms from open request; static no-script controls took 408–510 ms to be observed by CDP. These are isolated headless browser measurements, not physical mouse-to-screen measurements. The 0.4.16 popup preserves the static shell, single async entry, inline logo/CSS and nonblocking optional bridge checks. Layout and function regressions passed. User reports that the visible delay persists.

Upstream Chromium issue https://issues.chromium.org/issues/549552319 describes action-popups delayed 2–60 s on macOS, including a permission-free minimal reproduction. Reports identify renderer priority and recurring symptoms in the Chrome 158 series. This is a strong matching hypothesis, not conclusive proof for this user's exact browser process. Do not repeatedly redesign the popup, keep the renderer artificially alive, request extra host permissions or change browser security flags in the application.

Temporary operator troubleshooting only: after saving active work and fully quitting Chrome, launch via Terminal:
```sh
open -na "Google Chrome" --args --enable-features=PMLoadingPageVoter --restore-last-session
```
This is the Chromium issue's suggested feature trial, not a guaranteed fix. It is not a persisted setting and may change browser resource use. Quit and restart normally to remove it. No auto-restart, profile modification, automatic launch flag or global OS change is performed by Clip. Validate actual toolbar response in the user's session; compare other extensions and Safari. If confirmed, track the upstream browser fix separately from Clip's release gate.

The isolated diagnostic `scripts/measure-action-popup.mjs --loading-page-voter` applies this exact flag only to a temporary Chrome profile. The fixed comparison task measures both default and flagged launches; no user's browser windows or data are accessed. Do not claim a successful workaround until the actual user session is checked.

### Owner live retest and isolation correction

The owner reloaded 0.4.16, restarted Chrome using PMLoadingPageVoter, and still saw the delay. Other extensions open normally. Do not attribute this case to the upstream issue alone. The earlier fixture replaced the real worker and removed nativeMessaging, so it did not test real worker cold-start behavior. 0.4.17 separates Chromium menu open from native messaging: no eager native probe, no tab activation probe, only periodic alarm or explicit refresh; the popup reads a narrow extension-local health/language cache. The storage permission is used only for those fields, never page/clip data. The first alarm is scheduled after 30 seconds; manual refresh checks immediately. Stale health is not shown as connected. Safari retains its separate deferred check path. The owner's actual toolbar timing remains the acceptance gate.
