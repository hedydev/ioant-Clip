import ImageIO
import SwiftUI
import WebKit

#if os(macOS)
import AppKit
#endif

@MainActor final class MediaThumbnailStore: ObservableObject {
    private final class Entry {
        let image: CGImage?
        init(_ image: CGImage?) { self.image = image }
    }

    private let cache = NSCache<NSUUID, Entry>()
    private let decoder = MediaThumbnailDecoder()
    private let vectorRenderer = MediaVectorThumbnailRenderer()
    private var pendingVector: Task<CGImage?, Never>?
    private var generation = UUID()
    var isScrolling = false

    init() {
        cache.countLimit = 96
        cache.totalCostLimit = 16 * 1024 * 1024
    }

    /// A reader owns this store for the lifetime of its selected clip, not
    /// the lifetime of an individual tab. A changed fragment sequence
    /// invalidates old identifiers and in-flight results.
    func invalidate() {
        generation = UUID()
        cache.removeAllObjects()
        pendingVector?.cancel()
        isScrolling = false
    }

    func image(for id: UUID, media: NoteMedia) async -> CGImage? {
        let requestedGeneration = generation
        if let entry = cache.object(forKey: id as NSUUID) { return entry.image }
        guard let source = media.thumbnailSource, !Task.isCancelled else { return nil }
        let image: CGImage?
        if source.prefix(100).lowercased().hasPrefix("data:image/svg+xml") {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, generation == requestedGeneration else { return nil }
            if let entry = cache.object(forKey: id as NSUUID) { return entry.image }
            let previous = pendingVector
            let work = Task {
                _ = await previous?.value
                while isScrolling, !Task.isCancelled, generation == requestedGeneration {
                    try? await Task.sleep(for: .milliseconds(120))
                }
                guard !Task.isCancelled, generation == requestedGeneration else { return nil as CGImage? }
                if let entry = cache.object(forKey: id as NSUUID) { return entry.image }
                guard let html = media.thumbnailDocument else { return nil as CGImage? }
                return await vectorRenderer.image(for: html)
            }
            pendingVector = work
            image = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
        } else {
            image = await decoder.image(for: source)
        }
        guard !Task.isCancelled, generation == requestedGeneration, let image else { return nil }
        // A cancelled or timed-out WebKit render is transient; do not cache
        // a nil result and permanently hide the thumbnail for this clip.
        cache.setObject(Entry(image), forKey: id as NSUUID, cost: image.bytesPerRow * image.height)
        return image
    }
}

actor MediaThumbnailDecoder {
    func image(for source: String) -> CGImage? {
        guard !Task.isCancelled, let data = MediaData(url: source), data.mimeType.hasPrefix("image/"),
              let image = CGImageSourceCreateWithData(data.bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 320,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary)
    }
}

@MainActor final class MediaVectorThumbnailRenderer {
    private let coordinator = PreviewCoordinator()
    private lazy var view: WKWebView = {
        let view = previewWebView(coordinator)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 192)
        return view
    }()
    private var active: (id: UUID, result: CheckedContinuation<CGImage?, Never>)?
    private var timeout: Task<Void, Never>?

    func image(for html: String) async -> CGImage? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, active == nil else {
                    continuation.resume(returning: nil)
                    return
                }
                active = (id, continuation)
                coordinator.onLoad = { [weak self] success in
                    guard let self, self.active?.id == id else { return }
                    if success {
                        self.snapshot(id)
                    } else {
                        self.finish(id, image: nil)
                    }
                }
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { self?.finish(id, image: nil) }
                }
                coordinator.render(html, in: view, force: true)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(id, image: nil) }
        }
    }

    private func snapshot(_ id: UUID) {
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = 320
        view.takeSnapshot(with: config) { [weak self] image, _ in
            #if os(macOS)
            var bounds = CGRect(origin: .zero, size: image?.size ?? .zero)
            self?.finish(id, image: image?.cgImage(forProposedRect: &bounds, context: nil, hints: nil))
            #else
            self?.finish(id, image: image?.cgImage)
            #endif
        }
    }

    private func finish(_ id: UUID, image: CGImage?) {
        guard let active, active.id == id else { return }
        self.active = nil
        coordinator.onLoad = nil
        timeout?.cancel()
        timeout = nil
        if image == nil { view.stopLoading() }
        active.result.resume(returning: image)
    }
}

extension View {
    @MainActor @ViewBuilder
    func pauseVectorThumbnailsDuringScroll(_ thumbnails: MediaThumbnailStore) -> some View {
        if #available(macOS 15, iOS 18, *) {
            onScrollPhaseChange { _, phase in
                thumbnails.isScrolling = phase.isScrolling
            }
            .onDisappear { thumbnails.isScrolling = false }
        } else {
            self
        }
    }
}
