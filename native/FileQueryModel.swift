import Foundation
import Combine

@MainActor
final class FileQueryModel: ObservableObject {
    @Published private(set) var rows: [FileSnapshot] = []
    @Published private(set) var visible: [FileSnapshot] = []
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var loading = false
    @Published private(set) var error = ""
    @Published private(set) var selectedCount = 0
    @Published private(set) var pageSelectedCount = 0
    @Published private(set) var page = 1
    @Published private(set) var pageSize = 50
    @Published private(set) var matchingBytes: Int64 = 0
    private var selection: Set<String> = []
    var pageCount: Int { max(1, (rows.count + pageSize - 1) / pageSize) }
    var firstRow: Int { rows.isEmpty ? 0 : (page - 1) * pageSize + 1 }
    var lastRow: Int { min(page * pageSize, rows.count) }
    private var matchingPaths: Set<String> = []
    @Published private(set) var bulkNotice = ""
    private var index: FileQueryIndex?
    private var revision: UUID?
    private var generation = UUID()
    private var token: ScanCancellation?
    private var task: Task<Void, Never>?
    private let debounce: @Sendable () async throws -> Void
    private(set) var queryExecutions = 0
    var completion: Task<Void, Never>? { task }

    init(debounce: @escaping @Sendable () async throws -> Void = { try await Task.sleep(nanoseconds: 200_000_000) }) {
        self.debounce = debounce
    }

    func submit(files: [FileSnapshot], allowed: Set<String>, revision: UUID,
                text: String, sort: FileQuerySort) {
        cancel()
        let generation = UUID()
        self.generation = generation
        let cancellation = ScanCancellation()
        token = cancellation
        bulkNotice = ""
        loading = true
        error = ""
        let rebuild = self.revision != revision
        let cached = index
        task = Task {
            do {
                try await debounce()
                let (worker, bytes) = try await withTaskCancellationHandler {
                    try await Task.detached(priority: .userInitiated) {
                        if !rebuild, let cached { return (cached, Int64(0)) }
                        var active: [FileSnapshot] = []
                        var bytes: Int64 = 0
                        for file in files {
                            if cancellation.isCancelled { throw CancellationError() }
                            if allowed.contains(file.path) { active.append(file); bytes += file.size }
                        }
                        return (FileQueryIndex(files: active), bytes)
                    }.value
                } onCancel: { cancellation.cancel() }
                guard self.generation == generation, !Task.isCancelled else { return }
                self.queryExecutions += 1
                let result = try await withTaskCancellationHandler {
                    try await worker.query(text, sort: sort, cancellation: cancellation)
                } onCancel: { cancellation.cancel() }
                let statistics = try await Task.detached {
                    var bytes: Int64 = 0
                    var paths: Set<String> = []
                    for file in result {
                        if cancellation.isCancelled { throw CancellationError() }
                        bytes += file.size
                        paths.insert(file.path)
                    }
                    return (bytes, paths)
                }.value
                guard self.generation == generation, !Task.isCancelled else { return }
                self.index = worker
                self.revision = revision
                if rebuild { self.totalBytes = bytes }
                self.rows = result
                self.matchingPaths = statistics.1
                self.matchingBytes = statistics.0
                self.page = 1
                self.refreshPage()
                self.loading = false
            } catch {
                guard self.generation == generation, !Task.isCancelled else { return }
                if !(error is CancellationError) { self.error = error.localizedDescription }
                self.loading = false
            }
        }
    }

    func setPage(_ value: Int) {
        guard !loading, error.isEmpty else { return }
        bulkNotice = ""
        page = min(max(1, value), pageCount)
        refreshPage()
    }
    func setPageSize(_ value: Int) {
        guard [50, 100, 200].contains(value), !loading, error.isEmpty else { return }
        bulkNotice = ""
        pageSize = value
        page = 1
        refreshPage()
    }
    private func refreshPage() {
        visible = Array(rows.dropFirst((page - 1) * pageSize).prefix(pageSize))
        updateSelection(selection)
    }
    private func adding(_ scope: Set<String>, to paths: Set<String>, eligible: Set<String>) -> Set<String> {
        let added = scope.subtracting(paths)
        let included = added.intersection(eligible)
        bulkNotice = "新增 \(included.count) 项，跳过 \(added.count - included.count) 项需逐项核对"
        return paths.union(included)
    }
    func selectingPage(_ paths: Set<String>, included: Bool, eligible: Set<String> = []) -> Set<String> {
        guard !loading, error.isEmpty else { return paths }
        let pagePaths = Set(visible.map(\.path))
        bulkNotice = ""
        return included ? adding(pagePaths, to: paths, eligible: eligible) : paths.subtracting(pagePaths)
    }
    func selectingMatches(_ paths: Set<String>, eligible: Set<String>, included: Bool = true) -> Set<String> {
        guard !loading, error.isEmpty else { return paths }
        bulkNotice = ""
        return included ? adding(matchingPaths, to: paths, eligible: eligible) : paths.subtracting(matchingPaths)
    }
    func updateSelection(_ paths: Set<String>) {
        selection = paths
        selectedCount = paths.reduce(0) { $0 + (matchingPaths.contains($1) ? 1 : 0) }
        pageSelectedCount = visible.reduce(0) { $0 + (paths.contains($1.path) ? 1 : 0) }
    }

    func cancel() {
        generation = UUID()
        token?.cancel()
        task?.cancel()
        task = nil
        loading = false
    }

    deinit { token?.cancel(); task?.cancel() }
}
