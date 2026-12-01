import Foundation

// A test-only stub: no CloudKit initialization or network access.
protocol RevisionTransport {}
struct CloudKitRevisionTransport: RevisionTransport {
    init(containerIdentifier: String, environment: String, zoneName: String, checkpointURL: URL) {}
}

@main struct ProductionRuntimeTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func fixture(_ name: String, environment: String, production: String, development: String, smoke: String = "NO", review: String = "NO", container: String = "iCloud.com.ioant.clip") throws -> Bundle {
            let url = root.appendingPathComponent(name + ".bundle")
            let contents = url.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let data: [String: Any] = [
                "CFBundleIdentifier": "com.ioant.clip.fixture." + name,
                "CFBundleName": name, "CFBundlePackageType": "BNDL",
                "ClipCloudKitContainer": container, "ClipCloudKitEnvironment": environment,
                "ClipCloudKitProduction": production, "ClipCloudKitDevelopment": development,
                "ClipCloudKitSmoke": smoke, "ClipCloudKitUIReview": review
            ]
            try PropertyListSerialization.data(fromPropertyList: data, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            return Bundle(url: url)!
        }
        let dev = try fixture("development", environment:"Development", production:"NO", development:"YES")
        let prod = try fixture("production", environment:"Production", production:"YES", development:"NO")
        let invalid = try fixture("conflict", environment:"Production", production:"YES", development:"YES")
        let smoke = try fixture("smoke", environment:"Production", production:"YES", development:"NO", smoke:"YES")
        let review = try fixture("review", environment:"Production", production:"YES", development:"NO", review:"YES")
        let wrongContainer = try fixture("wrong", environment:"Production", production:"YES", development:"NO", container:"iCloud.other")
        precondition(CloudKitReviewConfiguration.current() == nil)
        precondition(CloudKitReviewConfiguration.current(bundle: invalid) == nil)
        precondition(CloudKitReviewConfiguration.current(bundle: smoke) == nil)
        precondition(CloudKitReviewConfiguration.current(bundle: review) == nil)
        precondition(CloudKitReviewConfiguration.current(bundle: wrongContainer) == nil)
        #if CLIP_CLOUDKIT_PRODUCTION
        precondition(CloudKitReviewConfiguration.current(bundle: dev) == nil)
        precondition(CloudKitReviewConfiguration.current(bundle: prod)?.namespace == "iCloud.com.ioant.clip:Production")
        precondition(LibraryLocation.v2Root.lastPathComponent == "ioant-Clip-V2-Production")
        precondition(LibraryLocation.directoryName == "ioant-Clip-Production")
        #else
        precondition(CloudKitReviewConfiguration.current(bundle: prod) == nil)
        precondition(CloudKitReviewConfiguration.current(bundle: dev)?.namespace == "iCloud.com.ioant.clip:Development")
        precondition(LibraryLocation.v2Root.lastPathComponent == "ioant-Clip-V2")
        precondition(LibraryLocation.directoryName == "ioant-Note")
        #endif
        precondition(!LibraryLocation.isCloudReview)
        print("CLIP_RUNTIME_ENVIRONMENT_PASS")
    }
}
