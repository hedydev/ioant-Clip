import Foundation
import CryptoKit

/// Display metadata only, never a source of cloud authorization.
struct CloudAccountHistory: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        let id: String
        var alias: String?
        var lastSeen: Date
        var estimatedBytes: Int64?
        var clipCount: Int?
        var measuredAt: Date?
    }
    private(set) var entries: [Entry] = []
    static func key(_ account: SyncAccount) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: (try? encoder.encode(account)) ?? Data()).map { String(format: "%02X", Int($0)) }.joined()
    }
    mutating func remember(_ account: SyncAccount, now: Date = Date()) {
        let id = Self.key(account)
        var entry = entries.first { $0.id == id } ?? .init(id:id,alias:nil,lastSeen:now,estimatedBytes:nil,clipCount:nil,measuredAt:nil)
        entry.lastSeen = now
        entries.removeAll { $0.id == id }
        entries.insert(entry, at: 0)
        if entries.count > 32 { entries.removeLast(entries.count - 32) }
    }
    mutating func rename(_ account: SyncAccount, alias: String) {
        guard let index = entries.firstIndex(where: { $0.id == Self.key(account) }) else { return }
        let value = String(alias.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        entries[index].alias = value.isEmpty ? nil : value
    }
    mutating func recordUsage(_ account: SyncAccount, bytes: Int64, count: Int, now: Date = Date()) {
        guard bytes >= 0, count >= 0 else { return }
        remember(account, now: now)
        entries[0].estimatedBytes = bytes
        entries[0].clipCount = count
        entries[0].measuredAt = now
    }
}
