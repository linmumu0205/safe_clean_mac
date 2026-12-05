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

enum CoverageStatus: String, Codable, Sendable {
    case pending, scanning, completed, ignored, missing, denied, redirected
    case discoveryFailed, partial, cancelled, unknown

    var title: String {
        switch self {
        case .pending: return "待扫描"
        case .scanning: return "扫描中"
        case .completed: return "完成"
        case .ignored: return "已忽略"
        case .missing: return "不存在"
        case .denied: return "无法访问"
        case .redirected: return "重定向，未扫描"
        case .discoveryFailed: return "发现失败，区域数量未知"
        case .partial: return "部分完成"
        case .cancelled: return "已取消"
        case .unknown: return "旧计划未记录覆盖范围"
        }
    }
}

struct CoverageEntry: Codable, Identifiable, Sendable {
    let id: String
    let path: String
    var status: CoverageStatus
    var reason: String = ""
    var discovery: Bool = false
}

struct ScanDiscovery: Sendable {
    var areas: [ScanArea]
    var coverage: [CoverageEntry]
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
    var sourceRoots: [String] = []
    var coverageStatus: CoverageStatus = .unknown
    var accessErrors = 0
    var accessReason = ""

    mutating func removeCandidates(paths: Set<String>) {
        let removed = candidates.filter { paths.contains($0.path) }
        candidates.removeAll { paths.contains($0.path) }
        eligible -= removed.count
        bytes -= removed.reduce(0) { $0 + $1.size }
    }
}

enum Scanner {
    static func areas(home: URL, cancelled: () -> Bool = { Task.isCancelled }) -> [ScanArea] {
        discover(home: home, cancelled: cancelled).areas
    }

    static func discover(home: URL, excluded: Set<String> = [],
                         cancelled: () -> Bool = { Task.isCancelled },
                         inspect: (URL) throws -> Bool = { url in
                             try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                         },
                         children: (URL) throws -> [URL] = { url in
                             try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                         }) -> ScanDiscovery {
        var paths = ["Library/Caches", "Library/Logs",
                     "Library/Application Support/CrashReporter",
                     "Library/Developer/Xcode/DerivedData",
                     "Library/Developer/CoreSimulator/Caches"]
        let containers = home.appendingPathComponent("Library/Containers")
        var report = ScanDiscovery(areas: [], coverage: [])
        var discovery = CoverageEntry(id: "container-discovery", path: containers.path,
                                      status: .completed, discovery: true)
        if cancelled() { discovery.status = .cancelled }
        else if containers.standardizedFileURL.path != containers.resolvingSymlinksInPath().path {
            discovery.status = .redirected
        } else {
            do {
                paths += try children(containers).sorted { $0.path < $1.path }.map {
                    "Library/Containers/\($0.lastPathComponent)/Data/Library/Caches"
                }
            } catch {
                let e = error as NSError
                discovery.status = isMissing(e) ? .missing : .discoveryFailed
                discovery.reason = error.localizedDescription
            }
        }
        report.coverage.append(discovery)
        for path in paths {
            let url = home.appendingPathComponent(path)
            var entry = CoverageEntry(id: path, path: url.path, status: .pending)
            if excluded.contains(path) { entry.status = .ignored }
            else if cancelled() { entry.status = .cancelled }
            else if url.standardizedFileURL.path != url.resolvingSymlinksInPath().path {
                entry.status = .redirected
            } else {
                do {
                    if try inspect(url) { report.areas.append(ScanArea(id: path, url: url)) }
                    else { entry.status = .missing; entry.reason = "不是目录" }
                } catch {
                    entry.status = isMissing(error as NSError) ? .missing : .denied
                    entry.reason = error.localizedDescription
                }
            }
            report.coverage.append(entry)
        }
        return report
    }

    private static func isMissing(_ error: NSError) -> Bool {
        if error.domain == NSPOSIXErrorDomain { return error.code == 2 }
        if error.domain == NSCocoaErrorDomain && [4, 260].contains(error.code) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return isMissing(underlying) }
        return false
    }

    static func scan(area: ScanArea, cutoff: Date,
                     cancelled: () -> Bool = { Task.isCancelled },
                     permits: (FileSnapshot) -> Bool = { _ in true },
                     progress: @Sendable (AreaResult) -> Void) -> AreaResult {
        var result = AreaResult(id: area.id, path: area.url.path)
        result.coverageStatus = .scanning
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey,
                                     .contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
        // Enumerator callbacks are synchronous on this worker task.
        var accessError = false
        guard let iterator = FileManager.default.enumerator(
            at: area.url, includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants], errorHandler: { _, error in
                accessError = true
                result.accessErrors += 1
                if result.accessReason.isEmpty { result.accessReason = error.localizedDescription }
                return true
            }) else {
            result.incomplete = true
            result.coverageStatus = .denied
            result.accessReason = "无法枚举该区域，大小未知"
            return result
        }
        var lastProgress = Date.distantPast
        while true {
            if cancelled() { result.incomplete = true; result.coverageStatus = .cancelled; break }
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
                    summary.coverageStatus = .scanning
                    progress(summary)
                    lastProgress = Date()
                }
            } catch {
                accessError = true
                result.accessErrors += 1
                if result.accessReason.isEmpty { result.accessReason = error.localizedDescription }
            }
        }
        result.incomplete = result.incomplete || accessError
        if result.coverageStatus != .cancelled { result.coverageStatus = accessError ? .partial : .completed }
        return result
    }
}
