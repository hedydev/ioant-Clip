# ioant-Clip engineering entry

Product: local-first macOS/iOS rich-content notes, clipboard and browser capture, selection/page capture, note merging, tags, search and deletion. Preserve source fragments and user data. No automatic clipboard monitoring or cloud upload. User chooses capture explicitly. Browser captures are untrusted and must be rendered offline without script execution or network access.

Read .hero-skills.yaml and the pinned Hero staged execution and development governance before dependent work. Use the independently registered MCP project, exact committed source, deterministic scripts and durable receipts. Do not reset, stash, clean, switch branches, overwrite local edits or delete user data. Avoid running unrelated simulators. Tests that launch devices must track only their own UDIDs and clean up on all outcomes; do not shut down user-owned simulators.

Build: swift test; node --check BrowserExtension/Popup/popup.js; xcodegen generate; xcodebuild for macOS and generic iOS Simulator (no boot). See scripts/validate.sh. App release and physical-device installation are separate acceptance steps.

Current priority: modularization, internationalization (en, zh-Hans, zh-Hant, ja, ko), theme, native UI refinement, then cloud sync. Keep original SwiftUI navigation, sheets, gestures and native motion. Use current product IDs com.ioant.clip.macos / com.ioant.clip.ios and ClipCore. V2 storage replacement is explicitly authorized: no V1 schema compatibility or migration. Use a separate new data path and cloud namespace; do not delete existing test data or change product IDs. Preserve browser extension key and native messaging alias until V2 capture wiring is validated; repository/MCP binding changes are separate. See docs/STORAGE-V2.md. See docs/ROADMAP.md.

## Window and modal UI
Use `App/DesignSystem/Presentation/ClipSheet.swift` and `ModalScrollPage` for all feature sheets. Shared `PresentationMetrics` owns window/sheet sizes and margins; no per-feature arbitrary fixed modal sizes or macOS two-column Form for long content. Keep system sheet/navigation transitions and actions; let page content scroll and wrap. See docs/ARCHITECTURE.md.

## Media scope

Keep media capture metadata-only and playback/export native: embedded or stored files and safely observed direct media URLs. Otherwise show the source link. Enhanced video parsing/downloading and Media Engine/Server integration are paused; do not add external resolver processes, credentials or server dependencies to Clip unless the product owner reauthorizes that scope. See docs/MEDIA-DISCOVERY.md.

## Feature ownership and maintainability

Keep new code in its feature-owned directory, not in a catch-all folder or the application entry point. Mac and iOS share domain logic; isolate AppKit/UIKit/SafariServices/StoreKit adapters at the platform boundary. Put shared design tokens and reusable visual controls in DesignSystem; keep business decisions in their owning feature or ClipCore. Capture, library/navigation, reader, tags, commerce, persistence, sync, extension status and screenshot capture are separate responsibilities.

Review handwritten source files once they approach 400 lines; when a file exceeds roughly 600 lines or accumulates unrelated responsibilities, prefer a cohesive extraction before adding further unrelated behavior. These are review thresholds, not a mechanical line-count gate: generated bundles, localization catalogs, fixtures and cohesive algorithms are exceptions. Keep a single owner for database transactions, application state and purchase entitlements. Splitting files must not create duplicate stores, circular dependencies, or unsafe access to private storage. Keep platform-specific implementation out of the pure domain core.

Refactor in small independently tested commits. Preserve database schema, persisted keys, user data, bundle IDs, entitlement policy, browser extension identity, native navigation and ILS packaging. Document module ownership when moving code. Run core tests and affected feature regression tests, then build both Apple targets for shared-code changes. Do not report runtime or physical-device acceptance from compilation alone. See docs/ARCHITECTURE.md for the staged decomposition priorities.
