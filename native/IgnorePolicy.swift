import Foundation
import Darwin

enum IgnoreError: Error, LocalizedError {
    case corrupt, ignored, invalidDirectory
    var errorDescription: String? {
        switch self {
        case .corrupt: return "忽略配置无法安全读取，清理已阻止。请检查配置后重新载入；不会自动清空规则。"
        case .ignored: return "文件被当前忽略或区域排除规则保护，本次未处理。"
        case .invalidDirectory: return "只能忽略已支持扫描区域内、未重定向的子目录。"
        }
    }
}

struct IgnoredDirectory: Codable, Hashable, Identifiable, Sendable {
    let root: String
    let path: String
    var id: String { root + "|" + path }
}

struct IgnorePolicy: Codable, Sendable, Equatable {
    var schemaVersion = 1
    var applicationIDs: Set<String> = []
    var directories: [IgnoredDirectory] = []

    func validate() throws {
        guard schemaVersion == 1,
              applicationIDs.allSatisfy({ !$0.isEmpty && !$0.contains("/") && !$0.contains(" ") }),
              Set(directories).count == directories.count,
              directories.allSatisfy({ $0.root.hasPrefix("/") && $0.path.hasPrefix($0.root + "/") &&
                  URL(fileURLWithPath: $0.root).standardizedFileURL.path == $0.root &&
                  URL(fileURLWithPath: $0.path).standardizedFileURL.path == $0.path })
        else { throw IgnoreError.corrupt }
    }

    func ignores(_ file: FileSnapshot, ownerID: String?) -> Bool {
        if let ownerID, applicationIDs.contains(ownerID) { return true }
        return directories.contains { $0.root == file.root &&
            (file.path == $0.path || file.path.hasPrefix($0.path + "/")) }
    }

    mutating func addDirectory(_ url: URL, root: URL) throws {
        let path = url.standardizedFileURL.path
        let base = root.standardizedFileURL.path
        guard path.hasPrefix(base + "/"), path == url.resolvingSymlinksInPath().path,
              base == root.resolvingSymlinksInPath().path,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else { throw IgnoreError.invalidDirectory }
        let item = IgnoredDirectory(root: base, path: path)
        if !directories.contains(item) { directories.append(item) }
        try validate()
    }
}

struct IgnoreStore: Sendable {
    let url: URL
    static var application: IgnoreStore {
        IgnoreStore(url: PlanStore.application.directory.deletingLastPathComponent().appendingPathComponent("IgnoreRules.json"))
    }

    func load() throws -> IgnorePolicy {
        try CompatibilityGuard.check(url.deletingLastPathComponent())
        guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw IgnoreError.corrupt }
        var status = stat()
        if lstat(url.path, &status) == 0 {
            guard status.st_mode & S_IFMT == S_IFREG else { throw IgnoreError.corrupt }
        } else if errno != ENOENT { throw IgnoreError.corrupt }
        do {
            let data = try Data(contentsOf: url)
            let policy = try JSONDecoder().decode(IgnorePolicy.self, from: data)
            try policy.validate()
            return policy
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // Only a genuinely absent configuration means no new exclusions.
            guard lstat(url.path, &status) != 0 && errno == ENOENT else { throw IgnoreError.corrupt }
            return IgnorePolicy()
        } catch { throw IgnoreError.corrupt }
    }

    func save(_ policy: IgnorePolicy) throws {
        try update { $0 = policy }
    }

    func update(_ change: (inout IgnorePolicy) throws -> Void) throws {
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        guard parent.standardizedFileURL.path == parent.resolvingSymlinksInPath().path,
              url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw IgnoreError.corrupt }
        let lease = try OperationLease(directory: parent.appendingPathComponent("Operations"))
        defer { withExtendedLifetime(lease) {} }
        // Refuse to replace a damaged configuration with an empty/default policy.
        var policy = try load()
        try change(&policy)
        try policy.validate()
        let data = try JSONEncoder().encode(policy)
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

struct CandidatePolicy: Sendable {
    let ignores: IgnorePolicy
    let excludedAreas: Set<String>
    let home: URL
    let catalog: [String: AppIdentity]

    init(ignores: IgnorePolicy, excludedAreas: Set<String>, home: URL, catalog: [String: AppIdentity]) {
        self.ignores = ignores; self.excludedAreas = excludedAreas; self.home = home
        var known = catalog
        for id in ignores.applicationIDs where known[id] == nil {
            known[id] = AppIdentity(id: id, name: id, appPath: nil)
        }
        self.catalog = known
    }

    func permits(_ file: FileSnapshot) -> Bool {
        let areaID = String(file.root.dropFirst(home.path.count + 1))
        guard !excludedAreas.contains(areaID), !ignores.ignores(file, ownerID: nil) else { return false }
        guard !ignores.applicationIDs.isEmpty else { return true }
        let owner = CandidateRules.context(file, home: home, catalog: catalog).owner?.id
        return !ignores.ignores(file, ownerID: owner)
    }

    func filter(_ results: [AreaResult]) -> [AreaResult] {
        if ignores.applicationIDs.isEmpty && ignores.directories.isEmpty && excludedAreas.isEmpty { return results }
        return results.map { area in
            var result = area
            let rejected = Set(area.candidates.filter { !permits($0) }.map(\.path))
            result.removeCandidates(paths: rejected)
            return result
        }
    }
}
