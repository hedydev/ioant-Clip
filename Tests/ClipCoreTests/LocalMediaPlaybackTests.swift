import AVFoundation
import CoreVideo
import Foundation
import XCTest
@testable import ClipCore

final class LocalMediaPlaybackTests: XCTestCase {
    func testRealAudioAndVideoImportStorePlaybackAndCover() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip-local-media-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = root.appendingPathComponent("tone.wav")
        try makeWave().write(to: audio)
        let video = root.appendingPathComponent("sample.mov")
        try await makeVideo(video)
        let db = try ClipLocalRepository(root: root.appendingPathComponent("library"))
        for (source, isAudio) in [(audio, true), (video, false)] {
            guard case .media(let part, let title) = try LocalFileImport.prepare(source) else {
                return XCTFail("Selected file was not classified as native media")
            }
            let note = Note(title: title, parts: [part])
            try db.insert(note, mediaFiles: [0: source])
            let restored = try XCTUnwrap(db.note(note.id))
            let ref = try XCTUnwrap(restored.parts.first?.mediaFile)
            XCTAssertEqual(ref.filename, source.lastPathComponent)
            XCTAssertEqual(restored.media.first?.kind, isAudio ? .audio : .video)
            let file = try LocalMediaPlaybackFile(reference: ref, store: db.assets)
            XCTAssertEqual(file.url.lastPathComponent, source.lastPathComponent)
            XCTAssertEqual(try Data(contentsOf: file.url), try Data(contentsOf: source))
            let result = await LocalMediaPlayback.presentation(url: file.url, audio: isAudio)
            XCTAssertTrue(result.playable, "AVFoundation must recognize the real fixture")
            if !isAudio { XCTAssertNotNil(result.cover, "Native video frame must be available") }
            // Audio without embedded art deliberately uses the waveform placeholder.
            if isAudio { XCTAssertNil(result.cover) }
            let asset = AVURLAsset(url: file.url)
            let duration = try await asset.load(.duration)
            XCTAssertGreaterThan(duration.seconds, 0)
            print("LOCAL_MEDIA_NATIVE_PASS", title, "duration", duration.seconds, "cover", result.cover != nil)
        }
    }

    func testCorruptAudioIsNotAdvertisedAsPlayable() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data([1,2,3,4]).write(to: file)
        let result = await LocalMediaPlayback.presentation(url: file, audio: true)
        XCTAssertFalse(result.playable)
        XCTAssertNil(result.cover)
    }

    private func makeWave() -> Data {
        var data = Data()
        func ascii(_ value: String) { data.append(contentsOf: value.utf8) }
        func u16(_ value: UInt16) { var n = value.littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { var n = value.littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        let rate: UInt32 = 16_000
        let length = rate * 2
        ascii("RIFF"); u32(36 + length); ascii("WAVE")
        ascii("fmt "); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        ascii("data"); u32(length)
        for i in 0..<rate {
            let value = Int16(sin(Double(i) * 2 * .pi * 440 / Double(rate)) * 1000)
            u16(UInt16(bitPattern: value))
        }
        return data
    }

    private func makeVideo(_ url: URL) async throws {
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
