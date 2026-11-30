import Foundation

/// Bound readback fan-out by count and aggregate advertised size. A single
/// oversized blob is verified alone, never omitted. Callers validate records.
enum ClipCloudVerificationBatch {
    static func plan(_ references: [ClipAssetReference], maxCount: Int = 8,
                     maxBytes: Int64 = 32 * 1024 * 1024) -> [[ClipAssetReference]] {
        precondition(maxCount > 0 && maxBytes > 0)
        var result: [[ClipAssetReference]] = []
        var batch: [ClipAssetReference] = []
        var bytes: Int64 = 0
        for ref in references.sorted(by: { $0.sha256 < $1.sha256 }) {
            let size = max(0, ref.byteCount)
            if !batch.isEmpty && (batch.count == maxCount || size > maxBytes - bytes) {
                result.append(batch)
                batch = []
                bytes = 0
            }
            batch.append(ref)
            bytes += size
            if bytes >= maxBytes || batch.count == maxCount {
                result.append(batch)
                batch = []
                bytes = 0
            }
        }
        if !batch.isEmpty { result.append(batch) }
        return result
    }
}
