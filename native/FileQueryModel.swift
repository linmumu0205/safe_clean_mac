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
    private var matchingPaths: Set<String> = []
    private var index: FileQueryIndex?
    private var revision: UUID?
    private var generation = UUID()
    private var token: ScanCancellation?
    private var task: Task<Void, Never>?
    private var pageSize = 300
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
                guard self.generation == generation, !Task.isCancelled else { return }
                self.index = worker
                self.revision = revision
                if rebuild { self.totalBytes = bytes }
                self.rows = result
                self.matchingPaths = Set(result.map(\.path))
                self.pageSize = 300
                self.visible = Array(result.prefix(self.pageSize))
                self.loading = false
            } catch {
                guard self.generation == generation, !Task.isCancelled else { return }
                if !(error is CancellationError) { self.error = error.localizedDescription }
                self.loading = false
            }
        }
    }

    func more() { pageSize += 300; visible = Array(rows.prefix(pageSize)) }
    func updateSelection(_ paths: Set<String>) {
        selectedCount = paths.reduce(0) { $0 + (matchingPaths.contains($1) ? 1 : 0) }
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
