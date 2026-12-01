import Foundation

/// Deliberately opt-in at build time. The unsigned daily review build never
/// constructs CKContainer. Production requires a separately compiled lane.
struct CloudKitReviewConfiguration {
    let container: String
    let environment: String
    var namespace: String { container + ":" + environment }
    static var zoneName: String {
        #if CLIP_CLOUDKIT_UI_REVIEW
        "ioantClipUIReview-9A41E893-7AB6-4E73-BFC7-70DD052EA175"
        #else
        "ioantNoteRevisionsV1"
        #endif
    }
    static func current(bundle: Bundle = .main) -> Self? {
        #if CLIP_CLOUDKIT_REVIEW
        #if CLIP_CLOUDKIT_PRODUCTION
        guard let id = bundle.object(forInfoDictionaryKey: "ClipCloudKitContainer") as? String,
              id == "iCloud.com.ioant.clip",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitEnvironment") as? String == "Production",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitProduction") as? String == "YES",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitDevelopment") as? String == "NO",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitUIReview") as? String == "NO",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitSmoke") as? String == "NO" else { return nil }
        return Self(container: id, environment: "Production")
        #else
        guard let id = bundle.object(forInfoDictionaryKey: "ClipCloudKitContainer") as? String,
              id.hasPrefix("iCloud."), id.count > 7, !id.contains("$("), !id.contains(" "),
              let environment = bundle.object(forInfoDictionaryKey: "ClipCloudKitEnvironment") as? String,
              environment == "Development" else { return nil }
        #if CLIP_CLOUDKIT_UI_REVIEW
        guard id == "iCloud.com.ioant.clip",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitUIReview") as? String == "YES",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitSmoke") as? String == "NO" else { return nil }
        #endif
        #if CLIP_CLOUDKIT_DEVELOPMENT
        guard id == "iCloud.com.ioant.clip",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitDevelopment") as? String == "YES",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitUIReview") as? String == "NO",
              bundle.object(forInfoDictionaryKey: "ClipCloudKitSmoke") as? String == "NO" else { return nil }
        #endif
        guard bundle.object(forInfoDictionaryKey: "ClipCloudKitProduction") as? String != "YES" else { return nil }
        return Self(container: id, environment: environment)
        #endif
        #else
        return nil
        #endif
    }
    static func checkpointURL(libraryURL: URL) -> URL {
        libraryURL.deletingLastPathComponent().appending(path: "cloudkit-remote-checkpoint-v1.json")
    }

    func transport() -> any RevisionTransport {
        CloudKitRevisionTransport(containerIdentifier: container, environment: environment, zoneName: Self.zoneName,
            checkpointURL: Self.checkpointURL(libraryURL: LibraryLocation.notesURL))
    }
}
