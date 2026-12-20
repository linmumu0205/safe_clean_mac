import Foundation
import Darwin

enum OperationState: String, Codable, Sendable {
    case prepared, trashed, restoring, restored, failed
}

struct FileOperation: Codable, Identifiable, Sendable {
    var schemaVersion = 1
    let id: UUID
    let createdAt: Date
    let source: FileSnapshot
    var state: OperationState
    var trashPath: String?
    var trashSnapshot: FileSnapshot?
    var message: String?
    var restoredPath: String?
}

extension FileOperation {
    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        let version = try data.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        self.init(id: try data.decode(UUID.self, forKey: .id),
                  createdAt: try data.decode(Date.self, forKey: .createdAt),
                  source: try data.decode(FileSnapshot.self, forKey: .source),
                  state: try data.decode(OperationState.self, forKey: .state),
                  trashPath: try data.decodeIfPresent(String.self, forKey: .trashPath),
                  trashSnapshot: try data.decodeIfPresent(FileSnapshot.self, forKey: .trashSnapshot),
                  message: try data.decodeIfPresent(String.self, forKey: .message),
                  restoredPath: try data.decodeIfPresent(String.self, forKey: .restoredPath))
    }
}

struct OperationStore {
    let directory: URL

    static var application: OperationStore {
        OperationStore(directory: PlanStore.application.directory.deletingLastPathComponent()
            .appendingPathComponent("Operations"))
    }

    func recent(stop: ScanCancellation? = nil) throws -> [FileOperation] {
        try CompatibilityGuard.check(directory.deletingLastPathComponent())
        var info = stat()
        if lstat(directory.path, &info) != 0 {
            if errno == ENOENT { return [] }
            throw UpgradeError.corrupt
        }
        guard info.st_mode & S_IFMT == S_IFDIR, directory.resolvingSymlinksInPath().path == directory.path else { throw UpgradeError.corrupt }
        let legacy = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { url in
                if stop?.isCancelled == true { throw CancellationError() }
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent)
                else { throw CocoaError(.fileReadCorruptFile) }
                return try loadLegacy(id)
            }
        var byID: [UUID: FileOperation] = [:]
        for record in legacy {
            guard byID[record.id] == nil else { throw CocoaError(.fileReadCorruptFile) }
            byID[record.id] = record
        }
        if try PrivateDataFile.exists(directory.appendingPathComponent("operations.sqlite3")) {
            for record in try OperationDatabase(reading: directory).read(stop: stop) { byID[record.id] = record }
        } else if let marker = try CompatibilityGuard.manifest(at: directory.deletingLastPathComponent()),
                  marker.minimumReader >= 3 { throw UpgradeError.database }
        return byID.values.sorted { $0.createdAt > $1.createdAt }
    }

    func write(_ operation: FileOperation) throws {
        try CompatibilityGuard.check(directory.deletingLastPathComponent())
        try OperationDatabase(directory: directory).write(operation)
    }

    func load(_ id: UUID) throws -> FileOperation {
        guard let record = try find(id) else { throw CocoaError(.fileReadNoSuchFile) }
        return record
    }

    func find(_ id: UUID) throws -> FileOperation? {
        try CompatibilityGuard.check(directory.deletingLastPathComponent())
        if try PrivateDataFile.exists(directory.appendingPathComponent("operations.sqlite3")),
           let record = try OperationDatabase(reading: directory).read(id: id).first { return record }
        guard try PrivateDataFile.exists(directory.appendingPathComponent(id.uuidString + ".json")) else { return nil }
        return try loadLegacy(id)
    }

    private func loadLegacy(_ id: UUID) throws -> FileOperation {
        let target = directory.appendingPathComponent(id.uuidString + ".json")
        guard target.standardizedFileURL.path == target.resolvingSymlinksInPath().path
        else { throw PlanError.redirectedPath }
        let operation = try JSONDecoder().decode(FileOperation.self, from: Data(contentsOf: target))
        guard operation.id == id else { throw CocoaError(.fileReadCorruptFile) }
        return operation
    }
}

protocol TrashService {
    func trash(_ source: URL) throws -> URL
    func trash(snapshot: FileSnapshot) throws -> URL
}

extension TrashService {
    func trash(snapshot: FileSnapshot) throws -> URL {
        try snapshot.revalidate()
        return try trash(URL(fileURLWithPath: snapshot.path))
    }
}

struct SystemTrash: TrashService {
    func trash(snapshot: FileSnapshot) throws -> URL {
        let reference = try snapshot.operationReference()
        return URL(fileURLWithPath: try reference.trash())
    }
    func trash(_ source: URL) throws -> URL {
        var destination: NSURL?
        try FileManager.default.trashItem(at: source, resultingItemURL: &destination)
        guard let destination else { throw CocoaError(.fileNoSuchFile) }
        return destination as URL
    }
}

struct CleaningExecutor<Service: TrashService> {
    let store: OperationStore
    let service: Service
    let allowedRoots: [URL]
    let trashRoot: URL
    var checkCleanupPolicy: ((FileSnapshot) throws -> Void)? = nil

    private func absent(_ path: String) -> Bool {
        var value = stat()
        return lstat(path, &value) != 0 && errno == ENOENT
    }

    func sameMovedFile(_ current: FileSnapshot, _ source: FileSnapshot) -> Bool {
        current.device == source.device && current.inode == source.inode &&
        current.size == source.size && current.modifiedSeconds == source.modifiedSeconds &&
        current.modifiedNanos == source.modifiedNanos
    }

    func reconcile(_ id: UUID) throws -> FileOperation {
        let lease = try OperationLease(directory: store.directory)
        defer { withExtendedLifetime(lease) {} }
        try CompatibilityGuard.check(store.directory.deletingLastPathComponent())
        var operation = try store.load(id)
        try authorize(operation.source)
        guard operation.state == .prepared || operation.state == .restoring else { return operation }
        let restoredURL = URL(fileURLWithPath: operation.restoredPath ?? operation.source.path)
        let restoredRoot = operation.restoredPath == nil ? URL(fileURLWithPath: operation.source.root)
            : restoredURL.deletingLastPathComponent()
        if operation.state == .restoring,
           let current = try? FileSnapshot.capture(url: restoredURL, root: restoredRoot),
           sameMovedFile(current, operation.source),
           let trashPath = operation.trashPath,
           absent(trashPath) {
            operation.state = .restored
            operation.message = "Recovered completed restoration"
        } else if absent(operation.source.path),
                  let recovered = try recoverTrashSnapshot(operation) {
            operation.trashPath = recovered.path
            operation.trashSnapshot = recovered
            operation.state = .trashed
            operation.message = "Recovered interrupted trash operation"
        } else {
            // An absent source alone cannot prove a trash operation succeeded.
            operation.message = "Interrupted operation requires manual inspection"
        }
        try store.write(operation)
        return operation
    }

    private func recoverTrashSnapshot(_ operation: FileOperation) throws -> FileSnapshot? {
        if let saved = operation.trashSnapshot {
            guard saved.root == trashRoot.standardizedFileURL.path,
                  operation.trashPath == saved.path,
                  sameMovedFile(saved, operation.source),
                  (try? saved.revalidate()) != nil else { return nil }
            return saved
        }
        if let path = operation.trashPath {
            guard let candidate = try? FileSnapshot.capture(url: URL(fileURLWithPath: path), root: trashRoot),
                  sameMovedFile(candidate, operation.source) else { return nil }
            return candidate
        }
        // If interruption happened before the destination was journaled, inspect
        // only immediate Trash children. Never infer success from a filename.
        guard trashRoot.standardizedFileURL.path == trashRoot.resolvingSymlinksInPath().path,
              let iterator = FileManager.default.enumerator(at: trashRoot,
                includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants]) else { return nil }
        var matches: [FileSnapshot] = []
        var count = 0
        while let url = iterator.nextObject() as? URL {
            count += 1
            guard count <= 10000 else { return nil }
            if let candidate = try? FileSnapshot.capture(url: url, root: trashRoot),
               sameMovedFile(candidate, operation.source) { matches.append(candidate) }
            if matches.count > 1 { return nil }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private func authorize(_ source: FileSnapshot) throws {
        guard allowedRoots.contains(where: { $0.standardizedFileURL.path == source.root })
        else { throw PlanError.outsideArea }
    }

    func apply(_ source: FileSnapshot, id: UUID = UUID(), stage: (CleanupStage) -> Void = { _ in }) throws -> FileOperation {
        stage(.validating)
        let lease = try OperationLease(directory: store.directory)
        defer { withExtendedLifetime(lease) {} }
        try CompatibilityGuard.check(store.directory.deletingLastPathComponent())
        guard try store.find(id) == nil else { throw CocoaError(.fileWriteFileExists) }
        try authorize(source)
        try checkCleanupPolicy?(source)
        try source.revalidate()
        var operation = FileOperation(id: id, createdAt: Date(), source: source, state: .prepared)
        // A durable intent must exist before any filesystem mutation.
        stage(.journaling)
        try store.write(operation)
        var moveAttempted = false
        do {
            try source.revalidate()
            try checkCleanupPolicy?(source)
            stage(.moving)
            moveAttempted = true
            let destination = try service.trash(snapshot: source)
            operation.trashPath = destination.path
            stage(.committing)
            try store.write(operation)
            let moved = try FileSnapshot.capture(url: destination, root: trashRoot)
            guard source.device == moved.device, source.inode == moved.inode,
                  source.size == moved.size, source.modifiedSeconds == moved.modifiedSeconds,
                  source.modifiedNanos == moved.modifiedNanos else { throw PlanError.changedFile }
            operation.trashSnapshot = moved
            operation.state = .trashed
            try store.write(operation)
            return operation
        } catch {
            // Prepared records with a trash path require reconciliation, never blind retry.
            if !moveAttempted { operation.state = .failed }
            operation.message = error.localizedDescription
            try? store.write(operation)
            throw error
        }
    }

    func restore(_ id: UUID, expected: BatchFile? = nil, checkpoint: (String) -> Void = { _ in }) throws -> FileOperation {
        let lease = try OperationLease(directory: store.directory)
        defer { withExtendedLifetime(lease) {} }
        try CompatibilityGuard.check(store.directory.deletingLastPathComponent())
        var operation = try store.load(id)
        try authorize(operation.source)
        if let expected {
            guard expected.id == id, expected.source == operation.source,
                  expected.parent != nil, expected.parent == RestoreParent(operation.source),
                  expected.trash == operation.trashSnapshot else { throw PlanError.changedFile }
        }
        guard eligibility(operation) == .ready else { throw PlanError.changedFile }
        guard operation.state == .trashed, let snapshot = operation.trashSnapshot,
              operation.trashPath == snapshot.path, snapshot.root == trashRoot.standardizedFileURL.path,
              sameMovedFile(snapshot, operation.source)
        else { throw CocoaError(.fileReadCorruptFile) }
        try snapshot.revalidate()
        let destination = URL(fileURLWithPath: operation.source.path)
        guard destination.deletingLastPathComponent().resolvingSymlinksInPath().path ==
              destination.deletingLastPathComponent().standardizedFileURL.path
        else { throw PlanError.redirectedPath }
        let parent = destination.deletingLastPathComponent()
        guard let target = SCMRestoreTarget(path: destination.path) else { throw PlanError.redirectedPath }
        func sameParent() -> Bool {
            parent.resolvingSymlinksInPath().path == parent.path && target.matchesParent(parent.path) &&
                (expected == nil || expected?.parent == RestoreParent(operation.source))
        }
        guard sameParent() else { throw PlanError.redirectedPath }
        operation.state = .restoring
        try store.write(operation)
        do {
            checkpoint("restore-intent")
            let reference = try snapshot.operationReference()
            guard sameParent() else { throw PlanError.redirectedPath }
            try reference.move(toTarget: target)
            checkpoint("restore-moved")
            guard sameParent() else { throw PlanError.redirectedPath }
            let actualPath = destination.path
            operation.restoredPath = actualPath
            try store.write(operation)
            let actualURL = URL(fileURLWithPath: actualPath)
            let restored = try FileSnapshot.capture(url: actualURL, root: actualURL.deletingLastPathComponent())
            guard sameMovedFile(restored, operation.source) else { throw PlanError.changedFile }
            operation.state = .restored
            try store.write(operation)
            return operation
        } catch {
            // Retain the intent for interrupted/ambiguous operations; don't infer success.
            operation.message = error.localizedDescription
            if (try? snapshot.revalidate()) != nil { operation.state = .trashed }
            try? store.write(operation)
            throw error
        }
    }
}
