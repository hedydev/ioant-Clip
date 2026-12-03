import Foundation

/// Lossless storage encoding, not an HTML parser or renderer. Extract only
/// canonical large base64 media payloads; all other bytes remain verbatim.
public struct ClipHTMLSegments: Codable, Equatable, Sendable {
    public struct Segment: Codable, Equatable, Sendable {
        public let asset: ClipAssetReference
        public let base64: Bool
    }
    public let segments: [Segment]
    public let byteCount: Int
    public var assets: Set<ClipAssetReference> { Set(segments.map(\.asset)) }

    private static let minimumPayload = 4096
    private static let maximumPayloads = 256
    private static let prefixes = ["data:image/", "data:video/", "data:audio/"].map { Array($0.utf8) }
    private static let marker = Array(";base64,".utf8)

    public static func extract(_ html: String, store: ClipAssetStore) throws -> Self? {
        let bytes = Array(html.utf8)
        var segments: [Segment] = []
        var start = 0, cursor = 0, extracted = 0
        func appendLiteral(_ end: Int) throws {
            if end > start {
                segments.append(Segment(asset: try store.put(Data(bytes[start..<end])), base64: false))
            }
        }
        while cursor < bytes.count, extracted < maximumPayloads {
            if cursor % 4096 == 0 { try Task.checkCancellation() }
            guard bytes[cursor] == 100,
                  let prefix = prefixes.first(where: { matches($0, in: bytes, at: cursor) }) else {
                cursor += 1
                continue
            }
            var headerEnd = cursor + prefix.count
            let subtypeStart = headerEnd
            while headerEnd < bytes.count, headerEnd - subtypeStart < 96, isMIME(bytes[headerEnd]) {
                headerEnd += 1
            }
            guard headerEnd > subtypeStart, matches(marker, in: bytes, at: headerEnd) else {
                cursor += 1
                continue
            }
            let payloadStart = headerEnd + marker.count
            var payloadEnd = payloadStart
            while payloadEnd < bytes.count, isBase64(bytes[payloadEnd]) { payloadEnd += 1 }
            cursor = payloadEnd
            guard payloadEnd - payloadStart >= minimumPayload,
                  (payloadEnd - payloadStart) % 4 == 0 else { continue }
            let encoded = Data(bytes[payloadStart..<payloadEnd])
            guard let binary = Data(base64Encoded: encoded),
                  binary.base64EncodedData() == encoded else { continue }
            // Keep the exact data URL header in the preceding literal.
            try appendLiteral(payloadStart)
            segments.append(Segment(asset: try store.put(binary), base64: true))
            start = payloadEnd
            extracted += 1
        }
        guard extracted > 0 else { return nil }
        try appendLiteral(bytes.count)
        return Self(segments: segments, byteCount: bytes.count)
    }

    public func restore(store: ClipAssetStore) throws -> String {
        guard byteCount >= 0, segments.count <= Self.maximumPayloads * 2 + 1,
              !segments.isEmpty else { throw ClipAssetStore.Failure.corruptAsset }
        var result = Data()
        result.reserveCapacity(min(byteCount, 32 * 1024 * 1024))
        for segment in segments {
            try Task.checkCancellation()
            let count = segment.asset.byteCount
            guard count >= 0, count <= Int64(byteCount - result.count) else {
                throw ClipAssetStore.Failure.corruptAsset
            }
            if segment.base64 {
                let availableGroups = Int64((byteCount - result.count) / 4)
                guard count / 3 + (count % 3 == 0 ? 0 : 1) <= availableGroups else { throw ClipAssetStore.Failure.corruptAsset }
            }
            let data = try store.data(for: segment.asset)
            let payload = segment.base64 ? data.base64EncodedData() : data
            guard payload.count <= byteCount - result.count else { throw ClipAssetStore.Failure.corruptAsset }
            result.append(payload)
        }
        guard result.count == byteCount, let html = String(data: result, encoding: .utf8) else {
            throw ClipAssetStore.Failure.corruptAsset
        }
        return html
    }

    private static func matches(_ pattern: [UInt8], in bytes: [UInt8], at offset: Int) -> Bool {
        guard offset >= 0, pattern.count <= bytes.count - offset else { return false }
        return bytes[offset..<(offset + pattern.count)].elementsEqual(pattern)
    }
    private static func isMIME(_ b: UInt8) -> Bool {
        (65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b) || [43,45,46].contains(b)
    }
    private static func isBase64(_ b: UInt8) -> Bool {
        (65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b) || b == 43 || b == 47 || b == 61
    }
}
