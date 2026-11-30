import Foundation

/// Logical V2 usage only; not iCloud account quota, provider billing or
/// physical reclaimed bytes. Historical receipts and CloudKit overhead are
/// excluded, so the total is an estimate rather than an upper bound.
public struct ClipCloudUsage: Equatable, Sendable {
    public let generation: UUID
    public let synchronizedClips: Int
    public let withdrawnClips: Int
    public let deletedClips: Int
    public let referencedAssetBytes: Int64
    public let retainedUnusedAssetBytes: Int64
    public let stagedAssetBytes: Int64
    public let remainingReservedAssetBytes: Int64
    public let currentEntryMetadataBytes: Int64
    public let logicalBudgetBytes: Int64?
    public let estimatedUsedBytes: Int64
    public let estimatedReservedTotalBytes: Int64
    /// Only candidates for future explicit GC. Never delete from this view.
    public let unusedAssets: Set<ClipAssetReference>

    public static func estimate(manifest: ClipCloudManifest, account: SyncAccount) throws -> Self {
        try estimate(control:.init(manifest:manifest,pending:nil),account:account)
    }

    static func estimate(control: ClipCloudV2Control, account: SyncAccount) throws -> Self {
        try control.validate(account:account)
        let manifest = control.manifest
        let live = Set(manifest.entries.values.flatMap { $0.payload?.assets ?? [] })
        let unused = Set(manifest.inventory.values).subtracting(live)
        let staged = control.pending?.staged ?? []
        let pendingPlan = try control.pending?.intent.plan(in:manifest)
        let outstanding = (pendingPlan?.uploads ?? []).subtracting(staged)
        func sum(_ values: [Int64]) throws -> Int64 {
            var total: Int64 = 0
            for value in values {
                guard value >= 0, value <= Int64.max-total else { throw ClipCloudPlanningError.sizeOverflow }
                total += value
            }
            return total
        }
        let liveBytes = try sum(live.map(\.byteCount))
        let unusedBytes = try sum(unused.map(\.byteCount))
        let stagedBytes = try sum(staged.map(\.byteCount))
        let remaining = try sum(outstanding.map(\.byteCount))
        let metadata = try sum(manifest.entries.values.map { Int64(try JSONEncoder().encode($0).count) })
        let used = try sum([liveBytes,unusedBytes,stagedBytes,metadata])
        let reserved = try sum([liveBytes,unusedBytes,stagedBytes,remaining,max(metadata,pendingPlan?.projectedMetadataBytes ?? metadata)])
        return .init(generation:manifest.generation,
                     synchronizedClips:manifest.entries.values.filter { $0.disposition == .synchronized }.count,
                     withdrawnClips:manifest.entries.values.filter { $0.disposition == .withdrawn }.count,
                     deletedClips:manifest.entries.values.filter { $0.disposition == .deleted }.count,
                     referencedAssetBytes:liveBytes,retainedUnusedAssetBytes:unusedBytes,
                     stagedAssetBytes:stagedBytes,remainingReservedAssetBytes:remaining,
                     currentEntryMetadataBytes:metadata,logicalBudgetBytes:manifest.policy.budgetBytes,
                     estimatedUsedBytes:used,estimatedReservedTotalBytes:reserved,
                     unusedAssets:unused)
    }
}
