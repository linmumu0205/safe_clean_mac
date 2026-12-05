import Foundation

final class ScanCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        stopped = true
    }
}

struct ScanArea: Identifiable, Sendable {
    let id: String
    let url: URL
}

struct AreaResult: Identifiable, Sendable {
    let id: String
    let path: String
    var examined = 0
    var eligible = 0
    var bytes: Int64 = 0
    var incomplete = false
    var candidates: [FileSnapshot] = []
    var sourceRootCount = 0

    mutating func removeCandidates(paths: Set<String>) {
        let removed = candidates.filter { paths.contains($0.path) }
        candidates.removeAll { paths.contains($0.path) }
        eligible -= removed.count
        bytes -= removed.reduce(0) { $0 + $1.size }
    }
}

enum Scanner {
    static func areas(home: URL, cancelled: () -> Bool = { Task.isCancelled }) -> [ScanArea] {
        var paths = ["Library/Caches", "Library/Logs",
                     "Library/Application Support/CrashReporter",
                     "Library/Developer/Xcode/DerivedData",
                     "Library/Developer/CoreSimulator/Caches"]
        let containers = home.appendingPathComponent("Library/Containers")
        if let children = try? FileManager.default.contentsOfDirectory(
            at: containers, includingPropertiesForKeys: nil) {
            paths += children.map { "Library/Containers/\($0.lastPathComponent)/Data/Library/Caches" }
        }
        return paths.compactMap { path in
            guard !cancelled() else { return nil }
            let url = home.appendingPathComponent(path)
            // Reject redirected roots, including symlinks in ancestor directories.
            guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path,
                  (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            else { return nil }
            return ScanArea(id: path, url: url)
        }
    }

    static func scan(area: ScanArea, cutoff: Date,
                     cancelled: () -> Bool = { Task.isCancelled },
                     permits: (FileSnapshot) -> Bool = { _ in true },
                     progress: @Sendable (AreaResult) -> Void) -> AreaResult {
        var result = AreaResult(id: area.id, path: area.url.path)
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey,
                                     .contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
        // Enumerator callbacks are synchronous on this worker task.
        var accessError = false
        guard let iterator = FileManager.default.enumerator(
            at: area.url, includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants], errorHandler: { _, _ in
                accessError = true
                return true
            }) else {
            result.incomplete = true
            return result
        }
        var lastProgress = Date.distantPast
        while true {
            if cancelled() { result.incomplete = true; break }
            guard let url = iterator.nextObject() as? URL else { break }
            do {
                let values = try url.resourceValues(forKeys: Set(keys))
                if values.isSymbolicLink == true { iterator.skipDescendants(); continue }
                guard values.isRegularFile == true else { continue }
                result.examined += 1
                if let modified = values.contentModificationDate, modified < cutoff {
                    let snapshot = try FileSnapshot.capture(url: url, root: area.url)
                    if permits(snapshot) {
                        result.eligible += 1
                        result.bytes += snapshot.size
                        result.candidates.append(snapshot)
                    }
                }
                if result.examined % 500 == 0 || Date().timeIntervalSince(lastProgress) >= 0.3 {
                    // Keep the large candidate array worker-owned until scan completion.
                    // Publishing it repeatedly forces copy-on-write of every accumulated item.
                    var summary = AreaResult(id: result.id, path: result.path)
                    summary.examined = result.examined
                    summary.eligible = result.eligible
                    summary.bytes = result.bytes
                    summary.incomplete = accessError
                    progress(summary)
                    lastProgress = Date()
                }
            } catch { accessError = true }
        }
        result.incomplete = result.incomplete || accessError
        return result
    }
}
