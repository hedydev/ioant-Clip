#if !CLIP_CLOUDKIT_SMOKE && !CLIP_CLOUDKIT_SIM_SMOKE
import SwiftUI
import CloudKit
import Combine

@main struct ClipApp: App {
    @StateObject private var store = LocalLibraryStore()
    @StateObject private var language: LanguagePreferences
    @StateObject private var theme: ThemePreferences
    @StateObject private var updates = UpdateController()
    @StateObject private var purchase = ClipPurchaseController()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let defaults = ClipPreferencesScope.defaults
        let language = LanguagePreferences(defaults: defaults)
        let theme = ThemePreferences(defaults: defaults)
        _language = StateObject(wrappedValue: language)
        _theme = StateObject(wrappedValue: theme)
    }
    private var mainWindowTitle: String {
        #if os(macOS)
        ""
        #else
        ClipPreferencesScope.windowTitle
        #endif
    }
    var body: some Scene {
        WindowGroup(mainWindowTitle, id: "clip-main") {
            AppThemeScope(preferences: theme) {
                AppLocaleScope(preferences: language) { LibraryView().environmentObject(store).environmentObject(updates).environmentObject(purchase) }
            }
                .defaultAppStorage(ClipPreferencesScope.defaults)
                .onReceive(purchase.$access) { store.updatePurchaseAccess($0) }
                .task(id: store.permitsCloudActivation) {
                    if store.permitsCloudActivation, let account = store.activeCloudAccount {
                        _ = await store.verifyV2CloudAccount(account)
                    }
                }
                .task { await purchase.observeTransactions() }
                .task { await purchase.recoverUnfinishedTransactions() }
                .task(id: scenePhase) {
                    guard scenePhase == .active else { return }
                    await purchase.refreshEntitlements()
                    if let account = store.activeCloudAccount { _ = await store.verifyV2CloudAccount(account) }
                    while !Task.isCancelled {
                        await store.syncIndependentTags()
                        do { try await Task.sleep(for: .seconds(20)) } catch { break }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
                    store.cloudAccountDidChange()
                }
            #if os(macOS)
                .frame(minWidth: PresentationMetrics.mainMinimum.width, minHeight: PresentationMetrics.mainMinimum.height)
                .background(MainWindowSizing())
                .task { ScreenshotShortcuts.shared.configure { mode in ScreenCaptureController.shared.capture(mode: mode, store: store, language: language) } }
            #endif
                .task {
                    while !Task.isCancelled {
                        store.receivePendingCaptures()
                        do { try await Task.sleep(for: .seconds(1)) }
                        catch { break }
                    }
                }
        }
        #if os(macOS)
        .defaultSize(width: PresentationMetrics.mainDefault.width, height: PresentationMetrics.mainDefault.height)
        .windowResizability(.contentMinSize)
        #endif
        #if os(macOS)
        Window("library.screenshot.settings", id: "clip-screenshot-settings") {
            AppThemeScope(preferences: theme) {
                AppLocaleScope(preferences: language) { ScreenshotSettingsView() }
            }
        }
        .defaultSize(width: 520, height: 420)
        MenuBarExtra("ioant-Clip", image: "ClipMenuBarMark") {
            ClipMenuBarContent(store: store).environmentObject(language)
        }
        .menuBarExtraStyle(.menu)
        #endif
    }
}


#endif
