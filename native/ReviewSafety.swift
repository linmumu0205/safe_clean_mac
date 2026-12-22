import Foundation
import Darwin

struct FrozenReview: Sendable {
    let files: [FileSnapshot]
    let revision: UUID
    let selection: UUID
    let ignores: IgnorePolicy
    let excluded: Set<String>
    var rules = ReviewRisk.version

    func verify(_ policy: CandidatePolicy) throws {
        guard rules == ReviewRisk.version, ignores == policy.ignores, excluded == policy.excludedAreas,
              !files.isEmpty else { throw ReviewError.stale }
    }
}

enum ReviewError: LocalizedError {
    case stale, conflict, storage, invalid(String)
    var errorDescription: String? {
        switch self {
        case .stale: return "清单或规则已变化，请返回更新结果并重新审查。"
        case .conflict: return "有重叠或无法确认的中断操作，请先在历史中核对，保留日志及废纸篓内容。"
        case .storage: return "无法核实日志写入条件，请检查空间、权限与数据兼容状态。"
        case .invalid(let path): return "项目已变化、受保护或不在支持范围，请返回重新扫描：" + path
        }
    }
}

struct ReviewGroup: Identifiable, Sendable {
    struct ID: Hashable, Sendable {
        let owner: String?
        let directory: String
        let risk: ReviewRisk
    }
    let id: ID
    let name: String
    var files: [FileSnapshot] = []
    var bytes: Int64 = 0
}

struct ReviewSummary: Sendable {
    private(set) var groups: [ReviewGroup] = []
    private(set) var personalCount = 0
    private(set) var unknownCount = 0

    static func build(_ files: [FileSnapshot], index: CandidateIndex, stop: ScanCancellation) throws -> Self {
        var summary = Self()
        var positions: [ReviewGroup.ID: Int] = [:]
        // Sort once, off the main actor, rather than on every checkbox change.
        let ordered = try files.sorted { lhs, rhs in
            if stop.isCancelled { throw CancellationError() }
            return lhs.path < rhs.path
        }
        for file in ordered {
            if stop.isCancelled { throw CancellationError() }
            guard let context = index.contexts[file.path], index.filesByPath[file.path] == file else {
                throw ReviewError.stale
            }
            let key = ReviewGroup.ID(owner: context.owner?.id, directory: file.parentPath, risk: context.risk)
            let position = positions[key] ?? summary.groups.count
            if position == summary.groups.count {
                positions[key] = position
                summary.groups.append(ReviewGroup(id: key, name: context.owner?.name ?? "归属未确认"))
            }
            summary.groups[position].files.append(file)
            summary.groups[position].bytes += file.size
            if key.risk == .personal { summary.personalCount += 1 }
            if key.risk == .unknown { summary.unknownCount += 1 }
        }
        summary.groups.sort {
            if ($0.id.risk == .personal) != ($1.id.risk == .personal) { return $0.id.risk == .personal }
            return $0.bytes > $1.bytes
        }
        return summary
    }
}

// The source retains the complete explicit selection. Only the checked subset
// can reach BatchRunner; exclusions never modify the user's selection.
struct ReviewPlan: Sendable {
    let source: FrozenReview
    let summary: ReviewSummary

    init(_ source: FrozenReview, index: CandidateIndex, stop: ScanCancellation) throws {
        self.source = source
        summary = try ReviewSummary.build(source.files, index: index, stop: stop)
    }

    func scope(including grants: Set<ReviewGroup.ID>, stop: ScanCancellation) throws -> ReviewScope {
        var files: [FileSnapshot] = []
        var owners: Set<String> = []
        var bytes: Int64 = 0
        var remaining = grants
        for group in summary.groups {
            if stop.isCancelled { throw CancellationError() }
            if group.id.risk == .personal && remaining.remove(group.id) == nil { continue }
            if let owner = group.id.owner { owners.insert(owner) }
            files.append(contentsOf: group.files)
            bytes += group.bytes
        }
        guard remaining.isEmpty else { throw ReviewError.stale }
        let review = FrozenReview(files: files, revision: source.revision, selection: source.selection,
                                  ignores: source.ignores, excluded: source.excluded, rules: source.rules)
        return ReviewScope(source: source, review: review, bytes: bytes, owners: owners)
    }
}

struct ReviewScope: Sendable {
    let source: FrozenReview
    let review: FrozenReview
    let bytes: Int64
    let owners: Set<String>

    fileprivate init(source: FrozenReview, review: FrozenReview, bytes: Int64, owners: Set<String>) {
        self.source = source
        self.review = review
        self.bytes = bytes
        self.owners = owners
    }

    func runningWarning(_ running: Set<String>) -> String {
        let matched = owners.intersection(running).sorted()
        return matched.isEmpty ? "未匹配到运行中的应用，不代表文件未被使用。" :
            "警告：请自行退出相关应用后重新检查：" + matched.joined(separator: "、")
    }
}

struct CheckedReview: Sendable {
    let scope: ReviewScope
    let notes: [String]

    init(_ scope: ReviewScope, gate: Preflight, policy: CandidatePolicy, roots: Set<String>,
         running: Set<String>, stop: ScanCancellation, stage: (String) -> Void) throws {
        let report = try gate.inspect(scope.review, policy: policy, roots: roots, stop: stop, stage: stage)
        if stop.isCancelled { throw CancellationError() }
        self.scope = scope
        notes = report + [scope.runningWarning(running)]
    }
}

// Unresolved operations and batch intents protect both the path and its recorded identity.
struct PendingEvidence {
    private var paths = Set<String>()
    private var identities = Set<String>()
    var isEmpty: Bool { paths.isEmpty }
    private mutating func add(_ source: FileSnapshot) throws {
        guard source.path.hasPrefix(source.root + "/"), source.root.hasPrefix("/"),
              source.inode != 0 else { throw ReviewError.conflict }
        paths.insert(source.path.lowercased())
        identities.insert("\(source.device):\(source.inode)")
    }
    func conflicts(_ file: FileSnapshot) -> Bool {
        paths.contains(file.path.lowercased()) || identities.contains("\(file.device):\(file.inode)")
    }

    static func load(records: [FileOperation], batches: BatchStore, stop: ScanCancellation,
                     visit: (BatchReport) -> Void = { _ in }) throws -> PendingEvidence {
        var evidence = PendingEvidence()
        for op in records where op.state == .prepared || op.state == .restoring {
            try evidence.add(op.source)
        }
        for id in try batches.identifiers() {
            if stop.isCancelled { throw CancellationError() }
            let report = try batches.load(id, stop: stop)
            visit(report)
            for (item, outcome) in zip(report.manifest.files, report.outcomes)
                where outcome.state == .attention || outcome.state == .inFlight {
                try evidence.add(item.source)
            }
        }
        return evidence
    }
}

struct Preflight {
    let operations: OperationStore
    let batches: BatchStore

    // Only hold the batch lease for the probe, never across the user's confirmation.
    func inspect(_ review: FrozenReview, policy: CandidatePolicy, roots: Set<String>,
                 stop: ScanCancellation, stage: (String) -> Void) throws -> [String] {
        try review.verify(policy)
        if stop.isCancelled { throw CancellationError() }
        stage("核对数据与日志写入条件")
        let base = operations.directory.deletingLastPathComponent()
        try CompatibilityGuard.check(base)
        guard let marker = try CompatibilityGuard.manifest(at: base),
              marker.lastWriterBuild == AppDataVersion.build else { throw ReviewError.storage }
        do {
            let batchLock = try OperationLease(directory: batches.directory)
            let journalLock = try OperationLease(directory: operations.directory)
            defer { withExtendedLifetime((batchLock, journalLock)) {} }
            let db = operations.directory.appendingPathComponent("operations.sqlite3")
            guard try DatabaseUpgrade.inspect(db) == AppDataVersion.database,
                  access(db.path, W_OK) == 0 else { throw ReviewError.storage }
            for folder in [operations.directory, batches.directory] {
                let probe = folder.appendingPathComponent(".preflight-" + UUID().uuidString + ".upgrade-tmp")
                let fd = open(probe.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard fd >= 0 else { throw ReviewError.storage }
                let ok = write(fd, "x", 1) == 1 && fsync(fd) == 0
                let closed = close(fd)
                guard unlink(probe.path) == 0 else { throw ReviewError.invalid("探测文件无法移除：" + probe.path) }
                guard ok && closed == 0 else { throw ReviewError.storage }
            }
        }
        stage("核对未决记录和文件身份")
        let pending = try validate(review, policy: policy, roots: roots, stop: stop)
        var notes = ["通过：范围、身份、忽略规则及日志写入条件。"]
        if !pending.isEmpty { notes.append("警告：历史存在其他未决项目，请在恢复中心核对。") }
        if let space = try? base.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
            notes.append("数据卷当前可用：" + ByteCountFormatter.string(fromByteCount: Int64(space), countStyle: .file))
        } else { notes.append("未知：无法读取数据卷可用空间。") }
        return notes
    }

    // Called again inside the batch lease, before creating a batch or moving a file.
    @discardableResult
    func validate(_ review: FrozenReview, policy: CandidatePolicy, roots: Set<String>,
                  stop: ScanCancellation) throws -> PendingEvidence {
        try review.verify(policy)
        let pending = try PendingEvidence.load(records: operations.recent(stop: stop), batches: batches, stop: stop)
        for file in review.files {
            if stop.isCancelled { throw CancellationError() }
            guard !pending.conflicts(file) else { throw ReviewError.conflict }
            guard roots.contains(file.root), policy.permits(file),
                  (try? file.revalidate()) != nil else { throw ReviewError.invalid(file.path) }
        }
        return pending
    }
}

struct RestoreParent: Codable, Sendable, Equatable {
    let device: Int32
    let inode: UInt64

    init?(_ source: FileSnapshot) {
        let url = URL(fileURLWithPath: source.path).deletingLastPathComponent()
        var directory = stat()
        guard url.resolvingSymlinksInPath().path == url.path,
              lstat(url.path, &directory) == 0, directory.st_mode & S_IFMT == S_IFDIR else { return nil }
        device = directory.st_dev
        inode = directory.st_ino
    }
}

enum RestoreEligibility: String, Sendable {
    case ready = "可恢复", restored = "已恢复", occupied = "原位置冲突", missing = "废纸篓来源缺失或变化"
    case denied = "权限受限", uncertain = "需核对", untouched = "未处理", parent = "原目录缺失或变化"

    var guidance: String {
        switch self {
        case .ready: return "执行前将再次核验身份，不覆盖已有文件。"
        case .occupied: return "请自行核对原位置内容，不会覆盖。"
        case .missing: return "请核对废纸篓与备份，不能凭文件名恢复。"
        case .denied: return "检查访问权限后刷新，不要以 root 运行。"
        case .parent: return "核对原目录，不自动创建或改用其他位置。"
        case .uncertain: return "保留操作记录和废纸篓内容，核对后再处理。"
        case .restored: return "日志已确认恢复，不再重复执行。"
        case .untouched: return "没有已确认的移动记录。"
        }
    }
}

extension CleaningExecutor {
    func eligibility(_ op: FileOperation) -> RestoreEligibility {
        switch op.state {
        case .restored: return .restored
        case .failed: return .untouched
        case .prepared, .restoring: return .uncertain
        case .trashed: break
        }
        guard allowedRoots.contains(where: { $0.standardizedFileURL.path == op.source.root }),
              op.source.path.hasPrefix(op.source.root + "/"),
              let trash = op.trashSnapshot, op.trashPath == trash.path,
              trash.root == trashRoot.standardizedFileURL.path,
              sameMovedFile(trash, op.source) else { return .uncertain }
        let url = URL(fileURLWithPath: op.source.path)
        let parent = url.deletingLastPathComponent()
        guard url.standardizedFileURL.path == op.source.path, !op.source.path.utf8.contains(0),
              parent.resolvingSymlinksInPath().path == parent.path else { return .parent }
        var info = stat()
        guard lstat(parent.path, &info) == 0 else { return errno == ENOENT ? .parent : .denied }
        guard info.st_mode & S_IFMT == S_IFDIR else { return .parent }
        if lstat(url.path, &info) == 0 { return .occupied }
        guard errno == ENOENT, access(parent.path, W_OK | X_OK) == 0 else { return .denied }
        do { try trash.revalidate() }
        catch {
            let e = error as NSError
            return e.domain == NSPOSIXErrorDomain && [Int(EPERM), Int(EACCES)].contains(e.code) ? .denied : .missing
        }
        return .ready
    }
}
