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

    func start(mode: ScreenScreenshot.Mode, completion: @escaping (Result<NotePart, Error>?) -> Void) {
        guard !isBusy else { return }
        isBusy = true
        // Request only after the user explicitly chooses a screenshot action.
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            isBusy = false
            completion(.failure(CaptureError.permission))
            return
        }
        let wasHidden = NSApp.isHidden
        if !wasHidden { NSApp.hide(nil) }
        Task {
            // Allow the window server to finish hiding Clip before capture.
            try? await Task.sleep(for: .milliseconds(350))
            let result = await Task.detached(priority: .userInitiated) {
                Result { try Self.capture(mode) }
            }.value
            if !wasHidden {
                NSApp.unhide(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            isBusy = false
            switch result {
            case .success(let part): completion(part.map { .success($0) })
            case .failure(let error): completion(.failure(error))
            }
        }
    }

    /// Single capture and persistence path for the toolbar, menu bar and registered hotkeys.
    func capture(mode: ScreenScreenshot.Mode, store: LocalLibraryStore, language: LanguagePreferences) {
        guard !isBusy, !isSaving else { return }
        start(mode: mode) { result in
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
