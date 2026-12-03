#if os(macOS)
import AppKit
import Combine
import CoreGraphics
import ImageIO

/// A user-initiated native screenshot, not a screen-sharing session.
/// Development builds use Apple's built-in screenshot executable; sandbox
/// distribution must separately validate this adapter and permission behavior.
@MainActor final class ScreenCaptureController: ObservableObject {
    static let shared = ScreenCaptureController()
    @Published private(set) var isBusy = false
    @Published private(set) var isSaving = false

    func start(mode: ScreenScreenshot.Mode, language: LanguagePreferences, completion: @escaping (Result<NotePart, Error>?) -> Void) {
        guard !isBusy else { return }
        isBusy = true
        // Request only after the user explicitly chooses a screenshot action.
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            isBusy = false
            completion(.failure(CaptureError.permission))
            return
        }
        let wasHidden = NSApp.isHidden
        Task {
            var outcome: Result<NotePart, Error>?
            repeat {
                if !NSApp.isHidden { NSApp.hide(nil) }
                // Allow the window server to finish hiding Clip before capture.
                try? await Task.sleep(for: .milliseconds(350))
                let result = await Task.detached(priority: .userInitiated) {
                    Result { try Self.capture(mode) }
                }.value
                switch result {
                case .failure(let error):
                    outcome = .failure(error)
                case .success(nil):
                    outcome = nil
                case .success(let part?):
                    // All three modes share this gate. The PNG is temporary
                    // memory only; nothing reaches the library before consent.
                    NSApp.unhide(nil)
                    NSApp.activate(ignoringOtherApps: true)
                    switch confirm(part, language: language) {
                    case .save: outcome = .success(part)
                    case .cancel: outcome = nil
                    case .retake: continue
                    case .invalid: outcome = .failure(ScreenScreenshot.Failure.invalidImage)
                    }
                }
                break
            } while true
            if wasHidden {
                if !NSApp.isHidden { NSApp.hide(nil) }
            } else {
                NSApp.unhide(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            isBusy = false
            completion(outcome)
        }
    }

    private enum Confirmation { case save, cancel, retake, invalid }

    /// Native selection remains Apple's trusted screenshot UI. Afterwards
    /// show the exact captured pixels with explicit save/cancel/retake actions.
    /// The confirmation is shared by every entry point and never writes data.
    private func confirm(_ part: NotePart, language: LanguagePreferences) -> Confirmation {
        guard let bytes = part.image, let image = NSImage(data: bytes),
              image.size.width > 0, image.size.height > 0 else { return .invalid }
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 800, height: 600)
        let maxWidth = min(560, max(160, screen.width - 100))
        let maxHeight = min(360, max(100, screen.height - 240))
        let scale = min(1, min(maxWidth / image.size.width, maxHeight / image.size.height))
        let preview = NSImageView(frame: NSRect(x: 0, y: 0,
            width: max(160, image.size.width * scale),
            height: max(80, image.size.height * scale)))
        preview.image = image
        preview.imageScaling = .scaleProportionallyDown
        preview.imageAlignment = .alignCenter
        let alert = NSAlert()
        alert.messageText = language.localized("library.screenshot.confirmTitle")
        alert.informativeText = language.localized("library.screenshot.confirmHint")
        alert.alertStyle = .informational
        alert.accessoryView = preview
        let save = alert.addButton(withTitle: language.localized("library.screenshot.confirmSave"))
        save.keyEquivalent = "\r"
        let cancel = alert.addButton(withTitle: language.localized("common.cancel"))
        cancel.keyEquivalent = "\u{1b}"
        let retake = alert.addButton(withTitle: language.localized("library.screenshot.retake"))
        retake.keyEquivalent = ""
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertThirdButtonReturn: return .retake
        default: return .cancel
        }
    }

    /// Single capture and persistence path for the toolbar, menu bar and registered hotkeys.
    func capture(mode: ScreenScreenshot.Mode, store: LocalLibraryStore, language: LanguagePreferences) {
        guard !isBusy, !isSaving else { return }
        start(mode: mode, language: language) { result in
            guard let result else { return }
            switch result {
            case .success(let part):
                self.isSaving = true
                let title = language.localized(mode.titleKey)
                Task {
                    defer { self.isSaving = false }
                    await store.saveScreenshot(part, title: title)
                }
            case .failure(let error):
                if let failure = error as? ScreenScreenshot.Failure, failure == .tooLarge {
                    store.error = LibraryIssue("error.screenshot.large")
                } else if let failure = error as? CaptureError, case .permission = failure {
                    store.error = LibraryIssue("screenshot.permission.denied")
                } else {
                    store.error = LibraryIssue("error.screenshot.failed", detail: error.localizedDescription)
                }
            }
        }
    }

    private enum CaptureError: LocalizedError {
        case permission, noOutput, process(Int32, String)
        var errorDescription: String? {
            switch self {
            case .permission: return "Screen capture permission not granted."
            case .noOutput: return "Screenshot did not create an image."
            case .process(let code, let message): return "Screenshot exited with status \(code): \(message)"
            }
        }
    }

    private nonisolated static func capture(_ mode: ScreenScreenshot.Mode) throws -> NotePart? {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("ClipScreenshot-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: directory) }
        let output = directory.appendingPathComponent("capture.png")
        let diagnostic = directory.appendingPathComponent("stderr")
        guard fm.createFile(atPath: diagnostic.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CaptureError.noOutput
        }
        let log = try FileHandle(forWritingTo: diagnostic)
        defer { try? log.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = mode.arguments + [output.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = log
        try process.run()
        process.waitUntilExit()
        try log.close()
        let reader = try FileHandle(forReadingFrom: diagnostic)
        defer { try? reader.close() }
        let message = String(decoding: try reader.read(upToCount: 2048) ?? Data(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !fm.fileExists(atPath: output.path) {
            // Escape leaves no output; do not confuse a reported process error with cancellation.
            if mode != .full, process.terminationReason == .exit,
               [Int32(0), Int32(1)].contains(process.terminationStatus), message.isEmpty { return nil }
            throw CaptureError.process(process.terminationStatus, message)
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw CaptureError.process(process.terminationStatus, message)
        }
        let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0 else { throw CaptureError.noOutput }
        guard size <= ScreenScreenshot.maxBytes else { throw ScreenScreenshot.Failure.tooLarge }
        guard let source = CGImageSourceCreateWithURL(output as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else {
            throw ScreenScreenshot.Failure.invalidImage
        }
        try ScreenScreenshot.validateDimensions(width: width, height: height)
        return try ScreenScreenshot.part(png: Data(contentsOf: output), region: mode == .region)
    }
}
#endif
