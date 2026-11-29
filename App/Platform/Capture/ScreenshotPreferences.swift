#if os(macOS)
import AppKit
import Carbon
import CoreGraphics
import SwiftUI

/// Registers only explicit screenshot combinations. The recorder uses a
/// temporary app-local event monitor while its settings window is active.
@MainActor final class ScreenshotShortcuts: ObservableObject {
    static let shared = ScreenshotShortcuts()
    private let defaults = ClipPreferencesScope.defaults
    private static let storageKey = "ioant.clip.screenshot.shortcuts.v2"
    @Published private(set) var settings: ScreenshotShortcutSettings
    @Published private(set) var registered: Set<ScreenScreenshot.Mode> = []
    @Published private(set) var issues: [ScreenScreenshot.Mode: String] = [:]
    @Published private(set) var recording: ScreenScreenshot.Mode?
    private var handler: EventHandlerRef?
    private var keys: [ScreenScreenshot.Mode: EventHotKeyRef] = [:]
    private var action: ((ScreenScreenshot.Mode) -> Void)?
    private var monitor: Any?
    private weak var recordingWindow: NSWindow?
    private static let signature: OSType = 0x434c4950

    private init() {
        let saved = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(ScreenshotShortcutSettings.self, from: $0) }
        settings = saved.flatMap { $0.valid ? $0 : nil } ??
            ScreenshotShortcutSettings(legacyPreset: defaults.string(forKey: "ioant.clip.screenshot.shortcuts.v1") ?? "disabled")
    }

    func configure(action: @escaping (ScreenScreenshot.Mode) -> Void) {
        self.action = action
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let context = Unmanaged.passUnretained(self).toOpaque()
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard status == noErr, key.signature == 0x434c4950 else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<ScreenshotShortcuts>.fromOpaque(context).takeUnretainedValue()
                let index = Int(key.id) - 1
                Task { @MainActor in
                    guard owner.recording == nil, ScreenScreenshot.Mode.allCases.indices.contains(index) else { return }
                    let mode = ScreenScreenshot.Mode.allCases[index]
                    guard owner.registered.contains(mode) else { return }
                    owner.action?(mode)
                }
                return noErr
            }, 1, &type, context, &handler)
            guard status == noErr else { return }
        }
        if recording == nil { registerAll() }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.storageKey) }
    }

    private func unregisterAll() {
        for key in keys.values { UnregisterEventHotKey(key) }
        keys.removeAll()
        registered.removeAll()
    }

    private static func systemBindings() -> [ScreenshotShortcut]? {
        var result: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&result) == noErr,
              let entries = result?.takeRetainedValue() as? [[String: Any]] else { return nil }
        return entries.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled] as? Bool == true,
                  let code = entry[kHISymbolicHotKeyCode] as? Int,
                  let mods = entry[kHISymbolicHotKeyModifiers] as? Int else { return nil }
            return ScreenshotShortcut(keyCode: UInt32(truncatingIfNeeded: code),
                                      modifiers: UInt32(truncatingIfNeeded: mods), keyLabel: "")
        }
    }

    private func issue(_ shortcut: ScreenshotShortcut, mode: ScreenScreenshot.Mode,
                       settings: ScreenshotShortcutSettings, system: [ScreenshotShortcut]?) -> String? {
        guard shortcut.valid else { return "screenshot.shortcuts.invalid" }
        if settings.conflicts(shortcut, excluding: mode) { return "screenshot.shortcuts.duplicate" }
        guard let system else { return "screenshot.shortcuts.checkUnavailable" }
        if system.contains(where: { $0.matches(shortcut) }) { return "screenshot.shortcuts.systemConflict" }
        return nil
    }

    private func register(_ mode: ScreenScreenshot.Mode, shortcut: ScreenshotShortcut) -> Bool {
        guard handler != nil, let index = ScreenScreenshot.Mode.allCases.firstIndex(of: mode) else { return false }
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: UInt32(index + 1))
        guard RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(),
                                  UInt32(kEventHotKeyExclusive), &reference) == noErr, let reference else { return false }
        keys[mode] = reference
        registered.insert(mode)
        return true
    }

    private func registerAll() {
        unregisterAll()
        issues = [:]
        guard settings.enabled else { return }
        let system = Self.systemBindings()
        for mode in ScreenScreenshot.Mode.allCases {
            guard let shortcut = settings.shortcut(for: mode) else { continue }
            if let problem = issue(shortcut, mode: mode, settings: settings, system: system) {
                issues[mode] = problem
            } else if !register(mode, shortcut: shortcut) {
                issues[mode] = "screenshot.shortcuts.conflict"
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        cancelRecording()
        settings.enabled = enabled
        persist()
        registerAll()
    }

    func reset() {
        cancelRecording()
        let previous = settings
        var proposed = ScreenshotShortcutSettings(legacyPreset: "command")
        proposed.enabled = previous.enabled
        settings = proposed
        registerAll()
        if proposed.enabled && registered.count != ScreenScreenshot.Mode.allCases.count {
            let failures = issues
            settings = previous
            registerAll()
            for (mode, issue) in failures { issues[mode] = issue }
        } else { persist() }
    }

    func beginRecording(_ mode: ScreenScreenshot.Mode) {
        cancelRecording()
        guard settings.enabled, let window = NSApp.keyWindow else { return }
        recordingWindow = window
        recording = mode
        issues[mode] = nil
        unregisterAll()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let active = self.recording else { return event }
            guard event.window === self.recordingWindow, NSApp.isActive else { return event }
            if event.isARepeat { return nil }
            if event.keyCode == UInt16(kVK_Escape) { self.cancelRecording(); return nil }
            let flags = event.modifierFlags
            var modifiers: UInt32 = 0
            if flags.contains(.command) { modifiers |= ScreenshotShortcut.command }
            if flags.contains(.shift) { modifiers |= ScreenshotShortcut.shift }
            if flags.contains(.option) { modifiers |= ScreenshotShortcut.option }
            if flags.contains(.control) { modifiers |= ScreenshotShortcut.control }
            let code = UInt32(event.keyCode)
            let special: [UInt32: String] = [
                UInt32(kVK_Space): "Space", UInt32(kVK_Return): "↩", UInt32(kVK_Tab): "⇥",
                UInt32(kVK_Delete): "⌫", UInt32(kVK_ForwardDelete): "⌦",
                UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
                UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓",
                UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3",
                UInt32(kVK_F4): "F4", UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6",
                UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8", UInt32(kVK_F9): "F9",
                UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12"
            ]
            let label = special[code] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
            let candidate = ScreenshotShortcut(keyCode: code, modifiers: modifiers, keyLabel: label)
            self.finishRecording(active, candidate: candidate)
            return nil
        }
    }

    private func stopMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        recordingWindow = nil
    }

    func cancelRecording() {
        guard recording != nil else { return }
        stopMonitor()
        registerAll()
    }

    private func finishRecording(_ mode: ScreenScreenshot.Mode, candidate: ScreenshotShortcut) {
        stopMonitor()
        if let problem = issue(candidate, mode: mode, settings: settings, system: Self.systemBindings()) {
            registerAll()
            issues[mode] = problem
            return
        }
        // Test registration before writing preferences. Restore the previous
        // complete configuration if the new key cannot be registered.
        let previous = settings
        settings.bindings[mode.rawValue] = candidate
        registerAll()
        if registered.contains(mode) { persist() }
        else {
            let problem = issues[mode] ?? "screenshot.shortcuts.conflict"
            settings = previous
            registerAll()
            issues[mode] = problem
        }
    }

    func label(_ mode: ScreenScreenshot.Mode) -> String? {
        guard settings.enabled, registered.contains(mode) else { return nil }
        return settings.shortcut(for: mode)?.label
    }
}

extension ScreenScreenshot.Mode {
    var titleKey: String {
        switch self {
        case .region: "library.screenshot.region"
        case .window: "library.screenshot.window"
        case .full: "library.screenshot.full"
        }
    }
    var icon: String {
        switch self {
        case .region: "crop"
        case .window: "macwindow"
        case .full: "display"
        }
    }
}

struct ScreenshotMenuItems: View {
    @EnvironmentObject private var language: LanguagePreferences
    @ObservedObject private var shortcuts = ScreenshotShortcuts.shared
    @ObservedObject private var capture = ScreenCaptureController.shared
    let action: (ScreenScreenshot.Mode) -> Void
    let settings: () -> Void

    var body: some View {
        ForEach(ScreenScreenshot.Mode.allCases, id: \.self) { mode in
            Button { action(mode) } label: {
                let title = language.localized(mode.titleKey)
                Label(shortcuts.label(mode).map { title + "    " + $0 } ?? title, systemImage: mode.icon)
            }
            .disabled(capture.isBusy)
        }
        Divider()
        Button(action: settings) {
            Label(language.localized("library.screenshot.settings"), systemImage: "gearshape")
        }
    }
}

struct ScreenshotSettingsView: View {
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var shortcuts = ScreenshotShortcuts.shared
    @State private var authorized = false
    var body: some View {
        ModalScrollPage {
            ModalSection(title: "screenshot.permission.title") {
                Label(language.localized(authorized ? "screenshot.permission.granted" : "screenshot.permission.denied"),
                      systemImage: authorized ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(authorized ? Color.green : Color.secondary)
                Button(language.localized("screenshot.permission.open")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button(language.localized("screenshot.permission.refresh")) { refresh() }
                ModalDescription(key: "screenshot.permission.help")
            }
            ModalSection(title: "screenshot.shortcuts.title") {
                Toggle(language.localized("screenshot.shortcuts.enabled"), isOn: Binding(
                    get: { shortcuts.settings.enabled },
                    set: { shortcuts.setEnabled($0) }
                ))
                ForEach(ScreenScreenshot.Mode.allCases, id: \.self) { mode in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(language.localized(mode.titleKey))
                            Spacer()
                            if shortcuts.recording == mode {
                                Button(language.localized("common.cancel")) { shortcuts.cancelRecording() }
                                Text(language.localized("screenshot.shortcuts.recording")).foregroundStyle(.secondary)
                            } else {
                                Button {
                                    shortcuts.beginRecording(mode)
                                } label: {
                                    Text(verbatim: shortcuts.settings.shortcut(for: mode)?.label ?? "—").monospaced()
                                }
                                .buttonStyle(.bordered)
                                .disabled(!shortcuts.settings.enabled)
                                if shortcuts.settings.enabled, shortcuts.recording == nil {
                                    Image(systemName: shortcuts.registered.contains(mode) ? "checkmark.circle" : "exclamationmark.circle")
                                        .foregroundStyle(shortcuts.registered.contains(mode) ? Color.green : Color.orange)
                                }
                            }
                        }
                        if let issue = shortcuts.issues[mode] {
                            Text(language.localized(issue)).font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                Button(language.localized("screenshot.shortcuts.reset")) { shortcuts.reset() }
                    .disabled(shortcuts.recording != nil)
                ModalDescription(key: "screenshot.shortcuts.help")
            }
        }
        .task { refresh() }
        .onChange(of: phase) { _, value in
            if value == .active { refresh() } else { shortcuts.cancelRecording() }
        }
        .onDisappear { shortcuts.cancelRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            shortcuts.cancelRecording()
        }
    }
    private func refresh() { authorized = CGPreflightScreenCaptureAccess() }
}

struct ClipMenuBarContent: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var language: LanguagePreferences
    let store: LocalLibraryStore
    var body: some View {
        Button(language.localized("menubar.open")) { showMain() }
        Divider()
        ScreenshotMenuItems(action: { mode in
            ScreenCaptureController.shared.capture(mode: mode, store: store, language: language)
        }, settings: { openWindow(id: "clip-screenshot-settings"); NSApp.activate(ignoringOtherApps: true) })
        Divider()
        Button(language.localized("menubar.quit")) { NSApp.terminate(nil) }
    }
    private func showMain() {
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.title == ClipPreferencesScope.windowTitle }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "clip-main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}
#endif
