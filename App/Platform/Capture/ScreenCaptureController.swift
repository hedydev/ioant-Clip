#if os(macOS)
import AppKit
import Combine
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// One user-initiated system picker across all Clip windows. No polling or background capture.
@MainActor final class ScreenCaptureController: NSObject, ObservableObject, SCContentSharingPickerObserver {
    static let shared = ScreenCaptureController()
    @Published private(set) var isBusy = false
    private enum Phase { case idle, choosing, capturing }
    private var phase = Phase.idle
    private var completion: ((Result<NotePart, Error>?) -> Void)?

    func start(completion: @escaping (Result<NotePart, Error>?) -> Void) {
        guard phase == .idle else { return }
        self.completion = completion
        phase = .choosing
        isBusy = true
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleDisplay, .singleWindow]
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in
            guard self.phase == .choosing else { return }
            self.finish(nil)
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in
            guard self.phase == .choosing else { return }
            self.finish(.failure(error))
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard self.phase == .choosing else { return }
            self.phase = .capturing
            do {
                let configuration = SCStreamConfiguration()
                let scale = CGFloat(filter.pointPixelScale)
                configuration.width = Int((filter.contentRect.width * scale).rounded(.up))
                configuration.height = Int((filter.contentRect.height * scale).rounded(.up))
                try ScreenScreenshot.validateDimensions(width: configuration.width, height: configuration.height)
                configuration.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                let part = try await Task.detached(priority: .userInitiated) {
                    try ScreenScreenshot.validateDimensions(width: image.width, height: image.height)
                    let data = NSMutableData()
                    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                        throw ScreenScreenshot.Failure.invalidImage
                    }
                    CGImageDestinationAddImage(destination, image, nil)
                    guard CGImageDestinationFinalize(destination) else { throw ScreenScreenshot.Failure.invalidImage }
                    return try ScreenScreenshot.part(png: data as Data)
                }.value
                self.finish(.success(part))
            } catch {
                self.finish(.failure(error))
            }
        }
    }

    private func finish(_ result: Result<NotePart, Error>?) {
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        let callback = completion
        completion = nil
        phase = .idle
        isBusy = false
        callback?(result)
    }
}
#endif
