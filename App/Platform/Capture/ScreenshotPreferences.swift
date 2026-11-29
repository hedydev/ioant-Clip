#if os(macOS)
import AppKit
import Carbon
import CoreGraphics
import SwiftUI

/// Registers only explicit screenshot combinations. No key event monitoring.
@MainActor final class ScreenshotShortcuts: ObservableObject {
    static let shared = ScreenshotShortcuts()
    enum Preset: String, CaseIterable, Identifiable {
        case disabled, command, control
        var id: String { rawValue }
        var modifiers: UInt32 {
            switch self {
            case .disabled: 0
            case .command: UInt32(cmdKey | shiftKey | optionKey)
            case .control: UInt32(controlKey | shiftKey | optionKey)
            }
        }
        var symbols: String {
            switch self {
            case .disabled: ""
            case .command: "⌥⇧⌘"
            case .control: "⌃⌥⇧"
            }
        }
    }
    private let defaults = ClipPreferencesScope.defaults
    @Published var preset: Preset {
        didSet {
            defaults.set(preset.rawValue, forKey: "ioant.clip.screenshot.shortcuts.v1")
            register()
        }
    }
    @Published private(set) var registered: Set<ScreenScreenshot.Mode> = []
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private var action: ((ScreenScreenshot.Mode) -> Void)?
    private static let signature: OSType = 0x434c4950 // CLIP
    private init() {
        preset = Preset(rawValue: defaults.string(forKey: "ioant.clip.screenshot.shortcuts.v1") ?? "") ?? .disabled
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
                    nil, UInt32(MemoryLayout<EventHotKeyID>.size), nil, &key)
                guard status == noErr, key.signature == 0x434c4950 else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<ScreenshotShortcuts>.fromOpaque(context).takeUnretainedValue()
                let index = Int(key.id) - 1
                Task { @MainActor in
                    guard ScreenScreenshot.Mode.allCases.indices.contains(index) else { return }
                    owner.action?(ScreenScreenshot.Mode.allCases[index])
                }
                return noErr
            }, 1, &type, context, &handler)
            guard status == noErr else { return }
        }
        register()
    }
    private func register() {
        for key in keys { UnregisterEventHotKey(key) }
        keys.removeAll()
        registered.removeAll()
        guard preset != .disabled, handler != nil else { return }
        let codes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3]
        for (index, mode) in ScreenScreenshot.Mode.allCases.enumerated() {
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index + 1))
            if RegisterEventHotKey(UInt32(codes[index]), preset.modifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr,
               let reference {
                keys.append(reference)
                registered.insert(mode)
            }
        }
    }
    func label(_ mode: ScreenScreenshot.Mode) -> String? {
        guard preset != .disabled, registered.contains(mode),
              let index = ScreenScreenshot.Mode.allCases.firstIndex(of: mode) else { return nil }
        return preset.symbols + String(index + 1)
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
                Picker(language.localized("screenshot.shortcuts.title"), selection: $shortcuts.preset) {
                    Text(language.localized("screenshot.shortcuts.disabled")).tag(ScreenshotShortcuts.Preset.disabled)
                    Text("⌥⇧⌘ 1 / 2 / 3").tag(ScreenshotShortcuts.Preset.command)
                    Text("⌃⌥⇧ 1 / 2 / 3").tag(ScreenshotShortcuts.Preset.control)
                }
                .pickerStyle(.menu)
                ForEach(ScreenScreenshot.Mode.allCases, id: \.self) { mode in
                    HStack {
                        Text(language.localized(mode.titleKey))
                        Spacer()
                        if let label = shortcuts.label(mode) { Text(verbatim: label).monospaced() }
                        else if shortcuts.preset != .disabled {
                            Text(language.localized("screenshot.shortcuts.conflict")).foregroundStyle(.secondary)
                        } else { Text("—").foregroundStyle(.secondary) }
                    }
                }
                ModalDescription(key: "screenshot.shortcuts.help")
            }
        }
        .task { refresh() }
        .onChange(of: phase) { _, value in if value == .active { refresh() } }
    }
    private func refresh() { authorized = CGPreflightScreenCaptureAccess() }
}

struct ClipMenuBarContent: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var language: LanguagePreferences
    let store: LibraryStore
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
