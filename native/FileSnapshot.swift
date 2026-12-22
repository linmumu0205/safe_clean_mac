import Foundation
import Darwin

enum PlanError: Error, Equatable, LocalizedError {
    case outsideArea, redirectedPath, notRegularFile, changedFile
    var errorDescription: String? {
        switch self {
        case .outsideArea: return "文件不在当前允许处理的范围内。"
        case .redirectedPath: return "路径已重定向或无法安全访问，请重新扫描。"
        case .notRegularFile: return "该项目不是可处理的普通文件。"
        case .changedFile: return "文件自扫描后已发生变化，本次操作已停止。"
        }
    }
}

struct FileSnapshot: Codable, Sendable, Equatable {
    var parentPath: String {
        guard let slash = path.lastIndex(of: "/") else { return root }
        return String(path[..<slash])
    }
    let path: String
    let root: String
    let device: Int32
    let inode: UInt64
    let size: Int64
    let modifiedSeconds: Int64
    let modifiedNanos: Int64
    let changedSeconds: Int64
    let changedNanos: Int64

    static func capture(url: URL, root: URL) throws -> FileSnapshot {
        let path = url.standardizedFileURL.path
        let base = root.standardizedFileURL.path
        guard path.hasPrefix(base + "/") else { throw PlanError.outsideArea }
        guard root.resolvingSymlinksInPath().path == base,
              url.resolvingSymlinksInPath().path == path else { throw PlanError.redirectedPath }
        var value = stat()
        guard lstat(path, &value) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard value.st_mode & S_IFMT == S_IFREG else { throw PlanError.notRegularFile }
        return FileSnapshot(path: path, root: base, device: value.st_dev,
            inode: value.st_ino, size: value.st_size,
            modifiedSeconds: Int64(value.st_mtimespec.tv_sec),
            modifiedNanos: Int64(value.st_mtimespec.tv_nsec),
            changedSeconds: Int64(value.st_ctimespec.tv_sec),
            changedNanos: Int64(value.st_ctimespec.tv_nsec))
    }

    func revalidate() throws {
        let current = try Self.capture(url: URL(fileURLWithPath: path), root: URL(fileURLWithPath: root))
        guard device == current.device, inode == current.inode, size == current.size,
              modifiedSeconds == current.modifiedSeconds, modifiedNanos == current.modifiedNanos,
              changedSeconds == current.changedSeconds, changedNanos == current.changedNanos
        else { throw PlanError.changedFile }
    }

    func operationReference() throws -> SCMFileReference {
        guard let reference = SCMFileReference(path: path) else { throw PlanError.changedFile }
        try revalidate()
        let identity = SCMFileIdentity(device: device, inode: inode, size: size,
            modifiedSeconds: modifiedSeconds, modifiedNanos: modifiedNanos,
            changedSeconds: changedSeconds, changedNanos: changedNanos)
        guard reference.matchesIdentity(identity) else { throw PlanError.changedFile }
        return reference
    }
}
