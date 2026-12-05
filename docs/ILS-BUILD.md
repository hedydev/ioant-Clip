# ioant-Clip → ILS Build Profiles (2026-11-30)

## Scope and status

Clip is linked to the existing **Mac-local ILS** service (normally `http://127.0.0.1:8787`), using project ID **`ioant-clip`** and source directory `~/Documents/workspace/ioant-Clip`. ILS stores its administrator token, Apple Team selection, source binding, build jobs and published artifacts outside the Clip Git repository. Clip's `.ils/project.json` only declares its safe build lanes. No ILS daemon restart is required for manifest discovery/import.

The 2026-11-30 ILS registration was performed with the existing `ioant-localservice/scripts/import-ils-project.py` through the pinned Clip OpenClaw Mac project. It created the project, linked the source checkout and registered three Profiles without building, installing or launching an app. The archived result of this operation is `clip_ils_register_20261130_v1`. The offline script syntax/manifest safety suite passed six tests in `clip_ils_contract_20261130_v1`. **Real DMG/IPA export and device install have not yet been accepted.**

| ILS Profile | Entry command | Artifact | Expected signing |
| --- | --- | --- | --- |
| `macos-test` | `bash scripts/ils-build-macos.sh --test` | Apple Silicon DMG with `ioant-Clip-macOS.app` and Safari extension | ILS-selected Apple Development identity, same actual Team ID and authorized App Group/iCloud Development |
| `ios-simulator` | `bash scripts/ils-build-ios-simulator.sh` | ZIP containing `ioant-Clip-iOS.app` and Safari/Share extensions | local simulator-only ad-hoc signature; no Apple device provisioning |
| `ios-adhoc` | `bash scripts/ils-build-ios.sh --adhoc` | `release-testing` IPA with registered devices, signed main app and Safari/Share extensions | ILS-selected paid Apple Team; all three App IDs and profiles must authorize App Group and CloudKit |

**TestFlight, App Store, Production CloudKit, notarized/public DMG:** *not registered as available lanes*. The 1.0 launch freeze and `docs/RELEASE-READINESS.md` remain authoritative: no production promotion, public store submission or silent CloudKit environment switch without completing the product/credential/privacy/device acceptance gates.

## Packaging boundary

The root `project.yml` contains only the base app targets and **cannot be used alone** for a distributable Clip with Safari/Share capture. All three ILS entrypoints use the existing generator `scripts/prepare_capture_extensions.py` to produce the extension-enabled XcodeGen spec in ignored `GeneratedExtensions/`, temporarily copy that spec to an ignored unique `.clip-extension-build.*.yml` file, and build with XcodeGen. The temporary spec is removed on success/failure; the generated extension source and derived compiler cache are not user library content. The script refuses an already present temporary spec, avoiding interference with an active local build.

- macOS Internal Test builds a Release-configuration application, verifies Bundle ID, version/build, arm64, full Apple Development signature, team, embedded provisioning, App Group and CloudKit Development, Safari extension and icons/localization. It stages with `ditto`, creates a compressed DMG using `hdiutil create`, verifies the image, signs it with the selected Apple Development certificate, computes SHA-256 and writes `$ILS_OUTPUT_DIR/ils-result.json`. **No DMG attach, Finder automation, install, process relaunch, notarization or public Release is performed.**
- Simulator builds a Release-configuration `iphonesimulator` arm64 app with Safari/Share extensions and simulator-only signatures; it produces a self-contained ZIP and records a `ios-simulator` Build Job. A simulator app cannot be installed on a physical phone.
- iOS Ad Hoc builds a genuine `iphoneos` Release archive, exports with Xcode `release-testing` rather than `debugging`, validates the IPA's bundled main app, extensions, signatures, provisioning groups, device eligibility, app version and Team ID, and returns the IPA to ILS for normal Release/OTA management. The project script itself does **not** register devices, install, submit TestFlight, publish releases or contact the OTA Gateway. Xcode automatic provisioning may update signing profiles as requested by the selected build lane; it never intentionally invokes the separate automatic device-registration option.

## Browser extension packaging alongside the Apple clients

The Safari Web Extensions are **signed embedded .appex targets**, not independent Safari ZIPs. The extension-enabled XcodeGen project produces `com.ioant.clip.macos.safari` within the Mac `.app`, `com.ioant.clip.ios.safari` within the iOS `.app`, and `com.ioant.clip.ios.share` for iOS Share. The signed-app validator checks their versions, extension points, App Group authorization, signing and resources. Users must still enable Safari extensions in Safari / iOS settings; packaging cannot enable them.

The Chrome/Edge Manifest V3 extension is deliberately **not embedded as a Safari .appex**. During the **`macos-test`** package stage, `scripts/ils-package-chromium.py` builds a reproducible `ioant-Clip-Chromium-Extension.zip` with `manifest.json` at ZIP root, the existing public `key` (stable extension ID), locale files, icons and capture/popup modules. It refuses stale generated capture bundle code, missing icons and unexpected source file types, and does not bundle certificates or user data.

The **single ILS downloadable DMG** contains:

```text
ioant-Clip-macOS.app/             (signed main app; Safari extension embedded)
Applications -> /Applications
Chrome/
    ioant-Clip-Chromium-Extension/  (load unpacked; manifest.json at root)
    Install Browser Bridge.command  (double-click after installing App)
    README.txt
    Bridge/
        scripts/install_native_host.py
        NativeMessaging/host.py
        BrowserExtension/manifest.json
```

The exact ZIP copy is retained in that Build Job's `ILS_OUTPUT_DIR` for future multi-artifact support. **Current ILS `ils-result-v1` exposes only one primary build artifact, the DMG**, so do not assume the extra ZIP has an independent ILS download button. The unpacked folder inside the DMG is a load-unpacked extension, **not a signed CRX, Chrome Web Store submission or automatically updating Chrome install**.

After installing the main Mac application and copying the entire Chrome folder to a permanent location, users can enable Developer mode at `chrome://extensions` or `edge://extensions`, select **Load unpacked**, then optionally run the bundled `Chrome/Bridge/scripts/install_native_host.py` with `--app /Applications/ioant-Clip-macOS.app --browser both`. This opt-in installer registers per-user native messaging host entries and the exact public-key-derived extension origin; it is never executed by ILS, the DMG, or app launch. The current direct-save popup requires the bridge.

Chrome Web Store publishing, approved private-key CRX signing, browser-store automatic updates and separate multi-artifact ILS download UI are **not included in this work**. The existing native messaging alias is preserved. Actual browser enablement, bridge ping, captured page import and Safari extension activation remain device acceptance tests, not inferred from an archive verification.

## Important remaining CloudKit/extension gates

Clip's existing generated app and iOS extension spec currently hardcode the **Development** CloudKit environment (`Config/CloudKitExtensions.entitlements`, `Config/CloudKitReview-Info.plist`). This is correct for the existing signed daily Mac/device testing setup but is not evidence of production release readiness. An Ad Hoc export may need different distribution provisioning/CloudKit configuration; the verifier deliberately rejects a mismatched signed environment rather than claiming that a nonfunctional cloud-enabled IPA is ready. All main and extension profiles must authorize `group.com.ioant.clip`. User-owned test data, library databases and iCloud account data must never be wiped to solve a signing problem.

Actual next acceptance steps: run **macos-test** on the Mac, verify the DMG and icons; run **ios-simulator** without booting unrelated simulators; confirm Ad Hoc signing/profile/environment readiness before exporting a device IPA; install and verify on the intended iPhone/iPad only with specific authorization. Also verify Safari/Share capture, optional cloud, offline reading, screenshot permissions, localization, and user-data preservation on signed applications. Neither the six offline tests nor the ILS import proves these device behaviors.

## Local commands and provenance

Offline contract tests (no compile, install or upload):

```sh
cd ~/Documents/workspace/ioant-Clip
PYTHONDONTWRITEBYTECODE=1 python3 scripts/test_ils_integration.py
```

Repository-owned OpenClaw tasks:
- `.openclaw/tasks/clip-ils-package-contract.json` — offline contract/syntax.
- `.openclaw/tasks/clip-ils-register-local.json` — explicit ILS project/profile registration (already executed; do not replay for testing).
- `.openclaw/tasks/clip-ils-readback.json` — live read-only ILS project, source and Profile check.

For a deliberate manual re-import to a new Mac ILS installation, the project-specific `scripts/ils-register-project.sh` calls the installed ILS importer with `--dry-run` before the Clip-scoped import, requiring the local administrator credential; **do not invoke from an ILS build Profile**. It never imports the other projects or exposes a token in the build result.

Under ILS, select **ioant-Clip → Build → Profile**. An Apple Silicon Mac with Xcode, XcodeGen, necessary existing Apple Development identities, authorized profiles and network access to Apple's signing service as required is needed for signed builds. The Clip repository has separate Apple extension entitlements; the Mac and iOS Bundle IDs remain `com.ioant.clip.macos` and `com.ioant.clip.ios`.

## Internal test signing correction (2026-11-30)

The reported macOS ILS job failed in both the app and Safari target because automatic signing received a fully qualified manual certificate name. Xcode now receives the generic `Apple Development` identity class and the selected Team ID; the final bundle is still verified against the exact ILS-selected leaf identity, and the DMG is signed with that identity. No profiles or certificates are removed.

The reported iOS build 258 successfully archived and exported, but the exported binary's signed CloudKit environment was Production while the app declared Development. The actual embedded distribution profile authorizes both Development and Production. Local Xcode help confirms that distribution signing defaults to Production unless explicitly specified. The release-testing export options now explicitly request `iCloudContainerEnvironment=Development`. Final signed-entitlement verification remains strict. This change does not promote a schema or enable Production CloudKit. A fresh ILS build and installed-device verification remain required; unsupported profile combinations must fail rather than silently switch environments.

## macOS Internal Test architecture correction (2026-11-30)

Reported failure at source `83e0bae3027c0a33681ae6e5f0e947e16d3180b5`: Xcode completed the signed Release application build; the actual executable failed the strict arm64-only validation before DMG creation. The macOS Xcode invocation previously selected a generic destination without an explicit architecture. It now passes `ARCHS=arm64 ONLY_ACTIVE_ARCH=NO` and rejects an incompatible ILS architecture selection. Both the main executable and embedded Safari executable are checked with `lipo -archs`; failures report the actual architecture slices instead of concealing the discrepancy. Existing Apple Development automatic signing, team checks, App Group/CloudKit entitlements, browser packaging and iOS lanes remain unchanged.

Offline regression and one real ILS package-only acceptance are defined in `.openclaw/tasks/clip-ils-macos-arm64-acceptance.json`. The acceptance task first reads the cached failed binary if present, checks the current source binding and profile, and submits at most one new macos-test job; it does not install or launch an app, submit TestFlight, or publish a Release. Do not replay a submitted job after a timeout; reconcile the original job ID. Real build acceptance remains pending until its terminal receipt is verified.

## 2026-12-01 — Production configuration foundation (candidate only)

The owner approved staged Development/Production build separation. Default extension generation is still Development; the explicit `python3 scripts/prepare_capture_extensions.py --environment Production` generates a candidate spec with separate Info.plist and platform entitlements, same bundle IDs/container, Production-only Swift compilation flag and App Store update channels. The Mac candidate declares App Sandbox, outbound networking and user-selected file access. This is configuration, not proof of sandbox compatibility. Existing ILS entrypoints still generate Development only; no Production profile is advertised or registered yet.

Production runtime configuration rejects missing/mixed environment metadata and review/smoke flags. Its V2 library root is `ioant-Clip-V2-Production` with a separate preference suite and legacy/checkpoint directory. Development retains its existing paths. No automatic data migration or cloud enrollment. Shared extension inbox draining is deliberately disabled in the candidate until environment-scoped routing is verified: the current browser bridge and extensions share a Development-compatible inbox. Do not install the candidate over a daily app for testing. The same bundle IDs preserve the planned store identity but do not provide side-by-side installation.

Validation: `bash scripts/validate-production-configuration.sh` tests isolated generated specifications, two compiled Swift runtime variants with fixture bundles (stub transport; no cloud traffic), and existing ILS packaging regressions. Task: `.openclaw/tasks/clip-production-configuration.json`. A passing result does not prove signed Production entitlement/profile validity or actual sandbox behavior.

Next stages: implement a generic ILS package-only store-candidate lane (separate from upload and public release; no public download of unapproved archives), validate signed distribution profiles and Production metadata, finish sandbox/capture inbox/Chrome bridge compatibility, then audit/deploy CloudKit schema only with explicit approval and run device acceptance. TestFlight/App Store uploads remain disabled. Direct Developer ID release is optional. Keep internal profiles operational.

## 2026-12-01 — Simplified macOS Internal Test installer

The DMG now contains `Chrome/ioant-Clip-Chromium-Extension/` (already unpacked), `Chrome/Install Browser Bridge.command` and the portable Bridge scripts. Copy the entire Chrome folder to a permanent directory before loading. Double-click the command after installing the Mac app; it uses the same existing current-user bridge installer and `/usr/bin/python3`. No root access, automatic browser installation or user-data mutation during packaging. The reproducible ZIP remains a job-output companion, not a duplicate inside the DMG. Safari is still embedded in the signed app. Test the browser connection after manual installation; the load-unpacked extension is not a store-distributed CRX.

Prior ILS job `a7e19e91676d937d0f07745ebe4d3d4a` failed inside XcodeGen with `Couldn't find current username`. Resolve the actual noninteractive process user with `id -un` and export USER/LOGNAME before generating the project. No changes to the ILS service or certificates.

## Production export-only entrypoint (2026-12-01)

The registered production IDs are now generated separately from Development. `bash scripts/ils-build-store-candidate.sh macos-appstore` or `ios-appstore` implements the ILS Production `artifact-only` contract (PKG/IPA, post-export signature and embedded app validation, SHA-256). It fails unless the real job supplies matching Production environment, platform, lane, team, signing identity and source snapshot. No automatic provisioning updates, install, upload or release publication. Existing three profiles unchanged; the candidate lanes are not yet registered. Local profile inventory is read-only and does not certify signing. A missing or ambiguous signing asset requires separate review; actual signed export remains a future explicitly requested build. StoreKit product stays disabled. Chrome production bridge, real device capture and Production CloudKit remain acceptance gates.

### Production signing preflight — 2026-12-04

Before generating Xcode projects or archiving, the export-only entrypoint now requires locally discoverable, unexpired App Store provisioning profiles for the selected platform's main app, Safari extension and Share extension. Missing targets are reported by bundle identifier. This is a necessary local preflight, not proof of certificate/profile compatibility or final signed entitlements; the export verifier remains authoritative. No profile creation, upload, or publication is performed. Existing Development lanes are unchanged.

### Apple iCloud services profile wildcard

Read-only inspection on 2026-12-04 (operation `clip_cloudkit_auth_diag_run_20261204`) proved that both installed Store main-app profiles contain the exact Clip App Group and iCloud container, both Production and Development environment authorization, and scalar `com.apple.developer.icloud-services = "*"`. Apple TN2415 documents this exact profile form: https://developer.apple.com/library/archive/technotes/tn2415/_index.html . The preflight now accepts only that specific profile wildcard or an explicit CloudKit array. The final Store signature must still claim concrete CloudKit services without a wildcard and Production, the exact container and group; all extension isolation checks remain. No profile regeneration or portal change is required for this discrepancy. Actual signed archive and CloudKit runtime remain separate acceptance gates.

### Exact signing plan for private candidate exports

Archive/export now use an explicit per-platform manual signing plan derived from the installed, unexpired profiles. All three targets must share one exact certificate fingerprint that matches the ILS-selected identity name; ambiguity or missing profiles stops before XcodeGen. Both archive and export pin UUIDs and SHA-1 fingerprint; final validation checks each signed leaf certificate and embedded UUID. No Apple signing asset mutation. This is private export acceptance only: ILS UI registration remains gated on real export and sandbox/capture acceptance.

### Private candidate commerce isolation (2026-12-04)

Actual macOS archive and PKG export at `b91eb244` succeeded; validation correctly rejected a nonempty ClipStoreProductID from the current Production template. The private export lane now requests `--environment Production --store-candidate`, selecting a dedicated otherwise-identical Info.plist without the live product ID. Existing daily/test and ordinary Production templates are preserved. This is a private signing/sandbox candidate, not a paid-feature or launch acceptance build. The verifier still rejects any active product ID until explicit commercial acceptance. The result SHA-256 implementation also supports Xcode's Python 3.9 without hashlib.file_digest. Failed output remains private, unchanged, and must not be uploaded. No profile or Apple record mutation.

### 2026-12-05 — private macOS component export acceptance

Actual archive source `79b76177a907aae9ee7da20aa71d76bcb6e57ab7`, build 0.1.0 (472), ARM64; Xcode archive succeeded, Xcode export stalled during productbuild. After audited task recovery, operation `clip_store_component_fixed_verifier_20261205` passed all eight stages in 15.1s using the existing archive, separated productbuild and productsign, exact signed leaf and profile checks, package expansion, icons and localization. Result SHA256 `5f2b519ea48c67641427e47a4fff1198804309aa0754a44257aa2e2b82461764`. Private component PKG only: no ILS Release, Apple submission or runtime validation; StoreKit product disabled. The original timeout remains inconclusive and its receipt is preserved. New private iOS acceptance invokes the existing export-only lane with the exact iOS signing assets and unique output directory; it does not install or upload. Production ILS registration still requires signed artifact and runtime acceptance.

### 2026-12-05 — iOS private export and reusable Mac packaging

Operation `clip_private_ios_candidate_run_20261205` passed at `7ceeccdc97464a2bb83c8352926c4d4536f984f8`: iOS 0.1.0 (477), ARM64, exact App/Safari/Share distribution signing, Production CloudKit, App Group, localization (449 keys × 5) and icon verification. Export SHA256 `f9e7194623f720200bb14070e8dc2515460fec88b5128d07728254d74d982db4`. No upload/install. The shared export-only lane now uses the proven separated productbuild/productsign path for Mac and retains Xcode export for iOS. Each Mac job validates its own archive before component packaging, bounds component creation and installer signing, then verifies the signed PKG independently before generating ils-result. The historical recovery task remains an audit artifact, not a normal build entrypoint. Runtime sandbox, capture, production sync, real StoreKit and Apple validation remain distinct gates; production profiles not yet registered.

### 2026-12-06 — private commerce profiles

The exact verified 1.0.0 build 490 macOS PKG and iOS IPA at `b1fa6bf7` include the actual Pro product, and both receipts were independently checked by ILS. Two `commerce-validation` profiles are declared for local export only. The updated ILS selects a unique distribution certificate covering all declared targets, checks Apple and installed profiles, passes its fingerprint to Clip, and only accepts the separate private receipt with `publication_allowed=false`. Existing development profiles unchanged. The ILS service must run the updated code before these profiles are used; source registration is not a live daemon deployment. Real StoreKit, Production CloudKit, sandbox capture and TestFlight acceptance remain separate; no upload or public release.
