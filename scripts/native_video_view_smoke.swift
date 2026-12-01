import AppKit
import AVKit
import CoreVideo
import SwiftUI
import Foundation

/// Exercise the actual application view, not just AVAsset decoding.
/// This window is temporary and uses generated media only.
@main struct NativeVideoViewSmoke {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("clip-player-ui-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("fixture.mov")
        try await makeVideo(url)
        let player = AVPlayer(url: url)
        let root = NativeMediaPlayer(player: player, kind: .video, title: "Fixture")
        let host = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 420,height: 320), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = NSRect(x: 0,y: 0,width: 420,height: 320)
        defer {
            player.pause()
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        // A hidden window still forces SwiftUI to instantiate/layout its
        // platform view. Do not bring the test window to the user's desktop.
        host.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(10)
        var native: AVPlayerView?
        while Date() < deadline {
            host.layoutSubtreeIfNeeded()
            native = findPlayer(in: host)
            if native?.player === player, player.currentItem?.status == .readyToPlay { break }
            if player.currentItem?.status == .failed { throw player.currentItem?.error ?? NSError(domain: "NativeVideoSmoke", code: 1) }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let native, native.player === player, native.controlsStyle == .inline,
              player.currentItem?.status == .readyToPlay else { throw NSError(domain: "NativeVideoSmoke", code: 2) }
        player.play()
        let playDeadline = Date().addingTimeInterval(8)
        while player.currentTime().seconds < 0.15 && Date() < playDeadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard player.currentTime().seconds >= 0.15 else { throw NSError(domain: "NativeVideoSmoke", code: 3) }
        print("PASS: hosted NativeMediaPlayer instantiated AVPlayerView, native controls, playback advanced")
    }

    @MainActor static func findPlayer(in view: NSView) -> AVPlayerView? {
        if let player = view as? AVPlayerView { return player }
        for child in view.subviews {
            if let result = findPlayer(in: child) { return result }
        }
        return nil
    }

    static func makeVideo(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let width = 64, height = 64
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        guard writer.canAdd(input) else { throw NSError(domain: "FixtureWriter", code: 1) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "FixtureWriter", code: 2) }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess,
              let buffer else { writer.cancelWriting(); throw NSError(domain: "FixtureWriter", code: 3) }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            for y in 0..<height {
                for x in 0..<width {
                    let offset = y * rowBytes + x * 4
                    bytes[offset] = 50; bytes[offset+1] = 170; bytes[offset+2] = 220; bytes[offset+3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let deadline = Date().addingTimeInterval(12)
        for index in 0..<12 {
            while !input.isReadyForMoreMediaData && writer.status == .writing && Date() < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard input.isReadyForMoreMediaData,
                  adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 12)) else {
                writer.cancelWriting(); throw NSError(domain: "FixtureWriter", code: 4)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? NSError(domain: "FixtureWriter", code: 5) }
    }
}
