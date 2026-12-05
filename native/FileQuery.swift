import Foundation

enum FileQuerySort: String, Sendable { case size, name }

// One immutable result revision owns its order indexes. Searches never re-sort it.
actor FileQueryIndex {
    private let files: [FileSnapshot]
    private var orders: [FileQuerySort: [Int]] = [:]
    private(set) var sortBuilds = 0

    init(files: [FileSnapshot]) { self.files = files }

    func query(_ text: String, sort: FileQuerySort, cancellation: ScanCancellation,
               checkpoint: @Sendable () -> Void = {}) throws -> [FileSnapshot] {
        func check() throws {
            checkpoint()
            if cancellation.isCancelled || Task.isCancelled { throw CancellationError() }
        }
        try check()
        let order: [Int]
        if let cached = orders[sort] { order = cached }
        else {
            let sorted = try files.indices.sorted { a, b in
                try check()
                if sort == .size && files[a].size != files[b].size { return files[a].size > files[b].size }
                // Exact path breaks ties deterministically, without filesystem lookups.
                let comparison = files[a].path.localizedStandardCompare(files[b].path)
                return comparison == .orderedSame ? a < b : comparison == .orderedAscending
            }
            try check()
            orders[sort] = sorted
            sortBuilds += 1
            order = sorted
        }
        var rows: [FileSnapshot] = []
        for position in order {
            try check()
            let file = files[position]
            if text.isEmpty || file.path.localizedCaseInsensitiveContains(text) { rows.append(file) }
        }
        try check()
        return rows
    }
}
