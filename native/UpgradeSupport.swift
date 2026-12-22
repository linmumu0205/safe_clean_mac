import Foundation
import SQLite3
import CryptoKit
import Darwin

enum UpgradeError: Error, LocalizedError {
    case incompatible, interrupted, corrupt, database, backup
    var errorDescription: String? {
        switch self {
        case .incompatible: return "数据来自不兼容的版本，请退出并使用匹配或更新的应用。已阻止读取和写入，不会重置数据。"
        case .interrupted: return "数据升级尚未完成，已阻止文件操作。请重试兼容检查，勿删除迁移标记。"
        case .corrupt: return "数据或兼容标记无法核验，升级已停止。原数据保留，请检查备份和错误记录。"
        case .database: return "数据库版本、结构或完整性不符合预期，升级已停止。"
        case .backup: return "升级备份未完成或校验失败，未授权继续迁移。请检查可用空间与权限。"
        }
    }
}

enum AppDataVersion {
    static let application = "0.6.0"
    static let build = 8
    static let reader = 3
    static let database = 1
}

struct CompatibilityManifest: Codable {
    var formatVersion = 1
    var minimumReader = AppDataVersion.reader
    var minimumWriterBuild = AppDataVersion.build
    var databaseSchema = AppDataVersion.database
    var lastWriterBuild = AppDataVersion.build
    var applicationVersion = AppDataVersion.application
    var backupID: UUID
}

enum PrivateDataFile {
    static func directory(_ url: URL) throws {
        guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw UpgradeError.corrupt }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw UpgradeError.backup }
        defer { close(fd) }
        var value = stat()
        guard fstat(fd, &value) == 0, value.st_uid == geteuid(),
              fchmod(fd, value.st_mode & 0o700) == 0 else { throw UpgradeError.backup }
    }

    static func exists(_ url: URL) throws -> Bool {
        guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw UpgradeError.corrupt }
        var value = stat()
        if lstat(url.path, &value) == 0 {
            guard value.st_mode & S_IFMT == S_IFREG else { throw UpgradeError.corrupt }
            return true
        }
        guard errno == ENOENT else { throw UpgradeError.corrupt }
        return false
    }

    static func write(_ data: Data, to url: URL) throws {
        let parent = url.deletingLastPathComponent()
        guard parent.standardizedFileURL.path == parent.resolvingSymlinksInPath().path else { throw UpgradeError.corrupt }
        try directory(parent)
        _ = try exists(url)
        let stage = parent.appendingPathComponent("." + UUID().uuidString + ".upgrade-tmp")
        let fd = open(stage.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw UpgradeError.backup }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close(); try? FileManager.default.removeItem(at: stage) }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        guard fcntl(fd, F_FULLFSYNC) == 0, rename(stage.path, url.path) == 0 else { throw UpgradeError.backup }
        let directoryFD = open(parent.path, O_RDONLY | O_CLOEXEC)
        guard directoryFD >= 0 else { throw UpgradeError.backup }
        defer { close(directoryFD) }
        guard fsync(directoryFD) == 0 else { throw UpgradeError.backup }
    }
}

enum CompatibilityGuard {
    static func manifest(at base: URL) throws -> CompatibilityManifest? {
        let url = base.appendingPathComponent("Compatibility.json")
        guard try PrivateDataFile.exists(url) else { return nil }
        do { return try JSONDecoder().decode(CompatibilityManifest.self, from: Data(contentsOf: url)) }
        catch { throw UpgradeError.corrupt }
    }

    static func validate(_ manifest: CompatibilityManifest, reader: Int = AppDataVersion.reader,
                         build: Int = AppDataVersion.build) throws {
        guard manifest.formatVersion == 1, manifest.minimumReader > 0,
              manifest.minimumWriterBuild > 0, manifest.lastWriterBuild >= manifest.minimumWriterBuild,
              manifest.databaseSchema >= 1 else { throw UpgradeError.incompatible }
        guard manifest.minimumReader <= reader, manifest.minimumWriterBuild <= build,
              manifest.lastWriterBuild <= build, manifest.databaseSchema <= AppDataVersion.database
        else { throw UpgradeError.incompatible }
    }

    static func check(_ base: URL) throws {
        if let marker = try manifest(at: base) { try validate(marker) }
        if try PrivateDataFile.exists(base.appendingPathComponent("UpgradePending.json")) { throw UpgradeError.interrupted }
    }
}

enum DatabaseUpgrade {
    static func open(_ url: URL, readonly: Bool) throws -> OpaquePointer {
        guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw UpgradeError.database }
        for suffix in ["", "-wal", "-shm"] {
            _ = try PrivateDataFile.exists(URL(fileURLWithPath: url.path + suffix))
        }
        var db: OpaquePointer?
        let flags = readonly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        let result = sqlite3_open_v2(url.path, &db, flags | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }; throw UpgradeError.database
        }
        sqlite3_busy_timeout(db, 1500)
        return db
    }

    static func rows(_ db: OpaquePointer, _ sql: String) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw UpgradeError.database }
        defer { sqlite3_finalize(statement) }
        var result: [[String]] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw UpgradeError.database }
            result.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
            })
        }
    }

    static func schema(_ db: OpaquePointer, integrity: Bool = false) throws -> Int {
        guard let version = try rows(db, "PRAGMA user_version").first?.first.flatMap(Int.init),
              (0...AppDataVersion.database).contains(version) else { throw UpgradeError.incompatible }
        let tables = try rows(db, "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
        guard tables == [["operations"]] else { throw UpgradeError.database }
        let columns = try rows(db, "PRAGMA table_info(operations)")
        guard columns.count == 2, columns[0][1] == "id", columns[0][2].uppercased() == "TEXT", columns[0][5] == "1",
              columns[1][1] == "payload", columns[1][2].uppercased() == "BLOB", columns[1][3] == "1",
              try rows(db, "SELECT name FROM sqlite_master WHERE type IN ('trigger','view')").isEmpty else { throw UpgradeError.database }
        if integrity, try rows(db, "PRAGMA quick_check") != [["ok"]] { throw UpgradeError.database }
        return version
    }

    static func inspect(_ url: URL, validateRecords: Bool = false) throws -> Int? {
        guard try PrivateDataFile.exists(url) else { return nil }
        let db = try open(url, readonly: true)
        defer { sqlite3_close(db) }
        let version = try schema(db, integrity: validateRecords)
        if validateRecords {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT id,payload FROM operations", -1, &statement, nil) == SQLITE_OK,
                  let statement else { throw UpgradeError.database }
            defer { sqlite3_finalize(statement) }
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 1),
                      let id = sqlite3_column_text(statement, 0) else { throw UpgradeError.database }
                let record = try JSONDecoder().decode(FileOperation.self,
                    from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1))))
                guard record.id.uuidString == String(cString: id) else { throw UpgradeError.database }
            }
        }
        return version
    }

    static func backup(from source: URL, to target: URL) throws {
        guard !(try PrivateDataFile.exists(target)) else { throw UpgradeError.backup }
        try PrivateDataFile.write(Data(), to: target)
        let sourceDB = try open(source, readonly: true)
        defer { sqlite3_close(sourceDB) }
        let destinationDB = try open(target, readonly: false)
        defer { sqlite3_close(destinationDB) }
        guard let backup = sqlite3_backup_init(destinationDB, "main", sourceDB, "main") else { throw UpgradeError.backup }
        var step: Int32 = SQLITE_OK
        var attempts = 0
        let started = Date()
        repeat {
            step = sqlite3_backup_step(backup, 128)
            if step == SQLITE_BUSY || step == SQLITE_LOCKED { sqlite3_sleep(25) }
            attempts += 1
        } while (step == SQLITE_OK || step == SQLITE_BUSY || step == SQLITE_LOCKED) && attempts < 2000 && Date().timeIntervalSince(started) < 10
        let finish = sqlite3_backup_finish(backup)
        guard step == SQLITE_DONE, finish == SQLITE_OK else { throw UpgradeError.backup }
        _ = try schema(destinationDB, integrity: true)
        guard try rows(destinationDB, "PRAGMA journal_mode=DELETE") == [["delete"]] else { throw UpgradeError.backup }
        let fd = Darwin.open(target.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw UpgradeError.backup }
        defer { Darwin.close(fd) }
        guard fcntl(fd, F_FULLFSYNC) == 0 else { throw UpgradeError.backup }
    }

    static func migrate(_ url: URL) throws {
        if !(try PrivateDataFile.exists(url)) {
            // Before build 7 a never-used journal did not exist. Never manufacture an
            // empty database when existing batch or WAL evidence requires one.
            let batches = BatchStore(directory: url.deletingLastPathComponent().appendingPathComponent("Batches"))
            guard try batches.identifiers(checkCompatibility: false).isEmpty,
                  try !PrivateDataFile.exists(URL(fileURLWithPath: url.path + "-wal")),
                  try !PrivateDataFile.exists(URL(fileURLWithPath: url.path + "-shm")) else { throw UpgradeError.database }
            let empty = try open(url, readonly: false)
            defer { sqlite3_close(empty) }
            guard chmod(url.path, 0o600) == 0,
                  sqlite3_exec(empty, "BEGIN IMMEDIATE; CREATE TABLE operations (id TEXT PRIMARY KEY, payload BLOB NOT NULL); PRAGMA user_version=1; COMMIT", nil, nil, nil) == SQLITE_OK
            else { throw UpgradeError.database }
            return
        }
        let db = try open(url, readonly: false)
        defer { sqlite3_close(db) }
        guard try schema(db) == 0 else { return }
        guard sqlite3_exec(db, "PRAGMA synchronous=FULL; PRAGMA fullfsync=ON; BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK
        else { throw UpgradeError.database }
        do {
            guard sqlite3_exec(db, "PRAGMA user_version=1; COMMIT", nil, nil, nil) == SQLITE_OK else { throw UpgradeError.database }
            guard try schema(db) == AppDataVersion.database else { throw UpgradeError.database }
        } catch { sqlite3_exec(db, "ROLLBACK", nil, nil, nil); throw error }
    }
}

struct UpgradeBackup: Codable {
    var formatVersion = 1
    let id: UUID
    let files: [String: String]
}

struct UpgradePending: Codable {
    var formatVersion = 1
    let backupID: UUID
    var targetBuild = AppDataVersion.build
}

struct UpgradeResult: Sendable {
    let backup: URL?
    let resumed: Bool
}

struct UpgradeCoordinator {
    let base: URL
    let preferences: ScanPreferences
    var checkpoint: (String) throws -> Void = { _ in }

    static var application: UpgradeCoordinator {
        UpgradeCoordinator(base: PlanStore.application.directory.deletingLastPathComponent(), preferences: ScanPreferences(defaults: .standard))
    }

    private var databaseURL: URL { base.appendingPathComponent("Operations/operations.sqlite3") }
    private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private func jsonFiles(_ folder: String) throws -> [URL] {
        let directory = base.appendingPathComponent(folder)
        guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path else { throw UpgradeError.corrupt }
        var value = stat()
        if lstat(directory.path, &value) != 0 {
            guard errno == ENOENT else { throw UpgradeError.corrupt }
            return []
        }
        guard value.st_mode & S_IFMT == S_IFDIR else { throw UpgradeError.corrupt }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
    }

    private func validateData() throws -> [URL] {
        var files: [URL] = []
        for url in try jsonFiles("Plans") {
            guard try PrivateDataFile.exists(url) else { throw UpgradeError.corrupt }
            let plan = try JSONDecoder().decode(CleaningPlan.self, from: Data(contentsOf: url))
            guard plan.schemaVersion == 1, plan.days >= 30,
                  UUID(uuidString: url.deletingPathExtension().lastPathComponent) == plan.id,
                  Set(plan.files.map(\.path)).count == plan.files.count else { throw UpgradeError.corrupt }
            files.append(url)
        }
        for url in try jsonFiles("Operations") {
            guard try PrivateDataFile.exists(url) else { throw UpgradeError.corrupt }
            let record = try JSONDecoder().decode(FileOperation.self, from: Data(contentsOf: url))
            guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) == record.id else { throw UpgradeError.corrupt }
            files.append(url)
        }
        let ignoreURL = base.appendingPathComponent("IgnoreRules.json")
        if try PrivateDataFile.exists(ignoreURL) {
            try JSONDecoder().decode(IgnorePolicy.self, from: Data(contentsOf: ignoreURL)).validate()
            files.append(ignoreURL)
        }
        _ = try preferences.validatedExcludedAreas()
        _ = try DatabaseUpgrade.inspect(databaseURL, validateRecords: true)
        files += try BatchStore(directory: base.appendingPathComponent("Operations/Batches")).dataFilesForUpgrade()
        return files
    }

    private func verifyBackup(_ id: UUID) throws -> URL {
        let directory = base.appendingPathComponent("Backups/" + id.uuidString)
        let manifestURL = directory.appendingPathComponent("Backup.json")
        guard try PrivateDataFile.exists(manifestURL) else { throw UpgradeError.backup }
        let backup = try JSONDecoder().decode(UpgradeBackup.self, from: Data(contentsOf: manifestURL))
        guard backup.formatVersion == 1, backup.id == id, backup.files["Preferences.json"] != nil else { throw UpgradeError.backup }
        for (relative, hash) in backup.files {
            let file = directory.appendingPathComponent(relative)
            guard file.standardizedFileURL.path.hasPrefix(directory.path + "/"), try PrivateDataFile.exists(file),
                  digest(try Data(contentsOf: file)) == hash else { throw UpgradeError.backup }
        }
        return directory
    }

    func prepare() throws -> UpgradeResult {
        if let existing = try CompatibilityGuard.manifest(at: base) { try CompatibilityGuard.validate(existing) }
        let lease = try OperationLease(directory: base.appendingPathComponent("Operations"))
        defer { withExtendedLifetime(lease) {} }
        let manifest = try CompatibilityGuard.manifest(at: base)
        if let manifest { try CompatibilityGuard.validate(manifest) }
        let files = try validateData()
        let pendingURL = base.appendingPathComponent("UpgradePending.json")
        let hasPending = try PrivateDataFile.exists(pendingURL)
        // From build 7 even a user with no operations has a versioned journal.
        if let manifest, manifest.lastWriterBuild >= 7 {
            let databaseVersion = try DatabaseUpgrade.inspect(databaseURL)
            guard databaseVersion == manifest.databaseSchema else { throw UpgradeError.database }
        }
        if let manifest, manifest.lastWriterBuild == AppDataVersion.build, !hasPending {
            return UpgradeResult(backup: nil, resumed: false)
        }
        let id: UUID
        let backupDirectory: URL
        if hasPending {
            let pending = try JSONDecoder().decode(UpgradePending.self, from: Data(contentsOf: pendingURL))
            guard pending.formatVersion == 1, pending.targetBuild == AppDataVersion.build else { throw UpgradeError.incompatible }
            id = pending.backupID
            backupDirectory = try verifyBackup(id)
        } else {
            id = UUID()
            backupDirectory = base.appendingPathComponent("Backups/" + id.uuidString)
            try PrivateDataFile.directory(base.appendingPathComponent("Backups"))
            try PrivateDataFile.directory(backupDirectory)
            var hashes: [String: String] = [:]
            for file in files {
                let prefix = base.resolvingSymlinksInPath().path + "/"
                let canonical = file.resolvingSymlinksInPath().path
                guard canonical.hasPrefix(prefix) else { throw UpgradeError.corrupt }
                let relative = String(canonical.dropFirst(prefix.count))
                let data = try Data(contentsOf: file)
                try PrivateDataFile.write(data, to: backupDirectory.appendingPathComponent(relative))
                hashes[relative] = digest(data)
            }
            let prefData = try JSONEncoder().encode(preferences.validatedExcludedAreas().sorted())
            try PrivateDataFile.write(prefData, to: backupDirectory.appendingPathComponent("Preferences.json"))
            hashes["Preferences.json"] = digest(prefData)
            if try PrivateDataFile.exists(databaseURL) {
                let destination = backupDirectory.appendingPathComponent("Operations/operations.sqlite3")
                try DatabaseUpgrade.backup(from: databaseURL, to: destination)
                hashes["Operations/operations.sqlite3"] = digest(try Data(contentsOf: destination))
            }
            let backup = UpgradeBackup(id: id, files: hashes)
            try PrivateDataFile.write(JSONEncoder().encode(backup), to: backupDirectory.appendingPathComponent("Backup.json"))
            _ = try verifyBackup(id)
            try PrivateDataFile.write(JSONEncoder().encode(UpgradePending(backupID: id)), to: pendingURL)
        }
        try checkpoint("backed-up")
        try DatabaseUpgrade.migrate(databaseURL)
        try checkpoint("database-migrated")
        _ = try validateData()
        try checkpoint("before-manifest")
        let completed = CompatibilityManifest(backupID: id)
        try PrivateDataFile.write(JSONEncoder().encode(completed), to: base.appendingPathComponent("Compatibility.json"))
        try FileManager.default.removeItem(at: pendingURL)
        try CompatibilityGuard.check(base)
        return UpgradeResult(backup: backupDirectory, resumed: hasPending)
    }
}
