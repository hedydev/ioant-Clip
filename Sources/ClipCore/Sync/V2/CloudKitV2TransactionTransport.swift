import Foundation

/// Native coordinator. Still dormant: only a separately authorized signed
/// test or future enrolled UI may instantiate it. Every write uses the
/// fetched control change tag and, for terminal outcomes, the operation tag.
/// Ambiguous errors propagate; callers reconcile by operation ID, never
/// generate a replacement token automatically.
actor CloudKitV2TransactionTransport: ClipCloudTransactionTransport, ClipCloudDownloadTransport, ClipCloudMaintenanceTransport {
    private let store: CloudKitV2RecordStore

    init(containerIdentifier: String, environment: String) {
        store = CloudKitV2RecordStore(containerIdentifier:containerIdentifier,environment:environment)
    }

    #if CLIP_CLOUDKIT_REVIEW && ((os(macOS) && CLIP_CLOUDKIT_SMOKE) || (os(iOS) && targetEnvironment(simulator) && CLIP_CLOUDKIT_SIM_SMOKE))
    init(containerIdentifier: String, environment: String, smokeID: UUID) throws {
        store = try CloudKitV2RecordStore(containerIdentifier:containerIdentifier,environment:environment,smokeID:smokeID)
    }
    #endif

    func identity() async throws -> SyncAccount { try await store.identity() }

    func syncTagCatalog(account: SyncAccount, local: TagCatalogSnapshot, baseline: TagCatalogSnapshot?) async throws -> TagCatalogSnapshot {
        try await store.syncTagCatalog(account:account,local:local,baseline:baseline)
    }

    func initializeNewZone(account: SyncAccount) async throws -> ClipCloudManifest {
        try await store.initializeNewZone(account:account).value.manifest
    }

    func fetchManifest(account: SyncAccount) async throws -> ClipCloudManifest {
        try await store.readControl(account:account).value.manifest
    }

    func usage(account: SyncAccount) async throws -> ClipCloudUsage {
        let control = try await store.readControl(account:account).value
        return try ClipCloudUsage.estimate(control:control,account:account)
    }

    func setBudget(account: SyncAccount, expectedGeneration: UUID, bytes: Int64?) async throws -> ClipCloudUsage {
        let prior = try await store.readControl(account:account)
        let next = try ClipCloudMaintenance.budget(prior.value,account:account,expectedGeneration:expectedGeneration,bytes:bytes)
        if next != prior.value {
            try await store.updateControl(prior,next:next,account:account)
        }
        return try await usage(account:account)
    }

    func previewCleanup(account: SyncAccount, selected: Set<ClipAssetReference>?) async throws -> ClipCloudCleanupPreview {
        let prior = try await store.readControl(account:account)
        return try ClipCloudMaintenance.preview(prior.value,account:account,selected:selected)
    }

    func cleanup(account: SyncAccount, confirmed: ClipCloudCleanupPreview) async throws -> ClipCloudUsage {
        let prior = try await store.readControl(account:account)
        try await store.cleanup(prior,confirmed:confirmed,account:account)
        return try await usage(account:account)
    }

    func downloadAsset(_ reference: ClipAssetReference, account: SyncAccount, into destination: ClipAssetStore) async throws {
        try await store.downloadAsset(reference,account:account,into:destination)
    }

    private func result(_ operation: ClipCloudV2Operation) throws -> ClipCloudTransactionOutcome {
        switch operation.status {
        case .reserved: return .reserved
        case .fenced: return .fenced(.init(account:operation.account,operation:operation.id))
        case .committed:
            guard let proof = operation.proof else { throw ClipCloudV2Wire.Error.invalidRecord }
            return .committed(proof)
        }
    }

    func outcome(account: SyncAccount, operation: UUID) async throws -> ClipCloudTransactionOutcome {
        guard let saved = try await store.readOperation(account:account,id:operation) else { return .unknown }
        return try result(saved.value)
    }

    func reserve(intent: ClipCloudIntent, expectedGeneration: UUID) async throws {
        let prior = try await store.readControl(account:intent.account)
        guard try await store.readOperation(account:intent.account,id:intent.id) == nil else {
            throw ClipCloudTransactionError.terminalOperation
        }
        let next = try ClipCloudV2Transitions.reserve(prior.value,intent:intent,expectedGeneration:expectedGeneration)
        try await store.updateControl(prior,next:next.control,account:intent.account,
                                      operation:.init(prior:nil,value:next.operation))
    }

    func upload(account: SyncAccount, operation: UUID, asset: ClipAssetReference,
                verifiedLocalFile: URL) async throws {
        try await uploadBatch(account:account,operation:operation,
                              files:[.init(reference:asset,verifiedLocalFile:verifiedLocalFile)])
    }

    func uploadBatch(account: SyncAccount, operation: UUID, files: [ClipCloudUpload]) async throws {
        let prior = try await store.readControl(account:account)
        guard let receipt = try await store.readOperation(account:account,id:operation),
              receipt.value.status == .reserved else { throw ClipCloudTransactionError.missingReservation }
        let pending = try ClipCloudV2Transitions.pending(prior.value,account:account,operation:operation)
        let next = try ClipCloudV2Transitions.stageBatch(prior.value,account:account,operation:operation,
                                                        assets:files.map(\.reference))
        let existing = files.filter { pending.staged.contains($0.reference) }.map(\.reference)
        try await store.verifyAssets(existing,account:account)
        let fresh = files.filter { !pending.staged.contains($0.reference) }
        guard !fresh.isEmpty else { return }
        try await store.updateControl(prior,next:next,account:account,
                                      assets:fresh.map { .init(reference:$0.reference,file:$0.verifiedLocalFile) })
    }

    func commit(account: SyncAccount, operation: UUID) async throws -> ClipCloudTransactionOutcome {
        let prior = try await store.readControl(account:account)
        guard let receipt = try await store.readOperation(account:account,id:operation) else {
            throw ClipCloudTransactionError.missingReservation
        }
        if receipt.value.status != .reserved { return try result(receipt.value) }
        let next = try ClipCloudV2Transitions.commit(prior.value,account:account,operation:operation)
        // Verify every referenced blob, including reused inventory. A real
        // device throughput test must assess this conservative first policy.
        try await store.verifyAssets(next.operation.proof?.inventory.values.map({ $0 }) ?? [],account:account)
        try await store.updateControl(prior,next:next.control,account:account,
                                      operation:.init(prior:receipt,value:next.operation))
        return try await outcome(account:account,operation:operation)
    }

    func fence(account: SyncAccount, operation: UUID) async throws -> ClipCloudTransactionOutcome {
        let prior = try await store.readControl(account:account)
        let receipt = try await store.readOperation(account:account,id:operation)
        if let receipt, receipt.value.status != .reserved { return try result(receipt.value) }
        // Control and reservation receipt must agree. Unknown is only safe to
        // fence with an atomic new receipt + control CAS, not a read alone.
        guard (prior.value.pending?.intent.id == operation) == (receipt != nil) else {
            throw ClipCloudV2Wire.Error.invalidRecord
        }
        let next = try ClipCloudV2Transitions.fence(prior.value,account:account,operation:operation)
        try await store.updateControl(prior,next:next.control,account:account,
                                      operation:.init(prior:receipt,value:next.operation))
        return try await outcome(account:account,operation:operation)
    }
}
