import Foundation
import Darwin

final class OperationLease {
    private let descriptor: Int32

    init(directory: URL) throws {
        guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path
        else { throw PlanError.redirectedPath }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path
        else { throw PlanError.redirectedPath }
        let path = directory.appendingPathComponent("mutation.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var value = stat()
        guard fstat(fd, &value) == 0, value.st_mode & S_IFMT == S_IFREG,
              value.st_uid == geteuid(), value.st_nlink == 1 else {
            close(fd)
            throw PlanError.redirectedPath
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                userInfo: [NSLocalizedDescriptionKey: "Another cleanup, restoration or recovery operation is active."])
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
