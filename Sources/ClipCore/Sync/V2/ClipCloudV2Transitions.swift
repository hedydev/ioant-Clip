import Foundation

/// Pure transitions shared by the native coordinator and regression fixtures.
/// Each returned mutation must be applied together using the exact control
/// change tag (and operation change tag, when replacing a receipt).
enum ClipCloudV2Transitions {
    struct Mutation {
        let control: ClipCloudV2Control
        let operation: ClipCloudV2Operation
    }

    static func reserve(_ control: ClipCloudV2Control, intent: ClipCloudIntent,
                        expectedGeneration: UUID) throws -> Mutation {
        try control.validate(account:intent.account)
        guard control.pending == nil else { throw ClipCloudTransactionError.busy }
        guard control.manifest.generation == expectedGeneration else { throw ClipCloudTransactionError.staleManifest }
        let plan = try intent.plan(in:control.manifest)
        var next = control
        next.pending = .init(intent:intent,staged:[])
        let receipt = ClipCloudV2Operation(account:intent.account,id:intent.id,status:.reserved,proof:nil)
        // A reservation must fit even when every planned asset has staged.
        // Preflight both terminal representations before admitting any upload.
        var full = next
        full.pending = .init(intent:intent,staged:plan.uploads)
        let before = try ClipCloudShards.layout(control)
        let staged = try ClipCloudShards.layout(full)
        try ClipCloudShards.validateMutation(prior:before,next:staged,companionBytes:try ClipCloudV2Wire.encode(receipt).count,companionRecords:1)
        let success = try commit(full,account:intent.account,operation:intent.id)
        let aborted = try fence(full,account:intent.account,operation:intent.id)
        for terminal in [success,aborted] {
            try ClipCloudShards.validateMutation(prior:staged,next:ClipCloudShards.layout(terminal.control),
                                                 companionBytes:try ClipCloudV2Wire.encode(terminal.operation).count,
                                                 companionRecords:1)
        }
        return Mutation(control:next,operation:receipt)
    }

    static func pending(_ control: ClipCloudV2Control, account: SyncAccount,
                        operation: UUID) throws -> ClipCloudV2Control.Pending {
        try control.validate(account:account)
        guard let pending = control.pending, pending.intent.id == operation else {
            throw ClipCloudTransactionError.missingReservation
        }
        return pending
    }

    static func stage(_ control: ClipCloudV2Control, account: SyncAccount,
                      operation: UUID, asset: ClipAssetReference) throws -> ClipCloudV2Control {
        try stageBatch(control,account:account,operation:operation,assets:[asset])
    }

    /// A whole batch is one logical stage mutation. The native transport saves
    /// all new CKAssets together with the control CAS, or none of them.
    static func stageBatch(_ control: ClipCloudV2Control, account: SyncAccount,
                           operation: UUID, assets: [ClipAssetReference]) throws -> ClipCloudV2Control {
        var pending = try pending(control,account:account,operation:operation)
        let plan = try pending.intent.plan(in:control.manifest)
        let unique = Set(assets)
        guard !assets.isEmpty, unique.count == assets.count,
              unique.isSubset(of:plan.uploads),
              ClipCloudVerificationBatch.plan(assets).count == 1 else {
            throw ClipCloudTransactionError.unexpectedAsset
        }
        pending.staged.formUnion(unique)
        var next = control
        next.pending = pending
        try next.validate(account:account)
        return next
    }

    static func commit(_ control: ClipCloudV2Control, account: SyncAccount,
                       operation: UUID) throws -> Mutation {
        let pending = try pending(control,account:account,operation:operation)
        let plan = try pending.intent.plan(in:control.manifest)
        guard pending.staged == plan.uploads else { throw ClipCloudTransactionError.incompleteAssets }
        var entries = control.manifest.entries
        entries[plan.entry.id] = plan.entry
        var inventory = control.manifest.inventory
        for ref in plan.uploads { inventory[ref.sha256] = ref }
        let manifest = ClipCloudManifest(account:account,generation:UUID(),policy:control.manifest.policy,
                                         entries:entries,inventory:inventory)
        // Historical receipt contains exactly this entry and its assets, not
        // a complete library snapshot for every operation.
        let proof = ClipCloudManifest(account:account,generation:manifest.generation,policy:manifest.policy,
                                      entries:[plan.entry.id:plan.entry],
                                      inventory:Dictionary(uniqueKeysWithValues:(plan.entry.payload?.assets ?? []).map { ($0.sha256,$0) }))
        let receipt = ClipCloudV2Operation(account:account,id:operation,status:.committed,proof:proof)
        try receipt.validate(account:account,id:operation)
        return Mutation(control:.init(manifest:manifest,pending:nil),operation:receipt)
    }

    static func fence(_ control: ClipCloudV2Control, account: SyncAccount,
                      operation: UUID) throws -> Mutation {
        try control.validate(account:account)
        var next = control
        if let pending = control.pending, pending.intent.id == operation {
            // CKAsset records were saved atomically with the staged set.
            // Keep them in the inventory (and budget) instead of orphaning
            // them or claiming that bytes have been reclaimed.
            var inventory = control.manifest.inventory
            for ref in pending.staged { inventory[ref.sha256] = ref }
            if !pending.staged.isEmpty {
                next.manifest = .init(account:account,generation:UUID(),policy:control.manifest.policy,
                                      entries:control.manifest.entries,inventory:inventory)
            }
            next.pending = nil
        }
        try next.validate(account:account)
        return Mutation(control:next,operation:.init(account:account,id:operation,status:.fenced,proof:nil))
    }
}
