import Foundation
import CryptoKit

/// Fixed independent entry and inventory buckets. The small root is the
/// authoritative CAS record; each referenced page is verified by SHA-256.
/// No migration or automatic recreation of a missing/old root.
enum ClipCloudShards {
    static let maxPages = 32
    static let maxMutationBytes = 1536 * 1024
    static let maxMutationRecords = 80

    struct Descriptor: Codable, Equatable, Sendable {
        let sha256: String
        let bytes: Int
    }
    struct Root: Codable, Equatable, Sendable {
        let format: Int
        let account: SyncAccount
        let generation: UUID
        let policy: ClipCloudPolicy
        let pending: ClipCloudV2Control.Pending?
        let pages: [String:Descriptor]

        func validate(account expected: SyncAccount) throws {
            guard account == expected else { throw ClipCloudPlanningError.wrongAccount }
            guard format == 3, pages.count <= ClipCloudShards.maxPages else { throw ClipCloudV2Wire.Error.invalidRecord }
            for (name,descriptor) in pages {
                guard ClipCloudShards.validName(name), descriptor.bytes > 0,
                      descriptor.bytes <= ClipCloudV2Wire.maxMetadataBytes,
                      ClipCloudShards.validDigest(descriptor.sha256) else { throw ClipCloudV2Wire.Error.invalidRecord }
            }
        }
    }
    struct Page: Codable, Equatable, Sendable {
        let entries: [ClipCloudEntry]
        let assets: [ClipAssetReference]
    }
    struct Layout {
        let root: Root
        let rootBytes: Data
        let pages: [String:Data]
    }

    private static func validDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    private static func validName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        return bytes.count == 3 && (bytes[0] == 101 || bytes[0] == 97) && bytes[1] == 45 &&
            ((48...57).contains(bytes[2]) || (97...102).contains(bytes[2]))
    }
    static func entryPage(_ id: UUID) -> String { "e-" + String(id.uuidString.lowercased().prefix(1)) }
    static func assetPage(_ ref: ClipAssetReference) -> String { "a-" + String(ref.sha256.prefix(1)) }
    private static func digest(_ data: Data) -> String {
        SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }
    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(value)
        guard bytes.count <= ClipCloudV2Wire.maxMetadataBytes else { throw ClipCloudV2Wire.Error.metadataLimit }
        return bytes
    }
    static func layout(_ control: ClipCloudV2Control) throws -> Layout {
        let manifest = control.manifest
        try control.validate(account:manifest.account)
        let entries = Dictionary(grouping:manifest.entries.values,by:{ entryPage($0.id) })
        let inventory = Dictionary(grouping:manifest.inventory.values,by:{ assetPage($0) })
        var pages: [String:Data] = [:]
        for (name,values) in entries {
            pages[name] = try encode(Page(entries:values.sorted { $0.id.uuidString < $1.id.uuidString },assets:[]))
        }
        for (name,values) in inventory {
            pages[name] = try encode(Page(entries:[],assets:values.sorted { $0.sha256 < $1.sha256 }))
        }
        let descriptors = pages.mapValues { Descriptor(sha256:digest($0),bytes:$0.count) }
        let root = Root(format:3,account:manifest.account,generation:manifest.generation,policy:manifest.policy,
                        pending:control.pending,pages:descriptors)
        try root.validate(account:manifest.account)
        return Layout(root:root,rootBytes:try encode(root),pages:pages)
    }

    static func assemble(root: Root, pages: [String:Data], account: SyncAccount) throws -> ClipCloudV2Control {
        try root.validate(account:account)
        guard Set(root.pages.keys) == Set(pages.keys) else { throw ClipCloudV2Wire.Error.invalidRecord }
        var entries: [UUID:ClipCloudEntry] = [:]
        var inventory: [String:ClipAssetReference] = [:]
        for (name,descriptor) in root.pages {
            guard let bytes = pages[name], bytes.count == descriptor.bytes, digest(bytes) == descriptor.sha256 else {
                throw ClipCloudV2Wire.Error.invalidRecord
            }
            let page = try ClipCloudV2Wire.decode(Page.self,from:bytes)
            guard !page.entries.isEmpty || !page.assets.isEmpty else { throw ClipCloudV2Wire.Error.invalidRecord }
            for entry in page.entries {
                guard entryPage(entry.id) == name, entries.updateValue(entry,forKey:entry.id) == nil else {
                    throw ClipCloudV2Wire.Error.invalidRecord
                }
            }
            for asset in page.assets {
                guard assetPage(asset) == name, inventory.updateValue(asset,forKey:asset.sha256) == nil else {
                    throw ClipCloudV2Wire.Error.invalidRecord
                }
            }
        }
        let result = ClipCloudV2Control(manifest:.init(account:account,generation:root.generation,policy:root.policy,
                                                     entries:entries,inventory:inventory),pending:root.pending)
        try result.validate(account:account)
        return result
    }

    static func changedPages(prior: Layout, next: Layout) -> [String:Data] {
        next.pages.filter { prior.pages[$0.key] != $0.value }
    }
    static func removedPages(prior: Layout, next: Layout) -> Set<String> {
        Set(prior.pages.keys).subtracting(next.pages.keys)
    }
    static func validateMutation(prior: Layout, next: Layout, companionBytes: Int = 0,
                                 companionRecords: Int = 0) throws {
        let changed = changedPages(prior:prior,next:next)
        let removed = removedPages(prior:prior,next:next)
        let bytes = next.rootBytes.count + changed.values.reduce(0) { $0 + $1.count } + companionBytes
        guard bytes <= maxMutationBytes,
              1 + changed.count + removed.count + companionRecords <= maxMutationRecords else {
            throw ClipCloudV2Wire.Error.metadataLimit
        }
    }
}
