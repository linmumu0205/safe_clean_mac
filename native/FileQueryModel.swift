import Foundation
import Combine

struct PageDirectory: Identifiable {
    let id: String
    var files: [FileSnapshot] = []
    var bytes: Int64 = 0
}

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
    private(set) var directories: [PageDirectory] = []
    private(set) var directoryPaths: [String: [String]] = [:]
    private var anchor: String?
    private var previous: (before: Set<String>, after: Set<String>)?
    private var currentText = ""
    private var currentSort = FileQuerySort.size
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
        if self.revision != revision { previous = nil }
        anchor = nil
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
                    var directories: [String: [String]] = [:]
                    paths.reserveCapacity(result.count)
                    for file in result {
                        if cancellation.isCancelled { throw CancellationError() }
                        bytes += file.size
                        paths.insert(file.path)
                        directories[file.parentPath, default: []].append(file.path)
                    }
                    return (bytes, paths, directories)
                }.value
                guard self.generation == generation, !Task.isCancelled else { return }
                self.index = worker
                self.revision = revision
                if rebuild { self.totalBytes = bytes }
                self.rows = result
                self.matchingPaths = statistics.1
                self.directoryPaths = statistics.2
                self.currentText = text
                self.currentSort = sort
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
        page = min(max(1, value), pageCount)
        refreshPage()
    }
    func setPageSize(_ value: Int) {
        guard [50, 100, 200].contains(value), !loading, error.isEmpty else { return }
        pageSize = value
        page = 1
        refreshPage()
    }
    private func refreshPage() {
        visible = Array(rows.dropFirst((page - 1) * pageSize).prefix(pageSize))
        anchor = nil
        directories = []
        var positions: [String: Int] = [:]
        for file in visible {
            let key = file.parentPath
            let position = positions[key] ?? directories.count
            if position == directories.count {
                directories.append(PageDirectory(id: key))
                positions[key] = position
            }
            directories[position].files.append(file)
            directories[position].bytes += file.size
        }
        updateSelection(selection)
    }
    func isCurrent(_ query: String, sort: FileQuerySort, policy: UUID) -> Bool {
        !loading && error.isEmpty && revision == policy && currentText == query && currentSort == sort
    }

    func canUndo(_ paths: Set<String>) -> Bool {
        !loading && error.isEmpty && previous?.after == paths
    }

    func undo(_ paths: Set<String>) -> Set<String> {
        guard canUndo(paths), let last = previous else { return paths }
        previous = nil
        anchor = nil
        return last.before
    }

    func clearAnchor() { anchor = nil }

    private func edit(_ paths: Set<String>, _ next: Set<String>) -> Set<String> {
        guard !loading, error.isEmpty, paths != next else { return paths }
        previous = (paths, next)
        return next
    }

    func clear(_ paths: Set<String>) -> Set<String> {
        anchor = nil
        return edit(paths, [])
    }

    func selectingPage(_ paths: Set<String>, included: Bool) -> Set<String> {
        selecting(visible, in: paths, included: included)
    }

    func selectingMatches(_ paths: Set<String>, included: Bool = true, directory: String? = nil) -> Set<String> {
        guard !loading, error.isEmpty else { return paths }
        anchor = nil
        let scope = directory.map { Set(directoryPaths[$0] ?? []) } ?? matchingPaths
        return edit(paths, included ? paths.union(scope) : paths.subtracting(scope))
    }

    func selecting(_ files: [FileSnapshot], in paths: Set<String>, included: Bool) -> Set<String> {
        guard !loading, error.isEmpty else { return paths }
        anchor = nil
        let scope = Set(files.map(\.path)).intersection(visible.map(\.path))
        return edit(paths, included ? paths.union(scope) : paths.subtracting(scope))
    }

    func toggle(_ file: FileSnapshot, in paths: Set<String>, included: Bool, extend: Bool,
                ordered: [FileSnapshot]) -> Set<String> {
        guard !loading, error.isEmpty, let end = ordered.firstIndex(of: file) else { return paths }
        let first = extend ? anchor.flatMap { path in ordered.firstIndex { $0.path == path } } ?? end : end
        let range = Array(ordered[min(first, end)...max(first, end)])
        let next = selecting(range, in: paths, included: included)
        anchor = ordered[first].path
        return next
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
