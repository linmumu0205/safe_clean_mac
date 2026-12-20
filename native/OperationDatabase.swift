import Foundation
import SQLite3

final class OperationDatabase {
    private let db: OpaquePointer
    private var isOpen = true
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(reading directory: URL) throws {
        try CompatibilityGuard.check(directory.deletingLastPathComponent())
        let url = directory.appendingPathComponent("operations.sqlite3")
        db = try DatabaseUpgrade.open(url, readonly: true)
        do { _ = try DatabaseUpgrade.schema(db) }
        catch { sqlite3_close(db); isOpen = false; throw error }
    }

    init(directory: URL) throws {
        let fm = FileManager.default
        try CompatibilityGuard.check(directory.deletingLastPathComponent())
        let databaseURL = directory.appendingPathComponent("operations.sqlite3")
        let existingVersion = try DatabaseUpgrade.inspect(databaseURL)
        if existingVersion == nil,
           let marker = try CompatibilityGuard.manifest(at: directory.deletingLastPathComponent()),
           marker.minimumReader >= 3 { throw UpgradeError.database }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("operations.sqlite3")
        for path in [directory, url, URL(fileURLWithPath: url.path + "-wal"),
                     URL(fileURLWithPath: url.path + "-shm")] {
            guard path.standardizedFileURL.path == path.resolvingSymlinksInPath().path
            else { throw PlanError.redirectedPath }
        }
        var handle: OpaquePointer?
        let opened = sqlite3_open_v2(url.path, &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard opened == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw NSError(domain: "SafeCleanSQLite", code: Int(opened))
        }
        db = handle
        do {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            sqlite3_busy_timeout(db, 5000)
            try execute("PRAGMA journal_mode=WAL")
            try execute("PRAGMA synchronous=FULL")
            try execute("PRAGMA fullfsync=ON")
            try execute("CREATE TABLE IF NOT EXISTS operations (id TEXT PRIMARY KEY, payload BLOB NOT NULL)")
            if existingVersion == nil { try execute("PRAGMA user_version=1") }
        } catch {
            sqlite3_close(db)
            isOpen = false
            throw error
        }
    }

    deinit { if isOpen { sqlite3_close(db) } }

    private func error(_ code: Int32) -> NSError {
        NSError(domain: "SafeCleanSQLite", code: Int(code),
                userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    private func execute(_ sql: String) throws {
        let code = sqlite3_exec(db, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw error(code) }
    }

    func write(_ operation: FileOperation) throws {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(db,
            "INSERT INTO operations(id,payload) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload",
            -1, &statement, nil)
        guard code == SQLITE_OK, let statement else { throw error(code) }
        defer { sqlite3_finalize(statement) }
        let payload = try JSONEncoder().encode(operation)
        guard payload.count <= Int(Int32.max) else { throw CocoaError(.fileWriteOutOfSpace) }
        let boundID = operation.id.uuidString.withCString {
            sqlite3_bind_text(statement, 1, $0, -1, transient)
        }
        let boundPayload = payload.withUnsafeBytes {
            sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32(payload.count), transient)
        }
        guard boundID == SQLITE_OK, boundPayload == SQLITE_OK else { throw error(sqlite3_errcode(db)) }
        let saved = sqlite3_step(statement)
        guard saved == SQLITE_DONE else { throw error(saved) }
    }

    func read(id: UUID? = nil, stop: ScanCancellation? = nil) throws -> [FileOperation] {
        var statement: OpaquePointer?
        let sql = id == nil ? "SELECT id,payload FROM operations" : "SELECT id,payload FROM operations WHERE id=?"
        let code = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else { throw error(code) }
        defer { sqlite3_finalize(statement) }
        if let id {
            let bound = id.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, transient) }
            guard bound == SQLITE_OK else { throw error(bound) }
        }
        var records: [FileOperation] = []
        while true {
            if stop?.isCancelled == true { throw CancellationError() }
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return records }
            guard step == SQLITE_ROW else { throw error(step) }
            guard let storedID = sqlite3_column_text(statement, 0),
                  let bytes = sqlite3_column_blob(statement, 1) else { throw CocoaError(.fileReadCorruptFile) }
            let count = Int(sqlite3_column_bytes(statement, 1))
            let record = try JSONDecoder().decode(FileOperation.self, from: Data(bytes: bytes, count: count))
            guard record.id.uuidString == String(cString: storedID) else { throw CocoaError(.fileReadCorruptFile) }
            records.append(record)
        }
    }
}
