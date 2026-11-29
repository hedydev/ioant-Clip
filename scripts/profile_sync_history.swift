import Foundation

@main struct SyncProfile {
    static func main() throws {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ioant-Note/notes.json")
        let clock = ContinuousClock()
        var start = clock.now
        let local = try SQLiteNoteRepository.readSyncJournal(legacyURL: url)
        print("read_journal_seconds=\(start.duration(to: clock.now)) revision_count=\(local.revisions.count)")
        fflush(stdout)
        let simulatedRemote = Array(local.revisions.values)
        // No network or write: compare the old review budget and actual
        // iCloud budget using an identical locally loaded revision set.
        for (name, limits) in [("review", SyncLimits.review), ("icloud", SyncLimits.iCloud)] {
            start = clock.now
            do {
                let result = try SyncCycle.prepare(local: local, remote: simulatedRemote, limits: limits)
                print("budget=\(name) max_bytes=\(limits.totalBytes) simulated_no_change_prepare_seconds=\(start.duration(to: clock.now)) downloaded=\(result.downloaded) outgoing=\(result.plan.outgoing.count)")
            } catch SyncSessionError.historyLimit {
                print("budget=\(name) max_bytes=\(limits.totalBytes) simulated_no_change_prepare_seconds=\(start.duration(to: clock.now)) outcome=historyLimit")
            }
            fflush(stdout)
        }
    }
}
