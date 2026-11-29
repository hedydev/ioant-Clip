# Clip Storage V2

Decision (2026-11-29): user explicitly confirmed all existing data is test data and no V1 storage compatibility or migration is required. Start with a new independent local store and new CloudKit namespace when the V2 engine is ready. Do not delete the V1 database, assets, checkpoints, zones or enrollment as a side effect of development. No automatic import/re-upload. Preserve product identifiers and capture UX. V1 runtime remains until the V2 replacement passes local acceptance.

## Local-first contract

- The complete local SQLite index and immutable asset store work without an Apple account, iCloud or network. Local captures, reads, tags, merge, editing, export and delete do not require cloud state.
- iCloud is optional; new V2 library starts disconnected. New clips default to local-only; a user can opt into auto-upload or choose individual/batch uploads. Local-only content must never enter an upload queue.
- V2 cloud scope is separate from V1. Account-specific cloud manifest, quota and queue belong in a separate optional sync module. Quota failures cannot block local capture.
- User-controlled quota is a Clip budget, not Apple's actual free capacity. Suggest 1 GiB default, editable; confirm UI choices before product acceptance.
- Store metadata independently of content. Blob identity is SHA-256 of exact bytes, with byte count integrity check. No re-encoding of captured HTML/images. Embedded data URLs remain in HTML initially; independent extraction/dedup of embedded resources requires a later lossless rewrite/reconstruction test.
- Persist blobs before reference transactions; failed transactions can leave harmless unreferenced blobs. GC disabled until durable reference tracking and safe cleanup are implemented. Never accept paths from captures or cloud manifests.
- Removing cloud sync must preserve complete local copies, use explicit durable cloud state to prevent stale devices re-uploading removed data, and retain conflict safety.

## Stages

S1 immutable content-addressed store + reference envelope, synthetic tests (passed full regression and Mac/iOS builds at 10f3487).
S2 new SQLite index and durable reference transactions, local-only CRUD without full revision journal; playback adapter for movie blobs.
S3 wire native app and capture inbox to V2 isolated directory; local acceptance incl. offline, render/export parity, disk usage.
S4 optional CloudKit V2 manifest, upload/download, resource references, conflict handling, per-clip policy.
S5 budget enforcement/usage estimates and UI, batch upload/remove.
S6 safe reference GC, cloud removal/compaction, cross-device and large-library acceptance.
No V1 migration or compatibility development.

S2a local index: ClipLocalRepository opens library-v2.sqlite3 and assets under explicit V2 root. SQLite clip metadata, ordered part envelopes, tags/colors, asset lengths and part-to-asset references; local CRUD, generation-guarded metadata/reorder/delete-part, merge by references, keyset search/filter and unique referenced bytes. No cloud or journal tables. Unreferenced registered assets retained; orphan files from failed transactions not counted by usage; physical directory usage and GC follow later. Search index duplicates searchable plain text (not HTML/media). Movie read/playback adapter and native wiring pending. Tests synthetic only; S2a validation pending.

S2b: open-existing worker connections avoid CREATE/schema writes, add coherent metadata/count pages/filter checks, append tag and copy part references, and durable inbox receipts in the same transaction as new clips. Movie DTO now carries its V2 content hash and original UUID; core returns verified asset references without materializing movie bytes. UI playback wiring remains S3. No compatibility required for unreleased S2a fixture schemas; fresh V2 root required, no live V2 data exists. S2a a7d40c1 passed regression and both native builds. S2b tests pending.

S3a: app bootstrap now instantiates LocalLibraryStore, uses new ioant-Clip-V2 root, not V1 database or CloudKit controller; UI rows and mutations use ClipLocalRepository. V1 cloud controller and repository source remain isolated from daily app runtime for historical test harnesses, not a compatibility layer. Existing browser native-host inbox path temporarily reused strictly as capture transport (no old database import); shared App Group inbox remains supported. Storage screen reports physical V2 directory and unique registered resource sizes; cloud connection unavailable until S4. Typed movie asset resolution wired, no V1 fallback. S2b 3c5794c passed full regression. S3a native compile/runtime not yet verified. Need dedicated V2 launch verification, inbox retry tests and playable movie URL extension acceptance; original daily test data untouched.

S3b acceptance: 5172fc7 passed full regression and Mac/iOS builds, 235 keys x 5 locales. Add independent signed V2 launch gate verifying exact app path, graceful termination only, V2 schema/FKs and retained V2 IDs, V1 database/checkpoint file fingerprints unchanged after launch. No legacy migration, account access, data deletion, or automatic old cloud enrollment. Add inbox retry-after-delete/reopen test and malformed file retention. Separate V2 task, legacy launch tools unchanged. V2 launch and test pending.

S3b e310cd5 full regression passed; signed Mac extension build failed because generated Safari source subset omitted new ClipAssetReference DTO. Move reference-only type to Notes/ClipAssetReference.swift and explicitly include it in shared generated source set for Mac/iOS Safari and iOS Share; no asset-store filesystem implementation inside extensions. Preserve failed receipt; rerun signed build and V2 launch gate on new commit, include simulator extension build (no boot) for iOS compile acceptance. V2 has not been activated yet.

S3c: e83eb28 signed Mac and iOS simulator with Safari/Share extensions passed; Mac V2 PID 58003 initialized 0 clips, V1 fingerprints unchanged. Add reversible HTML segmentation for canonical lowercase data:image/audio/video base64 payloads >=4096 encoded bytes, up to 256 per document. Exact original bytes reconstructed; binary asset hashes shared across different HTML documents and standalone images. Small, percent-encoded, noncanonical, other forms remain literal. Older V2 unsplit envelopes remain readable via optional field (no V1 compatibility). Identical put checks verified existing blob before staging. Synthetic cross-document 1MB sharing/Unicode round-trip and fallback fixtures. Full regression and signed V2 activation pending. No cleanup/GC or cloud upload yet.

S3d local cleanup: explicit confirmation schedules next-launch registered asset reclamation; all V2 repository instances hold a shared advisory file lease, exclusive maintenance refuses busy roots. Before removal validate FK consistency and each part envelope against its asset reference rows. Only registered unreferenced hash paths, verified bytes; file-first deletion reconciles missing files on retry. Unknown/staging files retained. No automatic clip deletion, no legacy cleanup, no cloud GC. Daily app's long-lived lease protects playback and workers; no old binaries may run concurrently. New test covers shared asset survival, busy rejection and idempotent cleanup. UI/localization and tests pending.
