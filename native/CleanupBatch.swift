import Foundation
import Darwin

enum CleanupStage: String, Codable, Sendable {
    case preparing, validating, journaling, moving, committing, finished
    var title: String {
        switch self {
        case .preparing: return "持久化批次"
        case .validating: return "核验文件"
        case .journaling: return "持久化文件意图"
        case .moving: return "移入废纸篓"
        case .committing: return "提交文件日志"
        case .finished: return "完成收尾"
        }
    }
}

enum BatchState: String, Codable, Sendable {
    case running, completed, partial, stopped, interrupted
    var title: String {
        switch self {
        case .running: return "正在处理"
        case .completed: return "本批次全部完成"
        case .partial: return "本批次部分完成"
        case .stopped: return "已停止后续处理"
        case .interrupted: return "本批次已中断，请核对"
        }
    }
}

enum BatchItemState: String, Codable, Sendable {
    case pending, inFlight, moved, skipped, failed, attention
    var title: String {
        switch self {
        case .pending: return "未处理"
        case .inFlight: return "执行中"
        case .moved: return "已移入废纸篓"
        case .skipped: return "已跳过"
        case .failed: return "失败（未确认移动）"
        case .attention: return "需核对"
        }
    }
}

struct BatchFile: Codable, Identifiable, Sendable {
    let id: UUID
    let source: FileSnapshot
    var trash: FileSnapshot? = nil
    var parent: RestoreParent? = nil
}

struct BatchManifest: Codable, Identifiable, Sendable {
    var formatVersion = 1
    let id: UUID
    let createdAt: Date
    let files: [BatchFile]
    var restoring: Bool { formatVersion == 2 }
    var valid: Bool {
        !files.isEmpty && ((formatVersion == 1 && files.allSatisfy { $0.trash == nil && $0.parent == nil }) ||
            (restoring && files.allSatisfy { $0.trash != nil }))
    }
}

struct BatchHeader: Codable, Sendable {
    var formatVersion = 1
    let id: UUID
    var state: BatchState
    var message: String = ""
}

struct BatchOutcome: Codable, Identifiable, Sendable {
    var formatVersion = 1
    let id: UUID
    var state: BatchItemState
    var reason: String = ""
}

struct BatchCounts: Sendable {
    var moved = 0, skipped = 0, failed = 0, pending = 0, inFlight = 0, attention = 0
    var processed: Int { moved + skipped + failed }
    var total: Int { processed + pending + inFlight + attention }
    mutating func add(_ state: BatchItemState, _ delta: Int = 1) {
        switch state {
        case .moved: moved += delta
        case .skipped: skipped += delta
        case .failed: failed += delta
        case .pending: pending += delta
        case .inFlight: inFlight += delta
        case .attention: attention += delta
        }
    }
}

struct BatchProgress: Sendable {
    let id: UUID
    let counts: BatchCounts
    let stage: CleanupStage
    let path: String
}

struct BatchReport: Identifiable, Sendable {
    let manifest: BatchManifest
    var header: BatchHeader
    var outcomes: [BatchOutcome]
    let counts: BatchCounts
    var id: UUID { manifest.id }
}

struct BatchSummary: Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    let restoring: Bool
    let state: BatchState
    let counts: BatchCounts
    init(_ report: BatchReport) {
        restoring = report.manifest.restoring
        id = report.id; createdAt = report.manifest.createdAt
        state = report.header.state; counts = report.counts
    }
}

// Immutable selection plus small per-item durable records: no whole-batch rewrite per file.
struct BatchStore: Sendable {
    let directory: URL
    var checkpoint: @Sendable (String) throws -> Void = { _ in }
    var base: URL { directory.deletingLastPathComponent().deletingLastPathComponent() }
    static var application: BatchStore { BatchStore(directory: OperationStore.application.directory.appendingPathComponent("Batches")) }

    private func folder(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString) }
    private func encode<T: Encodable>(_ value: T, _ url: URL) throws {
        try CompatibilityGuard.check(base)
        try PrivateDataFile.write(JSONEncoder().encode(value), to: url)
    }

    func create(_ manifest: BatchManifest) throws {
        try CompatibilityGuard.check(base)
        try checkpoint("create")
        guard manifest.valid, Set(manifest.files.map(\.id)).count == manifest.files.count,
              Set(manifest.files.map { $0.source.path }).count == manifest.files.count else { throw UpgradeError.corrupt }
        let lease = try OperationLease(directory: directory.deletingLastPathComponent())
        defer { withExtendedLifetime(lease) {} }
        try CompatibilityGuard.check(base)
        try PrivateDataFile.directory(directory)
        guard !FileManager.default.fileExists(atPath: folder(manifest.id).path) else { throw UpgradeError.corrupt }
        try PrivateDataFile.directory(folder(manifest.id))
        try encode(manifest, folder(manifest.id).appendingPathComponent("Selection.json"))
        try encode(BatchHeader(id: manifest.id, state: .running), folder(manifest.id).appendingPathComponent("Summary.json"))
    }

    func write(_ outcome: BatchOutcome, batch: UUID) throws {
        try CompatibilityGuard.check(base)
        try checkpoint(outcome.state.rawValue)
        let lease = try OperationLease(directory: directory.deletingLastPathComponent())
        defer { withExtendedLifetime(lease) {} }
        try encode(outcome, folder(batch).appendingPathComponent(outcome.id.uuidString + ".json"))
    }

    func write(_ header: BatchHeader) throws {
        try CompatibilityGuard.check(base)
        try checkpoint("summary")
        let lease = try OperationLease(directory: directory.deletingLastPathComponent())
        defer { withExtendedLifetime(lease) {} }
        try encode(header, folder(header.id).appendingPathComponent("Summary.json"))
    }

    func load(_ id: UUID, checkCompatibility: Bool = true, stop: ScanCancellation? = nil) throws -> BatchReport {
        if checkCompatibility { try CompatibilityGuard.check(base) }
        func decode<T: Decodable>(_ name: String, as: T.Type) throws -> T {
            let url = folder(id).appendingPathComponent(name + ".json")
            guard try PrivateDataFile.exists(url) else { throw UpgradeError.corrupt }
            return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
        }
        let manifest = try decode("Selection", as: BatchManifest.self)
        guard manifest.valid, manifest.id == id,
              Set(manifest.files.map(\.id)).count == manifest.files.count,
              Set(manifest.files.map { $0.source.path }).count == manifest.files.count else { throw UpgradeError.corrupt }
        let summary = folder(id).appendingPathComponent("Summary.json")
        let header = try PrivateDataFile.exists(summary) ? decode("Summary", as: BatchHeader.self) :
            BatchHeader(id: id, state: .interrupted, message: "批次准备被中断，未自动继续")
        guard header.formatVersion == 1, header.id == id else { throw UpgradeError.corrupt }
        var outcomes: [BatchOutcome] = []
        var counts = BatchCounts()
        for file in manifest.files {
            if stop?.isCancelled == true { throw CancellationError() }
            let url = folder(id).appendingPathComponent(file.id.uuidString + ".json")
            let outcome = try PrivateDataFile.exists(url) ? decode(file.id.uuidString, as: BatchOutcome.self) :
                BatchOutcome(id: file.id, state: .pending)
            guard outcome.formatVersion == 1, outcome.id == file.id else { throw UpgradeError.corrupt }
            outcomes.append(outcome)
            counts.add(outcome.state)
        }
        return BatchReport(manifest: manifest, header: header, outcomes: outcomes, counts: counts)
    }

    func identifiers(checkCompatibility: Bool = true) throws -> [UUID] {
        if checkCompatibility { try CompatibilityGuard.check(base) }
        var value = stat()
        if lstat(directory.path, &value) != 0 {
            guard errno == ENOENT else { throw UpgradeError.corrupt }
            return []
        }
        guard value.st_mode & S_IFMT == S_IFDIR else { throw UpgradeError.corrupt }
        guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path else { throw PlanError.redirectedPath }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != "mutation.lock" }.compactMap {
                guard let id = UUID(uuidString: $0.lastPathComponent) else { throw UpgradeError.corrupt }
                if !(try PrivateDataFile.exists($0.appendingPathComponent("Selection.json"))) {
                    // A crash during preparation can leave an empty directory, never a file move.
                    let names = try FileManager.default.contentsOfDirectory(atPath: $0.path)
                    guard names.allSatisfy({ $0.hasPrefix(".") && $0.hasSuffix(".upgrade-tmp") }) else { throw UpgradeError.corrupt }
                    return nil
                }
                return id
            }
    }

    func dataFilesForUpgrade() throws -> [URL] {
        var files: [URL] = []
        for id in try identifiers(checkCompatibility: false) {
            let report = try load(id, checkCompatibility: false)
            let allowed = Set(report.manifest.files.map { $0.id.uuidString + ".json" } + ["Selection.json", "Summary.json"])
            for file in try FileManager.default.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: nil) {
                if file.lastPathComponent.hasPrefix(".") && file.lastPathComponent.hasSuffix(".upgrade-tmp") { continue }
                guard allowed.contains(file.lastPathComponent), try PrivateDataFile.exists(file) else { throw UpgradeError.corrupt }
                files.append(file)
            }
        }
        return files
    }
}

struct BatchRunner<Service: TrashService> {
    let store: BatchStore
    let executor: CleaningExecutor<Service>

    func run(_ files: [FileSnapshot], stop: ScanCancellation,
             validate: () throws -> Void = {},
             checkpoint: (String) -> Void = { _ in },
             progress: (BatchProgress) -> Void) throws -> BatchReport {
        let manifest = BatchManifest(id: UUID(), createdAt: Date(), files: files.map { BatchFile(id: UUID(), source: $0) })
        return try perform(manifest, stop: stop, validate: validate, checkpoint: checkpoint, progress: progress)
    }

    func restore(_ records: [FileOperation], parents: [UUID: RestoreParent]? = nil, stop: ScanCancellation, checkpoint: (String) -> Void = { _ in },
                 progress: (BatchProgress) -> Void) throws -> BatchReport {
        let manifest = BatchManifest(formatVersion: 2, id: UUID(), createdAt: Date(),
            files: records.map { BatchFile(id: $0.id, source: $0.source, trash: $0.trashSnapshot,
                                           parent: parents?[$0.id] ?? RestoreParent($0.source)) })
        return try perform(manifest, stop: stop, validate: {
            let current = try executor.store.recent(stop: stop)
            let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
            let pending = try PendingEvidence.load(records: current, batches: store, stop: stop)
            for record in records {
                if stop.isCancelled { throw CancellationError() }
                guard (parents == nil || parents?[record.id] != nil), record.state == .trashed, let live = byID[record.id], live.state == .trashed,
                      live.source == record.source, live.trashSnapshot == record.trashSnapshot,
                      !pending.conflicts(record.source) else { throw ReviewError.conflict }
            }
        }, checkpoint: checkpoint, progress: progress)
    }

    private func perform(_ manifest: BatchManifest, stop: ScanCancellation, validate: () throws -> Void,
                         checkpoint: (String) -> Void, progress: (BatchProgress) -> Void) throws -> BatchReport {
        try CompatibilityGuard.check(store.base)
        // Separate run lease prevents concurrent batches without nesting the per-file mutation lock.
        let runLease = try OperationLease(directory: store.directory)
        defer { withExtendedLifetime(runLease) {} }
        try validate()
        try store.create(manifest)
        checkpoint("created")
        var outcomes = manifest.files.map { BatchOutcome(id: $0.id, state: .pending) }
        var counts = BatchCounts(pending: manifest.files.count)
        var header = BatchHeader(id: manifest.id, state: .running)
        var lastUpdate = Date.distantPast
        func emit(_ stage: CleanupStage, _ path: String, force: Bool = false) {
            if force || Date().timeIntervalSince(lastUpdate) >= 0.1 {
                progress(BatchProgress(id: manifest.id, counts: counts, stage: stage, path: path))
                lastUpdate = Date()
            }
        }
        emit(.preparing, "", force: true)
        for index in manifest.files.indices {
            if stop.isCancelled { break }
            let file = manifest.files[index]
            let intent = BatchOutcome(id: file.id, state: .inFlight)
            do { try store.write(intent, batch: manifest.id) }
            catch { header.message = "批次意图写入失败，未启动下一文件：" + error.localizedDescription; break }
            counts.add(.pending, -1); counts.add(.inFlight)
            outcomes[index] = intent
            checkpoint("in-flight")
            var outcome: BatchOutcome
            do {
                if manifest.restoring {
                    emit(.validating, file.source.path)
                    _ = try executor.restore(file.id, expected: file) { stage in
                        emit(stage == "restore-intent" ? .moving : .committing, file.source.path)
                        checkpoint(stage)
                    }
                } else {
                    _ = try executor.apply(file.source, id: file.id) { emit($0, file.source.path) }
                }
                outcome = BatchOutcome(id: file.id, state: .moved)
            } catch {
                // Per-file intent is authoritative; a moved-but-uncommitted file stays uncertain.
                let state: BatchItemState
                do {
                    let record = try executor.store.find(file.id)
                    if manifest.restoring {
                        if let record, record.source == file.source, record.trashSnapshot == file.trash,
                           record.state == .trashed {
                            state = error is PlanError ? .skipped : .failed
                        } else { state = .attention }
                    } else if let record, record.source != file.source { state = .attention }
                    else if record?.state == .trashed { state = .moved }
                    else if record?.state == .prepared || record?.state == .restoring { state = .attention }
                    else if error is PlanError || error is IgnoreError { state = .skipped }
                    else { state = .failed }
                } catch { state = .attention }
                outcome = BatchOutcome(id: file.id, state: state, reason: error.localizedDescription)
            }
            counts.add(.inFlight, -1); counts.add(outcome.state)
            outcomes[index] = outcome
            checkpoint("applied")
            do { try store.write(outcome, batch: manifest.id) }
            catch {
                header.message = "批次逐项摘要写入失败；保留文件日志，请核对：" + error.localizedDescription
                break
            }
            emit(.committing, file.source.path)
            if manifest.restoring && outcome.state == .failed {
                header.message = "恢复出现错误，已停止后续文件，请核对记录。"
                break
            }
            if outcome.state == .attention {
                header.message = "存在需核对项目，未启动后续文件。请核对逐文件日志，不要直接重试。"
                break
            }
        }
        header.state = counts.attention > 0 ? .interrupted : stop.isCancelled ? .stopped :
            (counts.moved == counts.total ? .completed : .partial)
        do { try store.write(header) }
        catch { header.message += " 批次摘要未写入：" + error.localizedDescription }
        emit(.finished, "", force: true)
        checkpoint("summarized")
        return BatchReport(manifest: manifest, header: header, outcomes: outcomes, counts: counts)
    }

    func recover(_ id: UUID) throws -> BatchReport {
        try CompatibilityGuard.check(store.base)
        let runLease = try OperationLease(directory: store.directory)
        defer { withExtendedLifetime(runLease) {} }
        let saved = try store.load(id)
        guard saved.header.state == .running || saved.outcomes.contains(where: { [.inFlight, .attention].contains($0.state) }) else { return saved }
        let sources = Dictionary(uniqueKeysWithValues: saved.manifest.files.map { ($0.id, $0) })
        for item in saved.outcomes where [.inFlight, .attention].contains(item.state) {
            var outcome = BatchOutcome(id: item.id, state: .attention, reason: "文件日志缺失或不完整，需要人工核对")
            if let existing = try executor.store.find(item.id),
               existing.source != sources[item.id]?.source ||
               (saved.manifest.restoring && existing.trashSnapshot != sources[item.id]?.trash) {
                outcome.reason = "批次清单与逐文件日志的身份不一致，未核对其他记录。"
            } else if try executor.store.find(item.id) != nil {
                let record = try executor.reconcile(item.id)
                if saved.manifest.restoring {
                    outcome.state = record.state == .restored ? .moved : (record.state == .trashed ? .skipped : .attention)
                } else {
                    outcome.state = [.trashed, .restored].contains(record.state) ? .moved : (record.state == .failed ? .failed : .attention)
                }
                outcome.reason = record.message ?? "中断后核对"
            }
            try store.write(outcome, batch: id)
        }
        try store.write(BatchHeader(id: id, state: .interrupted, message: "上次运行已中断；未自动续跑、重试或恢复。"))
        return try store.load(id)
    }
}
