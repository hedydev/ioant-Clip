import Foundation
import SwiftUI
import OSLog

@MainActor final class LibraryStore: ObservableObject, SyncLibraryAccess {
    @Published private(set) var listRevision = 0
    @Published private(set) var enrollment: SyncEnrollment?
    @Published private(set) var tagCounts: [String: Int] = [:]
    @Published private(set) var totalCount = 0
    @Published private(set) var untaggedCount = 0
    @Published private(set) var syncConflictCount = 0
    var hasConflicts: Bool { syncConflictCount > 0 }
    @Published var error: LibraryIssue?
    @Published private(set) var libraryWriteBusy = false
    private var colors: [String: TagColor] = [:]
    private var repository: SQLiteNoteRepository?
    let url: URL
    var library: NoteLibrary { (try? repository?.snapshot()) ?? NoteLibrary() }
    var allTags: [String] { tagCounts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    @Published private(set) var revisionCount = 0
    func color(for tag: String) -> TagColor { colors[TagColor.key(tag)] ?? .gray }
    func loadNote(_ id: UUID) async throws -> Note? {
        guard repository != nil else { return nil }
        return try await databaseWork { [url] in
            try SQLiteNoteRepository.readNote(id, legacyURL: url)
        }
    }

    func loadPage(query: String, filter: TagFilter, after: SQLiteNoteRepository.Row?) async throws -> SQLiteNoteRepository.Page {
        try await databaseWork { [url] in
            try SQLiteNoteRepository.readPage(legacyURL: url, query: query, filter: filter, after: after, limit: 40)
        }
    }

    func loadSyncJournal() async throws -> SyncJournal {
        try await databaseWork(priority: .utility) { [url] in
            try SQLiteNoteRepository.readSyncJournal(legacyURL: url)
        }
    }

    func matchesFilter(_ filter: TagFilter, note id: UUID) async throws -> Bool {
        try await databaseWork { [url] in
            try SQLiteNoteRepository.matchesFilter(filter, note: id, legacyURL: url)
        }
    }

    private func databaseWork<Result: Sendable>(priority: TaskPriority = .userInitiated, _ work: @escaping @Sendable () throws -> Result) async throws -> Result {
        let task = Task.detached(priority: priority) {
            try Task.checkCancellation()
            return try work()
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func requireSyncAccount(_ account: SyncAccount) throws {
        guard let enrollment else { throw SyncSessionError.notEnrolled }
        guard enrollment.account == account else { throw SyncSessionError.accountMismatch }
        guard !enrollment.isPaused else { throw SyncSessionError.paused }
    }
    @Published private(set) var lastIncoming: UUID?
    #if os(macOS)
    func saveScreenshot(_ part: NotePart, title: String) async {
        if let id = await addClipAsync(part, title: title, waitForSlot: true) { lastIncoming = id }
    }
    #endif
    private var inboxHealth = InboxHealth()
    @Published private(set) var captureInboxIssue: String?
    private let inboxLogger = Logger(subsystem: "com.ioant.clip.capture", category: "inbox")
    init(url: URL = LibraryLocation.notesURL) {
        self.url = url
        do {
            let database = try SQLiteNoteRepository(legacyURL: url)
            try refresh(database)
            repository = database
        } catch { self.error = LibraryIssue("error.library.open", detail: error.localizedDescription) }
    }

    private func refresh(_ database: SQLiteNoteRepository) throws {
        let metadata = try database.metadata()
        if enrollment != metadata.enrollment { enrollment = metadata.enrollment }
        if tagCounts != metadata.tagCounts { tagCounts = metadata.tagCounts }
        if colors != metadata.colors { colors = metadata.colors }
        if syncConflictCount != metadata.conflictCount { syncConflictCount = metadata.conflictCount }
        if totalCount != metadata.totalCount { totalCount = metadata.totalCount }
        if untaggedCount != metadata.untaggedCount { untaggedCount = metadata.untaggedCount }
        if revisionCount != metadata.revisionCount { revisionCount = metadata.revisionCount }
        // Counts can stay identical after a real note edit. Do not infer
        // unchanged content from metadata equality.
        listRevision += 1
    }

    private func update<T>(_ mutation: (inout NoteLibrary) throws -> T) throws -> T {
        guard let repository else { throw SyncSessionError.persistenceFailed }
        var changed = false
        let result = try repository.modify { library in
            let previous = library
            let value = try mutation(&library)
            changed = previous != library
            return value
        }
        if changed { try refresh(repository) }
        return result
    }

    @discardableResult func change<T>(_ mutation: (inout NoteLibrary) -> T) -> T? {
        do {
            return try update { next in
                let previous = next
                let result = mutation(&next)
                try next.recordLocalChanges(from: previous)
                return result
            }
        } catch { self.error = LibraryIssue(error); return nil }
    }

    private func selectedMutation<Value>(_ operation: (SQLiteNoteRepository) throws -> SQLiteNoteRepository.MutationResult<Value>) -> Value? {
        guard let repository else { error = LibraryIssue(SyncSessionError.persistenceFailed); return nil }
        do {
            let result = try operation(repository)
            if result.changed {
                do { try refresh(repository) }
                catch {
                    captureRefreshPending = true
                    self.error = LibraryIssue(error)
                }
            }
            return result.value
        } catch { self.error = LibraryIssue(error); return nil }
    }

    func addClip(_ part: NotePart, title: String? = nil) -> UUID? {
        selectedMutation { try $0.addClip(part, title: title) } ?? nil
    }

    /// Complete a user-confirmed write even if the presenting view disappears.
    /// Each detached worker owns its connection; SQLite serializes transactions
    /// against the capture and sync writers. Refresh the latest metadata only
    /// after commit on the main actor, never publish an older worker snapshot.
    private func backgroundMutation<Value: Sendable>(waitForSlot: Bool = false, _ operation: @escaping @Sendable (SQLiteNoteRepository) throws -> SQLiteNoteRepository.MutationResult<Value>) async -> Value? {
        guard repository != nil else { error = LibraryIssue(SyncSessionError.persistenceFailed); return nil }
        // An already captured screenshot must not be discarded merely because
        // an edit started during interactive capture. Wait without blocking UI.
        if waitForSlot {
            while libraryWriteBusy {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return nil }
            }
        }
        guard !libraryWriteBusy else { error = LibraryIssue("error.library.busy"); return nil }
        libraryWriteBusy = true
        defer { libraryWriteBusy = false }
        do {
            let libraryURL = url
            let result = try await Task.detached(priority: .userInitiated) {
                let writer = try SQLiteNoteRepository.openExistingWriter(legacyURL: libraryURL)
                let result = try operation(writer)
                return (result.value, result.changed)
            }.value
            if result.1, let repository {
                do { try refresh(repository) }
                catch {
                    captureRefreshPending = true
                    self.error = LibraryIssue(error)
                }
            }
            return result.0
        } catch { self.error = LibraryIssue(error); return nil }
    }

    func addClipAsync(_ part: NotePart, title: String? = nil, waitForSlot: Bool = false) async -> UUID? {
        let result: UUID?? = await backgroundMutation(waitForSlot: waitForSlot) { try $0.addClip(part, title: title) }
        return result ?? nil
    }

    func editClip(_ id: UUID, title: String, tags: [String], colors: [String: TagColor], marker: ClipMarker?, expected: SQLiteNoteRepository.EditBaseline) async -> Bool {
        let result = await backgroundMutation { try $0.editClip(id, title: title, tags: tags, colors: colors, marker: marker, updateMarker: true, expected: expected) }
        if result == false { error = LibraryIssue("error.editor.stale") }
        return result == true
    }

    func appendTag(_ tag: String, to id: UUID) async -> Bool {
        let result = await backgroundMutation { try $0.appendTag(tag, to: id) }
        if result == false { error = LibraryIssue("error.editor.stale") }
        return result == true
    }

    func deleteClips(_ ids: Set<UUID>) async -> Bool {
        await backgroundMutation { try $0.deleteClips(ids) } == true
    }

    func insertParts(from source: UUID, into target: UUID, at position: Int, expected: [NotePart]) async -> Bool {
        let result = await backgroundMutation { try $0.insertParts(from: source, into: target, at: position, expected: expected) }
        if result == false { error = LibraryIssue("error.reader.partsChanged") }
        return result == true
    }
    func movePart(in target: UUID, from source: Int, to gap: Int, expected: [NotePart]) async -> Bool {
        let result = await backgroundMutation { try $0.movePart(in: target, from: source, to: gap, expected: expected) }
        if result == false { error = LibraryIssue("error.reader.partsChanged") }
        return result == true
    }
    func removePart(from target: UUID, at position: Int, expected: [NotePart]) async -> Bool {
        let result = await backgroundMutation { try $0.removePart(from: target, at: position, expected: expected) }
        if result == false { error = LibraryIssue("error.reader.partsChanged") }
        return result == true
    }

    func mergeClips(_ ids: Set<UUID>) async -> UUID? {
        let result: UUID?? = await backgroundMutation { try $0.mergeClips(ids) }
        if case .some(.none) = result { error = LibraryIssue("error.library.mergeChanged") }
        return result ?? nil
    }

    var syncSnapshot: NoteLibrary { library }

    func enrollSync(account: SyncAccount, replaceLocalHistory: Bool) throws {
        try update { try $0.enrollSync(account: account, replaceLocalHistory: replaceLocalHistory) }
    }

    func setSyncPaused(_ paused: Bool, account: SyncAccount) throws {
        try update { try $0.setSyncPaused(paused, account: account) }
    }

    func commitRemoteRevisions(_ revisions: [SyncRevision], account: SyncAccount) throws {
        try requireSyncAccount(account)
        try update { try $0.ingestSyncRevisions(revisions) }
    }

    func prepareSync(remote: [SyncRevision], account: SyncAccount, limits: SyncLimits) async throws -> SyncCycle.Preparation {
        try requireSyncAccount(account)
        let prepared = try await databaseWork(priority: .utility) { [url] in
            try SQLiteNoteRepository.prepareSync(legacyURL: url, remote: remote, account: account, limits: limits)
        }
        if prepared.downloaded > 0, let repository { try refresh(repository) }
        return prepared
    }

    func resolveConflict(_ key: SyncKey, revision: UUID) {
        do { try update { try $0.resolveSyncConflict(key, choosing: revision) } }
        catch { self.error = LibraryIssue(error) }
    }

    // One worker per library, even when multiple windows poll. The worker
    // outlives a window's polling task so a committed import is always
    // published to the UI, and a file is never removed before commit.
    private var captureDrainRunning = false
    private var captureRefreshPending = false

    func receivePendingCaptures() {
        guard repository != nil, !captureDrainRunning else { return }
        var pending: [(URL, InboxHealth.Source)] = []
        #if os(macOS)
        if inboxHealth.isDue(.local) {
            pending.append((url.deletingLastPathComponent().appending(path: "CaptureInbox"), .local))
        }
        #endif
        #if CLIP_CAPTURE_EXTENSIONS
        if !LibraryLocation.isCloudReview, inboxHealth.isDue(.shared) {
            if let inbox = SharedCaptureInbox.directory {
                pending.append((inbox, .shared))
            } else {
                updateInboxHealth(.shared, state: .unreadable(domain: "AppGroupUnavailable", code: 1))
            }
        }
        #endif
        guard !pending.isEmpty || captureRefreshPending else { return }
        captureDrainRunning = true
        let directories = pending
        let libraryURL = url
        Task {
            defer { captureDrainRunning = false }
            let outcomes = await Task.detached(priority: .utility) {
                directories.map { directory, source -> CaptureDrainOutcome in
                    do {
                        let result = try SQLiteNoteRepository.drainCaptureInbox(directory: directory, legacyURL: libraryURL)
                        return CaptureDrainOutcome(source: source, state: result.failures.isEmpty ? .healthy : .partial(result.failures.count), imported: result.imported)
                    } catch {
                        let failure = error as NSError
                        return CaptureDrainOutcome(source: source, state: .unreadable(domain: failure.domain, code: failure.code), imported: [])
                    }
                }
            }.value
            var newest: UUID?
            for outcome in outcomes {
                updateInboxHealth(outcome.source, state: outcome.state)
                if let id = outcome.imported.last { newest = id }
            }
            if newest != nil { captureRefreshPending = true }
            if captureRefreshPending, let repository {
                do {
                    try refresh(repository)
                    captureRefreshPending = false
                } catch {
                    self.error = LibraryIssue(error)
                }
            }
            if let newest { lastIncoming = newest }
        }
    }

    private struct CaptureDrainOutcome: Sendable {
        let source: InboxHealth.Source
        let state: InboxHealth.State
        let imported: [UUID]
    }

    private func updateInboxHealth(_ source: InboxHealth.Source, state: InboxHealth.State) {
        let changed = inboxHealth.update(source, state: state)
        if changed {
            // No capture title, URL, content, file name or account identifier in logs.
            switch state {
            case .healthy: inboxLogger.info("Inbox \(source.rawValue, privacy: .public) readable")
            case .partial(let count): inboxLogger.error("Inbox \(source.rawValue, privacy: .public) retained \(count, privacy: .public) failed files")
            case .unreadable(let domain, let code): inboxLogger.error("Inbox \(source.rawValue, privacy: .public) read failed \(domain, privacy: .public) \(code, privacy: .public)")
            }
        }
        let issue = inboxHealth.hasUnreadable ? "error.inbox.read" : (inboxHealth.hasPartial ? "error.inbox.partial" : nil)
        if captureInboxIssue != issue { captureInboxIssue = issue }
    }
    func importFile(_ fileURL: URL) async -> UUID? {
        // The security-scoped URL stays accessible through decode and commit.
        guard !libraryWriteBusy else { error = LibraryIssue("error.library.busy"); return nil }
        let access = fileURL.startAccessingSecurityScopedResource()
        defer { if access { fileURL.stopAccessingSecurityScopedResource() } }
        do {
            let capture = try await Task.detached(priority: .userInitiated) {
                let size = try fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= WebCapture.maxBytes else { throw WebCapture.ImportError.tooLarge }
                return try WebCapture.decode(Data(contentsOf: fileURL))
            }.value
            let id = await addClipAsync(capture.part, title: capture.title, waitForSlot: true)
            if capture.truncated == true, id != nil { error = LibraryIssue("error.capture.truncated") }
            return id
        } catch { self.error = LibraryIssue(error); return nil }
    }
}
