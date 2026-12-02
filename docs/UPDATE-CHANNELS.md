# Version updates

The official read-only public feed is `https://clip.ioant.com/updates.json`. The website's `Website/updates.json` is intentionally empty until a release is actually available. No fake releases, internal artifacts or private OTA credentials are published there.

## Client behavior

The client checks only while its main window is active, starting after ten seconds; one automatic attempt per 24 hours, including failures. Manual check is available in Settings. No notifications outside the app, automatic installation, app restart, library access or telemetry. Settings shows the installed version and build, compatible newer version and five-language notes. Mac sidebar reminder and mobile settings dot appear only for a validated compatible newer release. Snooze 24h or ignore the exact release; next version remains eligible.

App Store builds use the official public feed with the appropriate mac-app-store / ios-app-store channel. Verified destinations open apps.apple.com App Store product links on explicit click. Apple handles installation; no self-updater for store builds. Mac direct downloads, TestFlight and any privately distributed updates remain separate channels; no direct installer is enabled.

## Build metadata and isolation

The extension generator reads marketing version and default build from project.yml, rather than maintaining duplicate constants. Daily development builds pass an explicit internal channel (macos-test, ios-simulator or ios-adhoc), the official endpoint and a Git commit-count build number. App and embedded extensions are verified together. The official feed does not advertise internal releases, so daily clients can test checking without a false update. ILS internal packaging keeps its existing explicit CLIP_ILS_UPDATE_FEED_URL override and separate lane; never publish test artifacts publicly. ILS uses its supplied build number or commit count. Public store versions compare marketing versions; internal versions also compare build number when marketing versions match.

## Publication gate

The website package validates schemaVersion 1, unique public channels, numeric versions, positive builds, compatible minimumOS, HTTPS destinations, five localized notes, and a 128 KiB bound. App Store product URLs require a numeric Apple app ID. mac-direct links must remain on the official host. Actual App Store availability, verified artifact, release notes and product link must be confirmed before adding any nonempty record. A local package/export or development build is not a public release. The feed is not a download manifest for silent installation. Keep the approved publication process and atomic website deployment; no DNS or Caddy changes are needed.

Public release, official product URLs, pricing and production device acceptance remain separate gates.
