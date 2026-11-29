import Foundation
import Darwin

/// Every V2 repository holds a shared lease for its entire lifetime.
/// Startup maintenance requires an exclusive lease; never wait on an active app.
final class ClipLibraryLease {
    enum Failure: Error { case invalidRoot, openFailed, busy }
    private let fd: Int32
    init(root: URL, exclusive: Bool) throws {
        let values = try root.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw Failure.invalidRoot }
        let file = root.appendingPathComponent(".library-lease")
        let descriptor = Darwin.open(file.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { throw Failure.openFailed }
        var info = stat()
        guard fstat(descriptor,&info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(descriptor)
            throw Failure.openFailed
        }
        guard flock(descriptor,(exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            Darwin.close(descriptor)
            throw Failure.busy
        }
        fd = descriptor
    }
    deinit { _ = flock(fd,LOCK_UN); Darwin.close(fd) }
}
