import Foundation

/// Extensions enqueue only validated capture envelopes, never open notes.json.
/// The daily main app is the single writer and uses CaptureInbox.drain.
public enum SharedCaptureInbox {
    public static let group = "group.com.ioant.clip"
    public static var directoryName: String {
        #if CLIP_CLOUDKIT_PRODUCTION
        "CaptureInbox-Production"
        #else
        "CaptureInbox"
        #endif
    }
    public static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent(directoryName, isDirectory: true)
    }
    private static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attrs.isDirectory == true, attrs.isSymbolicLink != true else { throw CocoaError(.fileWriteInvalidFileName) }
    }

    /// Verify actual inbox write access using a zero-byte hidden probe.
    /// Never enqueue a capture, launch the app, or read library content.
    public static func verifyWritable(directory: URL) throws {
        try prepare(directory)
        let probe = directory.appendingPathComponent(".probe-" + UUID().uuidString)
        try Data().write(to: probe, options: .withoutOverwriting)
        try FileManager.default.removeItem(at: probe)
    }

    public static func enqueue(_ data: Data, directory: URL) throws -> UUID {
        _ = try WebCapture.decode(data)
        let fm = FileManager.default
        try prepare(directory)
        let id = UUID()
        let temporary = directory.appendingPathComponent(".incoming-" + id.uuidString)
        let target = directory.appendingPathComponent(id.uuidString + ".json")
        defer { try? fm.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        try fm.moveItem(at: temporary, to: target)
        return id
    }
    public static func enqueue(_ data: Data) throws -> UUID {
        guard let directory else { throw CocoaError(.fileWriteNoPermission) }
        return try enqueue(data, directory: directory)
    }
}
