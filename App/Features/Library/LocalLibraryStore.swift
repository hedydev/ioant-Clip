import Foundation
import SwiftUI
import OSLog
import CloudKit

/// Daily V2 app: local storage is authoritative. The old cloud test lane is
/// not instantiated by this store, even on signed builds.
@MainActor final class LocalLibraryStore: ObservableObject {
    @Published private(set) var listRevision = 0
    @Published private(set) var tagCounts: [String:Int] = [:]
    @Published private(set) var tagDefinitions: [ClipLocalRepository.TagDefinition] = []
    @Published private(set) var totalCount = 0
    @Published private(set) var purchaseAccess: ClipPurchasePolicy.Access =
        Bundle.main.object(forInfoDictionaryKey: "ClipStoreProductID") as? String == "com.ioant.clip.pro.lifetime" ? .unverified : .free
    @Published private(set) var localProTestEnabled = false
    private var signedPurchaseAccess: ClipPurchasePolicy.Access =
        Bundle.main.object(forInfoDictionaryKey: "ClipStoreProductID") as? String == "com.ioant.clip.pro.lifetime" ? .unverified : .notConfigured
    var localClipLimit: Int? { ClipPurchasePolicy.maximumLocalClips(for: purchaseAccess) }
    var customTagLimit: Int? { ClipPurchasePolicy.maximumCustomTags(for: purchaseAccess) }
    var customTagLimitReached: Bool { customTagLimit.map { tagDefinitions.count >= $0 } ?? false }
    var permitsMarkers: Bool { ClipPurchasePolicy.permitsMarkers(for: purchaseAccess) }
    var permitsCloudActivation: Bool { ClipPurchasePolicy.permitsCloudActivation(for: purchaseAccess) }
    var localClipLimitReached: Bool { localClipLimit.map { totalCount >= $0 } ?? false }
    @Published private(set) var captureWaitingForSpace = false
    func updatePurchaseAccess(_ access: ClipPurchasePolicy.Access) {
        signedPurchaseAccess = access
        applyEffectivePurchaseAccess()
    }
    private func applyEffectivePurchaseAccess() {
        #if CLIP_CLOUDKIT_PRODUCTION
        // Public Store builds must never grant Pro from local clip content.
        let access: ClipPurchasePolicy.Access = signedPurchaseAccess == .notConfigured ? .free : signedPurchaseAccess
        #else
        let access: ClipPurchasePolicy.Access = localProTestEnabled ? .pro : (signedPurchaseAccess == .notConfigured ? .free : signedPurchaseAccess)
        #endif
        guard purchaseAccess != access else { return }
        purchaseAccess = access
        if !permitsCloudActivation { verifiedCloudAccount = nil }
        // Do not alter the existing account binding or initiate any upload.
        // Pending captures remain intact and can be imported after space is freed.
        if !localClipLimitReached { captureWaitingForSpace = false }
    }
    @Published private(set) var untaggedCount = 0
    @Published private(set) var lastIncoming: UUID?
    @Published private(set) var libraryWriteBusy = false
    @Published private(set) var captureInboxIssue: String?
    @Published var error: LibraryIssue?
    @Published private(set) var cleanupScheduled = false
    @Published private(set) var activeCloudAccount: SyncAccount?
    // Session-only identity evidence; a saved binding alone is not a connection.
    @Published private(set) var verifiedCloudAccount: SyncAccount?
    var cloudConnected: Bool {
        permitsCloudActivation && cloudAvailable && activeCloudAccount != nil && activeCloudAccount == verifiedCloudAccount
    }
    @Published private(set) var cloudBusy = false
    struct CloudActivity: Equatable, Sendable {
        let clipID: UUID
        let stage: ClipCloudActivityStage
        let started: Date
    }
    @Published private(set) var cloudActivity: CloudActivity?
    private func showCloudActivity(_ id: UUID, _ stage: ClipCloudActivityStage) {
        guard cloudBusy else { return }
        let start = cloudActivity?.clipID == id ? cloudActivity?.started ?? Date() : Date()
        cloudActivity = .init(clipID:id,stage:stage,started:start)
    }
    private func clearCloudActivity() { cloudActivity = nil }
    @Published private(set) var cloudUsage: ClipCloudUsage?
    @Published private(set) var cloudIssue: String?
    @Published private(set) var tagSyncBusy = false
    @Published private(set) var tagSyncIssue: String?
    private struct TagCheckpoint: Codable {
        let account: SyncAccount
        let snapshot: TagCatalogSnapshot
    }
    private static let visibleTagsKey = "ioant.clip.library.visibleTags.v1"
    private var cloudTransport: CloudKitV2TransactionTransport?
    private var cloudAccountEpoch = 0
    private var cloudIdentityCheck = 0
    @Published private(set) var cloudAccountHistory = CloudAccountHistory()

    private func saveCloudAccountHistory() {
        if let data = try? JSONEncoder().encode(cloudAccountHistory) {
            ClipPreferencesScope.defaults.set(data, forKey: "ioant.clip.cloud.accountHistory.v1")
        }
    }
    private func rememberCloudAccount(_ account: SyncAccount) {
        cloudAccountHistory.remember(account)
        saveCloudAccountHistory()
    }
    private func recordCloudUsage(_ usage: ClipCloudUsage, account: SyncAccount) {
        guard activeCloudAccount == account else { return }
        cloudUsage = usage
        cloudAccountHistory.recordUsage(account, bytes: usage.estimatedUsedBytes, count: usage.synchronizedClips)
        saveCloudAccountHistory()
    }
    func renameCloudAccount(_ account: SyncAccount, alias: String) {
        guard activeCloudAccount == account else { return }
        cloudAccountHistory.rename(account, alias: alias)
        saveCloudAccountHistory()
    }
    /// Suspend authorization; retain local clips and account-scoped queue.
    /// Requests already submitted remotely require reconciliation.
    func cloudAccountDidChange() {
        guard cloudAvailable else { return }
        cloudAccountEpoch += 1
        verifiedCloudAccount = nil
        tagSyncIssue = nil
        cloudTransport = nil
        cloudUsage = nil
        guard activeCloudAccount != nil || cloudBusy else { return }
        do {
            try repository?.setActiveCloudAccount(nil)
            cloudIssue = "sync.v2.accountMismatch"
        } catch { cloudIssue = "sync.v2.cloudError" }
        activeCloudAccount = nil
        listRevision += 1
    }

    /// Only explicitly configured Development or Production lanes may construct a native
    /// V2 provider. Never call the legacy transport or enroll at launch.
    var cloudAvailable: Bool {
        #if CLIP_CLOUDKIT_DEVELOPMENT || CLIP_CLOUDKIT_PRODUCTION
        CloudKitReviewConfiguration.current() != nil
        #else
        false
        #endif
    }

    private func v2Transport() throws -> CloudKitV2TransactionTransport {
        guard cloudAvailable, let config = CloudKitReviewConfiguration.current() else {
            throw ClipCloudQueueError.inactiveAccount
        }
        if let cloudTransport { return cloudTransport }
        let created = CloudKitV2TransactionTransport(containerIdentifier:config.container,environment:config.environment)
        cloudTransport = created
        return created
    }

    private func tagCatalogSnapshot(_ definitions: [ClipLocalRepository.TagDefinition]) -> TagCatalogSnapshot {
        let pref = ClipPreferencesScope.defaults.string(forKey:Self.visibleTagsKey) ?? ""
        let keys = Set(VisibleLibraryTags.resolve(pref,available:allTags).map(TagColor.key))
        return TagCatalogSnapshot(entries:definitions.map { .init(id:$0.id,name:$0.name,color:$0.color) },
                                  visible:definitions.filter { keys.contains(TagColor.key($0.name)) }.map(\.id))
    }

    /// Foreground-only metadata sync, independently of explicit clip upload.
    /// No network work when disconnected, no overlapping syncs, no automatic
    /// retry of ambiguous writes without a fresh read/change-tag.
    func syncIndependentTags() async {
        guard cloudConnected, !cloudBusy, !tagSyncBusy, !libraryWriteBusy,
              let account = activeCloudAccount, let repository else { return }
        tagSyncBusy = true
        defer { tagSyncBusy = false }
        let epoch = cloudAccountEpoch
        let key = "ioant.clip.tagCatalog.checkpoint.v1." + CloudAccountHistory.key(account)
        let defaults = ClipPreferencesScope.defaults
        do {
            let original = tagCatalogSnapshot(try repository.tagDefinitions())
            let checkpoint = try defaults.data(forKey:key).map { try JSONDecoder().decode(TagCheckpoint.self,from:$0) }
            guard checkpoint == nil || checkpoint?.account == account else { throw TagCatalogSnapshot.Failure.invalid }
            let next = try await v2Transport().syncTagCatalog(account:account,local:original,baseline:checkpoint?.snapshot)
            guard !Task.isCancelled, cloudConnected, activeCloudAccount == account, cloudAccountEpoch == epoch,
                  !libraryWriteBusy, !cloudBusy else { return }
            guard try tagCatalogSnapshot(repository.tagDefinitions()) == original else { return }
            if next != original {
                guard try repository.applyTagCatalog(expected:original.entries,next:next,account:account) else { return }
                let pins = Set(next.visible)
                defaults.set(VisibleLibraryTags.preference(for:Set(next.entries.filter { pins.contains($0.id) }.map { TagColor.key($0.name) })),forKey:Self.visibleTagsKey)
                try refresh(repository)
            }
            defaults.set(try JSONEncoder().encode(TagCheckpoint(account:account,snapshot:next)),forKey:key)
            tagSyncIssue = nil
        } catch TagCatalogSnapshot.Failure.conflict {
            if activeCloudAccount == account, cloudAccountEpoch == epoch { tagSyncIssue = "tags.syncConflict" }
        } catch {
            if !Task.isCancelled, activeCloudAccount == account, cloudAccountEpoch == epoch { tagSyncIssue = "tags.syncFailed" }
        }
    }

    /// Read-only identity check, invoked when the storage page opens.
    /// Never changes enrollment or accesses the cloud catalog.
    func verifyV2CloudAccount(_ expected: SyncAccount) async -> String {
        guard cloudAvailable, activeCloudAccount == expected else { return "sync.v2.accountUnverified" }
        cloudIdentityCheck += 1
        let check = cloudIdentityCheck
        let epoch = cloudAccountEpoch
        do {
            let current = try await v2Transport().identity()
            guard !Task.isCancelled, activeCloudAccount == expected,
                  epoch == cloudAccountEpoch, check == cloudIdentityCheck else { return "sync.v2.accountUnverified" }
            if current == expected {
                verifiedCloudAccount = expected
                rememberCloudAccount(expected)
                return "sync.v2.accountVerified"
            }
            cloudAccountDidChange()
            return "sync.v2.accountMismatch"
        } catch {
            if !Task.isCancelled, activeCloudAccount == expected,
               epoch == cloudAccountEpoch, check == cloudIdentityCheck {
                verifiedCloudAccount = nil
            }
            return "sync.v2.accountUnverified"
        }
    }

    /// Called only after explicit consent; does not enumerate or upload clips.
    func connectV2Cloud() async {
        guard permitsCloudActivation else { cloudIssue = "settings.purchase.cloudRequired"; return }
        guard cloudAvailable, !cloudBusy, let repository else { return }
        cloudBusy = true
        cloudIssue = nil
        defer { cloudBusy = false }
        let epoch = cloudAccountEpoch
        do {
            let transport = try v2Transport()
            let account = try await transport.identity()
            guard permitsCloudActivation, epoch == cloudAccountEpoch else { throw ClipCloudQueueError.inactiveAccount }
            _ = try await transport.initializeNewZone(account:account)
            try Task.checkCancellation()
            guard try await transport.identity() == account, permitsCloudActivation, epoch == cloudAccountEpoch else { throw ClipCloudQueueError.inactiveAccount }
            try repository.setActiveCloudAccount(account)
            activeCloudAccount = account
            verifiedCloudAccount = account
            cloudIdentityCheck += 1
            rememberCloudAccount(account)
            cloudUsage = nil
            listRevision += 1
            let usage = try await transport.usage(account:account)
            guard activeCloudAccount == account, epoch == cloudAccountEpoch else { return }
            recordCloudUsage(usage, account:account)
        } catch {
            cloudIssue = "sync.v2.cloudError"
        }
    }

    /// Pause clears only the active authorization; queue, clips and cloud
    /// data are retained. No provider call or implicit remote deletion.
    func pauseV2Cloud() {
        guard !cloudBusy, let repository else { return }
        do {
            try repository.setActiveCloudAccount(nil)
            cloudAccountEpoch += 1
            verifiedCloudAccount = nil
            activeCloudAccount = nil
            cloudUsage = nil
            cloudIssue = nil
            listRevision += 1
        } catch { cloudIssue = "sync.v2.cloudError" }
    }

    func refreshV2CloudUsage() async {
        guard !cloudBusy, let account = activeCloudAccount, cloudAvailable else { return }
        cloudBusy = true
        cloudIssue = nil
        defer { cloudBusy = false }
        do {
            let transport = try v2Transport()
            let worker = try ClipCloudMaintenanceWorker(root:root,transport:transport)
            let usage = try await worker.usage(account:account)
            recordCloudUsage(usage, account:account)
        } catch {
            cloudUsage = nil
            cloudIssue = "sync.v2.cloudError"
        }
    }

    enum CloudClipAction: Equatable, Sendable { case publish, withdraw }

    struct CloudConfirmation: Sendable {
        let account: SyncAccount
        let action: CloudClipAction
        let selections: [ClipLocalRepository.CloudSelection]
        var restores: Bool {
            action == .publish && selections.contains { selection in
                switch selection.state {
                case .withdrawn,.deleted: true
                default: false
                }
            }
        }
    }

    struct CloudBatchSummary: Equatable, Sendable {
        var completed = 0
        var skipped = 0
        var unconfirmed = 0
        var notProcessed = 0
    }
    @Published private(set) var cloudBatchSummary: CloudBatchSummary?
    func clearCloudBatchSummary() { cloudBatchSummary = nil }

    func loadCloudStates(_ ids: [UUID], account: SyncAccount) async throws -> [UUID:ClipCloudLocalState] {
        try await read { db in
            guard try db.activeCloudAccount() == account else { throw ClipCloudQueueError.inactiveAccount }
            var states: [UUID:ClipCloudLocalState] = [:]
            for id in ids {
                try Task.checkCancellation()
                states[id] = try db.cloudState(account:account,clipID:id)
            }
            return states
        }
    }

    func prepareCloudConfirmation(_ action: CloudClipAction, ids: Set<UUID>) async -> CloudConfirmation? {
        guard action != .publish || permitsCloudActivation else { cloudIssue = "settings.purchase.cloudRequired"; return nil }
        guard cloudAvailable, !cloudBusy, let account = activeCloudAccount else { return nil }
        do {
            let snapshots = try await read { try $0.cloudSelections(account:account,ids:ids) }
            guard activeCloudAccount == account, !cloudBusy else { return nil }
            return .init(account:account,action:action,selections:snapshots)
        } catch {
            cloudIssue = "sync.v2.cloudError"
            return nil
        }
    }

    func performCloudClipAction(_ confirmation: CloudConfirmation) async {
        let account = confirmation.account
        guard confirmation.action != .publish || permitsCloudActivation else { cloudIssue = "settings.purchase.cloudRequired"; return }
        guard cloudAvailable, !cloudBusy, activeCloudAccount == account else {
            cloudIssue = "sync.v2.cloudError"
            return
        }
        cloudBusy = true
        cloudIssue = nil
        cloudBatchSummary = nil
        var summary = CloudBatchSummary(notProcessed:confirmation.selections.count)
        defer {
            clearCloudActivity()
            cloudBusy = false
            cloudUsage = nil
            cloudBatchSummary = summary
            listRevision += 1
        }
        do {
            let transport = try v2Transport()
            let worker = try ClipCloudDispatchWorker(root:root,transport:transport)
            for selection in confirmation.selections {
                if confirmation.action == .publish && !permitsCloudActivation { cloudIssue = "settings.purchase.cloudRequired"; break }
                try Task.checkCancellation()
                summary.notProcessed -= 1
                do {
                    let item = try await read { db in
                        try db.enqueueConfirmedCloudSelection(account:account,selection:selection,
                            publish:confirmation.action == .publish,allowRestore:confirmation.restores)
                    }
                    guard let item else { summary.skipped += 1; continue }
                    showCloudActivity(selection.id,.checking)
                    defer { clearCloudActivity() }
                    let result = try await worker.dispatch(account:account,id:item.id) { [weak self] stage in
                        await self?.showCloudActivity(selection.id,stage)
                    }
                    guard result == .acknowledged else {
                        summary.unconfirmed += 1
                        cloudIssue = "sync.v2.reconcileNeeded"
                        break
                    }
                    summary.completed += 1
                } catch {
                    summary.unconfirmed += 1
                    throw error
                }
            }
        } catch {
            cloudIssue = "sync.v2.cloudError"
        }
    }

    func loadCloudQueue(account: SyncAccount) async throws -> [ClipLocalRepository.CloudQueueRow] {
        try await read { try $0.cloudQueue(account:account,limit:40) }
    }

    enum QueueAction: Sendable {
        case resume, check, cancelLocal, fence
        var title: String {
            switch self {
            case .resume: "sync.v2.resumePending"
            case .check: "sync.v2.reconcile"
            case .cancelLocal,.fence: "sync.v2.cancelPending"
            }
        }
        var message: String {
            switch self {
            case .resume: "sync.v2.resumeConsent"
            case .check: "sync.v2.checkConsent"
            case .cancelLocal: "sync.v2.cancelLocalConsent"
            case .fence: "sync.v2.fenceConsent"
            }
        }
    }

    enum QueueResult: Sendable {
        case committed, cancelled, unresolved
        var key: String {
            switch self {
            case .committed: "sync.v2.queueCommitted"
            case .cancelled: "sync.v2.queueCancelled"
            case .unresolved: "sync.v2.reconcileNeeded"
            }
        }
    }

    func performQueueAction(account: SyncAccount, expected: ClipLocalRepository.CloudQueueRow,
                            action: QueueAction) async -> QueueResult? {
        guard cloudAvailable, !cloudBusy, activeCloudAccount == account else { return nil }
        cloudBusy = true
        cloudIssue = nil
        defer {
            clearCloudActivity()
            cloudBusy = false
            cloudUsage = nil
            listRevision += 1
        }
        do {
            if case .cancelLocal = action {
                let cancelled = try await read { try $0.cancelConfirmedUndispatchedCloudIntent(account:account,expected:expected) }
                return cancelled ? .cancelled : nil
            }
            let current = try await read { try $0.cloudQueueItem(account:account,id:expected.id) }
            guard current == expected else { throw ClipCloudQueueError.staleLocalClip }
            let worker = try ClipCloudDispatchWorker(root:root,transport:try v2Transport())
            let result: ClipCloudDispatchWorker.Result
            switch action {
            case .resume:
                guard expected.kind != .publish || permitsCloudActivation else { cloudIssue = "settings.purchase.cloudRequired"; return nil }
                guard expected.state == .pending(expected.id) else { throw ClipCloudQueueError.reconciliationRequired }
                showCloudActivity(expected.clipID,.checking)
                result = try await worker.dispatch(account:account,id:expected.id) { [weak self] stage in
                    await self?.showCloudActivity(expected.clipID,stage)
                }
            case .check:
                guard expected.state == .reconciliationRequired(expected.id) else { throw ClipCloudQueueError.notDispatched }
                showCloudActivity(expected.clipID,.reconciling)
                result = try await worker.reconcile(account:account,id:expected.id)
            case .fence:
                guard expected.state == .reconciliationRequired(expected.id) else { throw ClipCloudQueueError.notDispatched }
                showCloudActivity(expected.clipID,.removing)
                result = try await worker.cancelReserved(account:account,id:expected.id)
            case .cancelLocal: return nil
            }
            switch result {
            case .acknowledged: return .committed
            case .fenced: return .cancelled
            case .needsReconciliation: return .unresolved
            }
        } catch {
            cloudIssue = "sync.v2.cloudError"
            return nil
        }
    }

    func loadRemoteCloudPage(account: SyncAccount, generation: UUID? = nil,
                             after: UUID? = nil) async -> ClipCloudImportWorker.RemotePage? {
        guard cloudAvailable, !cloudBusy, activeCloudAccount == account else { return nil }
        cloudBusy = true
        cloudIssue = nil
        defer { cloudBusy = false }
        do {
            let worker = try ClipCloudImportWorker(root:root,transport:try v2Transport())
            return try await worker.remotePage(account:account,generation:generation,after:after,limit:40)
        } catch {
            cloudIssue = "sync.v2.cloudError"
            return nil
        }
    }

    private func refreshAfterCloudImport() {
        if let repository {
            do { try refresh(repository) }
            catch { captureRefreshPending = true; self.error = LibraryIssue(error) }
        }
    }

    func downloadRemoteClips(account: SyncAccount, selections: [ClipCloudImportWorker.Selection],
                             singleLargeClip: Bool = false) async -> ClipCloudImportWorker.BatchResult? {
        guard cloudAvailable, !cloudBusy, activeCloudAccount == account,
              !singleLargeClip || selections.count == 1 else { return nil }
        cloudBusy = true
        cloudIssue = nil
        defer {
            clearCloudActivity()
            refreshAfterCloudImport()
            cloudBusy = false
        }
        do {
            let worker = try ClipCloudImportWorker(root:root,transport:try v2Transport(),maximumLocalClips:localClipLimit)
            return try await worker.pullBatch(account:account,selections:selections,
                                              maxDownloadBytes:singleLargeClip ? Int64.max : 64*1024*1024) { [weak self] id, stage in
                await self?.showCloudActivity(id,stage)
            }
        } catch ClipPurchasePolicy.LimitError.localClipLimit {
            cloudIssue = "settings.purchase.localLimitReached"
            return nil
        } catch {
            // Earlier per-clip commits can survive an interrupted batch.
            cloudIssue = "sync.v2.batchInterrupted"
            return nil
        }
    }

    func saveRemoteConflictCopy(account: SyncAccount, selection: ClipCloudImportWorker.Selection) async -> Bool {
        guard cloudAvailable, !cloudBusy, activeCloudAccount == account else { return false }
        cloudBusy = true
        cloudIssue = nil
        defer {
            refreshAfterCloudImport()
            cloudBusy = false
        }
        do {
            let worker = try ClipCloudImportWorker(root:root,transport:try v2Transport(),maximumLocalClips:localClipLimit)
            return try await worker.keepRemoteCopy(account:account,clipID:selection.id,version:selection.version) != nil
        } catch ClipPurchasePolicy.LimitError.localClipLimit {
            cloudIssue = "settings.purchase.localLimitReached"
            return false
        } catch {
            cloudIssue = "sync.v2.cloudError"
            return false
        }
    }

    /// Explicit remote-directory version, including clips absent locally.
    /// A stale selection cannot withdraw a newer remote version.
    func withdrawRemoteClip(account: SyncAccount, selection: ClipCloudImportWorker.Selection) async -> Bool {
        guard cloudAvailable, !cloudBusy, activeCloudAccount == account else { return false }
        cloudBusy = true
        cloudIssue = nil
        defer {
            clearCloudActivity()
            cloudUsage = nil
            listRevision += 1
            cloudBusy = false
        }
        do {
            showCloudActivity(selection.id,.checking)
            let transport = try v2Transport()
            let manifest = try await transport.fetchManifest(account:account)
            try ClipCloudPlanner.validateManifest(manifest,expectedAccount:account)
            guard manifest.entries[selection.id]?.version == selection.version,
                  manifest.entries[selection.id]?.disposition == .synchronized else {
                throw ClipCloudPlanningError.staleVersion
            }
            let root = root
            let intent = try await Task.detached(priority:.utility) {
                let db = try ClipLocalRepository(root:root,create:false)
                guard try db.activeCloudAccount() == account else { throw ClipCloudQueueError.inactiveAccount }
                return try db.enqueueCloudRemoval(account:account,clipID:selection.id,expectedVersion:selection.version)
            }.value
            let worker = try ClipCloudDispatchWorker(root:root,transport:transport)
            let result = try await worker.dispatch(account:account,id:intent.id) { [weak self] stage in
                await self?.showCloudActivity(selection.id,stage)
            }
            guard result == .acknowledged else {
                cloudIssue = "sync.v2.reconcileNeeded"
                return false
            }
            return true
        } catch {
            cloudIssue = "sync.v2.cloudError"
            return false
        }
    }

    func previewV2CloudCleanup(account: SyncAccount) async -> ClipCloudCleanupPreview? {
        guard cloudAvailable, !cloudBusy, activeCloudAccount == account else { return nil }
        cloudBusy = true
        cloudIssue = nil
        defer { cloudBusy = false }
        do {
            let worker = try ClipCloudMaintenanceWorker(root:root,transport:try v2Transport())
            return try await worker.previewCleanup(account:account)
        } catch {
            cloudIssue = "sync.v2.cloudError"
            return nil
        }
    }

    func confirmV2CloudCleanup(_ preview: ClipCloudCleanupPreview) async -> Bool {
        guard cloudAvailable, !cloudBusy, activeCloudAccount == preview.account else { return false }
        cloudBusy = true
        cloudIssue = nil
        defer { cloudBusy = false }
        do {
            let worker = try ClipCloudMaintenanceWorker(root:root,transport:try v2Transport())
            let usage = try await worker.cleanup(account:preview.account,confirmed:preview)
            guard activeCloudAccount == preview.account else { return false }
            recordCloudUsage(usage, account:preview.account)
            return true
        } catch {
            cloudUsage = nil
            cloudIssue = "sync.v2.cloudError"
            return false
        }
    }

    func changeV2CloudBudget(_ bytes: Int64?) async {
        guard permitsCloudActivation else { cloudIssue = "settings.purchase.cloudRequired"; return }
        guard !cloudBusy, let account = activeCloudAccount, let snapshot = cloudUsage, cloudAvailable else { return }
        cloudBusy = true
        cloudIssue = nil
        defer { cloudBusy = false }
        do {
            let worker = try ClipCloudMaintenanceWorker(root:root,transport:try v2Transport())
            let usage = try await worker.setBudget(account:account,expectedGeneration:snapshot.generation,bytes:bytes)
            recordCloudUsage(usage, account:account)
        } catch {
            cloudUsage = nil
            cloudIssue = "sync.v2.cloudError"
        }
    }

    private static let cleanupKey = "storage.v2.cleanupNextLaunch"
    private var colors: [String:TagColor] = [:]
    private var repository: ClipLocalRepository?
    private var inboxHealth = InboxHealth()
    private let inboxLogger = Logger(subsystem: "com.ioant.clip.capture", category: "inbox")
    let root: URL
    var allTags: [String] { tagCounts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    func color(for tag: String) -> TagColor { colors[TagColor.key(tag)] ?? .gray }

    init(root: URL = LibraryLocation.v2Root) {
        self.root = root
        // Only the daily root can consume a user-confirmed maintenance request.
        // This occurs before any repository, reader or capture worker opens.
        if root == LibraryLocation.v2Root {
            let defaults = ClipPreferencesScope.defaults
            cleanupScheduled = defaults.bool(forKey: Self.cleanupKey)
            if cleanupScheduled {
                do {
                    _ = try ClipLocalRepository.reclaimUnusedAssets(root:root)
                    defaults.removeObject(forKey:Self.cleanupKey)
                    cleanupScheduled = false
                } catch { self.error = LibraryIssue("sync.v2.cleanupFailed",detail:error.localizedDescription) }
            }
        }
        do {
            let db = try ClipLocalRepository(root: root)
            try refresh(db)
            repository = db
            // Restore local authorization state only. No network at launch.
            if cloudAvailable {
                activeCloudAccount = try db.activeCloudAccount()
                if let data = ClipPreferencesScope.defaults.data(forKey: "ioant.clip.cloud.accountHistory.v1"),
                   let saved = try? JSONDecoder().decode(CloudAccountHistory.self, from:data) {
                    cloudAccountHistory = saved
                }
            }
        } catch { self.error = LibraryIssue("error.library.open", detail: error.localizedDescription) }
    }

    func setCleanupScheduled(_ value: Bool) {
        guard root == LibraryLocation.v2Root, repository != nil else { return }
        ClipPreferencesScope.defaults.set(value,forKey:Self.cleanupKey)
        cleanupScheduled = value
    }

    private func refresh(_ db: ClipLocalRepository) throws {
        let metadata = try db.metadata()
        // A failed or corrupt marker check never grants an entitlement.
        #if CLIP_CLOUDKIT_PRODUCTION
        let testEnabled = false
        #else
        let testEnabled = (try? db.hasLocalProTestClip()) == true
        #endif
        if localProTestEnabled != testEnabled {
            localProTestEnabled = testEnabled
            applyEffectivePurchaseAccess()
        }
        if tagCounts != metadata.tagCounts { tagCounts = metadata.tagCounts }
        if totalCount != metadata.totalCount { totalCount = metadata.totalCount }
        if untaggedCount != metadata.untaggedCount { untaggedCount = metadata.untaggedCount }
        colors = metadata.colors
        if tagDefinitions != metadata.tagDefinitions { tagDefinitions = metadata.tagDefinitions }
        listRevision += 1
    }

    private func read<Value: Sendable>(_ work: @escaping @Sendable (ClipLocalRepository) throws -> Value) async throws -> Value {
        let root = root
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try work(ClipLocalRepository(root: root, create: false))
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }

    func loadNote(_ id: UUID) async throws -> Note? {
        try await read { try $0.note(id) }
    }
    func loadPage(query: String, filter: TagFilter, after: ClipLocalRepository.Row?) async throws -> ClipLocalRepository.Page {
        try await read { try $0.readPage(query: query, filter: filter, after: after, limit: 40) }
    }
    func matchesFilter(_ filter: TagFilter, note id: UUID) async throws -> Bool {
        try await read { try $0.matchesFilter(filter, note: id) }
    }

    private func write<Value: Sendable>(waitForSlot: Bool = false, _ work: @escaping @Sendable (ClipLocalRepository) throws -> Value) async -> Value? {
        guard repository != nil else { error = LibraryIssue("error.library.open"); return nil }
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
            let root = root
            let limit = localClipLimit
        let tagLimit = customTagLimit
            let result = try await Task.detached(priority: .userInitiated) {
                try work(ClipLocalRepository(root: root, create: false, maximumLocalClips: limit, maximumCustomTags: tagLimit))
            }.value
            if let repository {
                do { try refresh(repository) }
                catch { captureRefreshPending = true; self.error = LibraryIssue(error) }
            }
            return result
        } catch { self.error = LibraryIssue(error); return nil }
    }

    private var captureDefaultTag: String? {
        let preference = ClipPreferencesScope.defaults.string(forKey: "ioant.clip.library.filter.v1") ?? "all"
        if case .tag(let name) = TagFilter(preference: preference) { return name }
        return nil
    }

    func addClipAsync(_ part: NotePart, title: String? = nil, waitForSlot: Bool = false) async -> UUID? {
        let defaultTag = captureDefaultTag
        return await write(waitForSlot: waitForSlot) { db in
            var library = NoteLibrary()
            guard library.add(part, title: title) != nil, let note = library.notes.first else { throw WebCapture.ImportError.empty }
            var media: [Int:URL] = [:]
            if let ref = part.mediaFile {
                guard let asset = ref.asset else { throw ClipAssetStore.Failure.invalidReference }
                media[0] = try db.assets.file(for: asset)
            }
            return try db.insert(note, mediaFiles: media, defaultTag: defaultTag)
        }
    }

    #if os(macOS)
    func saveScreenshot(_ part: NotePart, title: String) async {
        if let id = await addClipAsync(part, title: title, waitForSlot: true) { lastIncoming = id }
    }
    #endif

    struct EditBaseline: Equatable, Sendable {
        let title: String
        let tags: [String]
        let marker: ClipMarker?
        init(_ note: Note) { title = note.title; tags = note.tags; marker = note.marker }
        func matches(_ row: ClipLocalRepository.Row) -> Bool {
            title == row.title && tags == row.tags && marker == row.marker
        }
    }
    func editClip(_ id: UUID, title: String, tags: [String], colors: [String:TagColor], marker: ClipMarker?, expected: EditBaseline) async -> Bool {
        let allowedMarker = ClipPurchasePolicy.markerForEdit(access: purchaseAccess, existing: expected.marker, requested: marker)
        let result = await write { db in
            guard let record = try db.record(id), expected.matches(record.row) else { return false }
            return try db.edit(id, expectedGeneration: record.generation, title: title, tags: tags, marker: allowedMarker, colors: colors, existingTagsOnly: true)
        }
        if result == false { error = LibraryIssue("error.editor.stale") }
        return result == true
    }
    func dismissedSuggestions(for id: UUID) async throws -> Set<String> {
        try await read { try $0.dismissedSuggestions(for:id) }
    }
    func dismissTagSuggestion(_ tag: String, for id: UUID) async -> Bool {
        await write { try $0.dismissTagSuggestion(tag,for:id) } == true
    }
    func acceptTagSuggestion(_ tag: String, for id: UUID) async -> Bool {
        let color = TagSuggestions.color(for:tag)
        return await write { try $0.acceptTagSuggestion(tag,for:id,color:color) } == true
    }
    func appendTag(_ tag: String, to id: UUID) async -> Bool {
        let result = await write { try $0.appendTag(tag, to: id, existingOnly: true) }
        if result == false { error = LibraryIssue("error.editor.stale") }
        return result == true
    }
    func createTag(name: String, color: TagColor) async -> Bool {
        await write { try $0.createTag(name:name, color:color) } == true
    }
    func updateTag(_ expected: ClipLocalRepository.TagDefinition, name: String, color: TagColor) async -> Bool {
        await write { try $0.updateTag(expected, name:name, color:color) } == true
    }
    func deleteTag(_ expected: ClipLocalRepository.TagDefinition) async -> Bool {
        await write { try $0.deleteTag(expected) } == true
    }
    func deleteClips(_ ids: Set<UUID>) async -> Bool {
        await write { try $0.delete(ids); return true } == true
    }
    func mergeClips(_ ids: Set<UUID>) async -> UUID? {
        let result: UUID?? = await write { try $0.merge(ids) }
        if case .some(.none) = result { error = LibraryIssue("error.library.mergeChanged") }
        return result ?? nil
    }

    nonisolated private static func expectedGeneration(_ db: ClipLocalRepository, id: UUID, parts: [NotePart]) throws -> Int? {
        guard let record = try db.record(id),
              try record.parts.map({ try $0.inlinePart(store: db.assets) }) == parts else { return nil }
        return record.generation
    }
    func insertParts(from source: UUID, into target: UUID, at position: Int, expected: [NotePart]) async -> Bool {
        let result = await write { db in
            guard let generation = try Self.expectedGeneration(db, id: target, parts: expected) else { return false }
            return try db.insertParts(from: source, into: target, expectedGeneration: generation, at: position)
        }
        if result == false { error = LibraryIssue("error.reader.partsChanged") }
        return result == true
    }
    func movePart(in target: UUID, from source: Int, to gap: Int, expected: [NotePart]) async -> Bool {
        let result = await write { db in
            guard let generation = try Self.expectedGeneration(db, id: target, parts: expected) else { return false }
            return try db.movePart(target, expectedGeneration: generation, from: source, to: gap)
        }
        if result == false { error = LibraryIssue("error.reader.partsChanged") }
        return result == true
    }
    func removePart(from target: UUID, at position: Int, expected: [NotePart]) async -> Bool {
        let result = await write { db in
            guard let generation = try Self.expectedGeneration(db, id: target, parts: expected) else { return false }
            return try db.removePart(target, expectedGeneration: generation, at: position)
        }
        if result == false { error = LibraryIssue("error.reader.partsChanged") }
        return result == true
    }

    // One worker per library, even when multiple windows poll. The worker
    // outlives a window's polling task so a committed import is always
    // published to the UI, and a file is never removed before commit.
    private var captureDrainRunning = false
    private var captureRefreshPending = false

    func receivePendingCaptures() {
        guard repository != nil, !captureDrainRunning else { return }
        if captureWaitingForSpace && localClipLimitReached { return }
        var pending: [(URL, InboxHealth.Source)] = []
        #if os(macOS)
        if inboxHealth.isDue(.local) {
            pending.append((LibraryLocation.notesURL.deletingLastPathComponent().appending(path: "CaptureInbox"), .local))
        }
        #endif
        #if CLIP_CAPTURE_EXTENSIONS
        // Production and Development resolve distinct shared inbox directories.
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
        let defaultTag = captureDefaultTag
        let root = root
        let limit = localClipLimit
        let tagLimit = customTagLimit
        Task {
            defer { captureDrainRunning = false }
            let outcomes = await Task.detached(priority: .utility) {
                directories.map { directory, source -> CaptureDrainOutcome in
                    do {
                        let result = try ClipLocalRepository(root: root, create: false, maximumLocalClips: limit, maximumCustomTags: tagLimit).drainInbox(directory, defaultTag: defaultTag)
                        return CaptureDrainOutcome(source: source, state: result.failures.isEmpty ? .healthy : .partial(result.failures.count), imported: result.imported, blockedByLimit: result.blockedByLocalLimit)
                    } catch {
                        let failure = error as NSError
                        return CaptureDrainOutcome(source: source, state: .unreadable(domain: failure.domain, code: failure.code), imported: [])
                    }
                }
            }.value
            captureWaitingForSpace = outcomes.contains { $0.blockedByLimit }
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
        var blockedByLimit = false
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
        let defaultTag = captureDefaultTag
        // Keep the selected security scope alive through decode AND durable commit.
        guard !libraryWriteBusy else { error = LibraryIssue("error.library.busy"); return nil }
        let access = fileURL.startAccessingSecurityScopedResource()
        defer { if access { fileURL.stopAccessingSecurityScopedResource() } }
        do {
            let prepared = try await Task.detached(priority: .userInitiated) {
                try LocalFileImport.prepare(fileURL)
            }.value
            switch prepared {
            case .content(let part, let title, let truncated):
                let id = await addClipAsync(part, title: title, waitForSlot: true)
                if truncated, id != nil { error = LibraryIssue("error.capture.truncated") }
                return id
            case .richText(let bytes, let title):
                guard let html = Clipboard.richHTML(bytes) else { throw WebCapture.ImportError.unsupported }
                return await addClipAsync(NotePart(html: html, text: title, captureMode: "local"), title: title, waitForSlot: true)
            case .media(let part, let title):
                return await write(waitForSlot: true) { db in
                    var library = NoteLibrary()
                    guard library.add(part, title: title) != nil, let note = library.notes.first else { throw WebCapture.ImportError.empty }
                    return try db.insert(note, mediaFiles: [0: fileURL], defaultTag: defaultTag)
                }
            }
        } catch ClipAssetStore.Failure.tooLarge {
            self.error = LibraryIssue("error.local.mediaLarge")
            return nil
        } catch {
            self.error = LibraryIssue(error)
            return nil
        }
    }
}
