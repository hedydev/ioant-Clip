import Foundation

/// Metadata only: no clip IDs, bodies, sources, assets or account credentials.
public struct TagCatalogSnapshot: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public let name: String
        public let color: TagColor
        public init(id: UUID, name: String, color: TagColor) {
            self.id = id; self.name = name; self.color = color
        }
    }
    public let entries: [Entry]
    public let visible: [UUID]
    public init(entries: [Entry], visible: [UUID]) {
        self.entries = entries.sorted { $0.id.uuidString < $1.id.uuidString }
        self.visible = Array(Set(visible)).sorted { $0.uuidString < $1.uuidString }
    }
    public enum Failure: Error { case invalid, conflict, staleLocal }
    public func validate() throws {
        let ids = Set(entries.map(\.id))
        let names = Set(entries.map { TagColor.key($0.name) })
        guard entries.count <= 2000, ids.count == entries.count, names.count == entries.count,
              entries.allSatisfy({ !$0.name.isEmpty && $0.name == $0.name.trimmingCharacters(in:.whitespacesAndNewlines) && $0.name.utf8.count <= 1024 }),
              visible.count <= VisibleLibraryTags.limit, Set(visible).count == visible.count,
              Set(visible).isSubset(of:ids) else { throw Failure.invalid }
    }

    /// Three-way per-tag merge. A simultaneous incompatible edit is surfaced
    /// rather than silently discarding data. Independent fields can merge.
    /// On a first join, equal normalized names adopt the cloud stable ID.
    public static func merge(local: Self, remote: Self?, baseline: Self?) throws -> Self {
        try local.validate(); try remote?.validate(); try baseline?.validate()
        guard let remote else {
            guard baseline == nil else { throw Failure.conflict }
            return local
        }
        let base = baseline ?? Self(entries:[],visible:[])
        var l = Dictionary(uniqueKeysWithValues:local.entries.map { ($0.id,$0) })
        var localVisible = Set(local.visible)
        let r = Dictionary(uniqueKeysWithValues:remote.entries.map { ($0.id,$0) })
        let b = Dictionary(uniqueKeysWithValues:base.entries.map { ($0.id,$0) })
        // Devices with independent pre-sync tags can share a name. Do not
        // silently merge a rename of an already synchronized identity.
        for entry in local.entries where b[entry.id] == nil && r[entry.id] == nil {
            if let match = remote.entries.first(where: { TagColor.key($0.name) == TagColor.key(entry.name) }),
               b[match.id] == nil, l[match.id] == nil {
                l[entry.id] = nil
                l[match.id] = match
                if localVisible.remove(entry.id) != nil { localVisible.insert(match.id) }
            }
        }
        func field<T: Equatable>(_ local: T, _ remote: T, _ base: T) throws -> T {
            if local == remote { return local }
            if local == base { return remote }
            if remote == base { return local }
            throw Failure.conflict
        }
        var merged: [Entry] = []
        for id in Set(l.keys).union(r.keys).union(b.keys) {
            let lv=l[id], rv=r[id], bv=b[id]
            if lv == rv { if let lv { merged.append(lv) }; continue }
            if lv == bv { if let rv { merged.append(rv) }; continue }
            if rv == bv { if let lv { merged.append(lv) }; continue }
            if let lv, let rv, let bv {
                merged.append(Entry(id:id,name:try field(lv.name,rv.name,bv.name),color:try field(lv.color,rv.color,bv.color)))
            } else { throw Failure.conflict }
        }
        let remoteVisible=Set(remote.visible), baseVisible=Set(base.visible)
        var pins: [UUID] = []
        for tag in merged {
            let pin = try field(localVisible.contains(tag.id),remoteVisible.contains(tag.id),baseVisible.contains(tag.id))
            if pin { pins.append(tag.id) }
        }
        // The sidebar has a hard capacity; do not silently drop a pin.
        guard pins.count <= VisibleLibraryTags.limit else { throw Failure.conflict }
        let result = Self(entries:merged,visible:pins)
        do { try result.validate() } catch { throw Failure.conflict }
        return result
    }
}
