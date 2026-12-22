import Foundation
import Darwin

private final class CancellationTimer: @unchecked Sendable {
    private var start = Date()
    private let lock = NSLock()
    func mark() { lock.lock(); start = Date(); lock.unlock() }
    func elapsed() -> Double {
        lock.lock(); defer { lock.unlock() }
        return Date().timeIntervalSince(start)
    }
}

@main
struct ReviewBenchmark {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3, let count = Int(args[2]), [10000, 100000].contains(count) else { throw UpgradeError.corrupt }
        let root = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath()
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.appendingPathComponent(".benchmark-fixture").path) else {
            throw CocoaError(.fileReadNoPermission)
        }
        let logs = root.appendingPathComponent("Library/Logs")
        if args.last == "--prepare" {
            for i in 0..<(count / 500) {
                let folder = logs.appendingPathComponent("com.fixture.app\(i)")
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                for n in 0..<500 { try Data().write(to: folder.appendingPathComponent("item-\(n).log"), options: .withoutOverwriting) }
            }
            return
        }
        let area = ScanArea(id: "Library/Logs", url: logs)
        let start = Date()
        let scan = Scanner.scan(area: area, cutoff: .distantFuture) { _ in }
        precondition(scan.eligible == count)
        let scanSeconds = Date().timeIntervalSince(start)
        let cancel = ScanCancellation()
        let when = CancellationTimer()
        let interrupted = Scanner.scan(area: area, cutoff: .distantFuture, cancelled: { cancel.isCancelled }) { result in
            if result.examined >= 500 && !cancel.isCancelled { when.mark(); cancel.cancel() }
        }
        precondition(interrupted.incomplete && cancel.isCancelled)
        let latency = when.elapsed()
        var synthetic = AreaResult(id: area.id, path: logs.path)
        synthetic.candidates = (0..<count).map { i in
            let name = i % 10 == 0 ? "photo.jpg.tmp" : "entry.log"
            return FileSnapshot(path: logs.path + "/com.fixture.app\(i % 20)/item-\(i)-" + name, root: logs.path,
                device: 1, inode: UInt64(i + 1), size: Int64(i), modifiedSeconds: 0, modifiedNanos: 0,
                changedSeconds: 0, changedNanos: 0)
        }
        let queryStart = Date()
        let query = FileQueryIndex(files: synthetic.candidates)
        for key in ["item", "item-12", "item-1234"] {
            let matches = try await query.query(key, sort: .size, cancellation: ScanCancellation())
            precondition(!matches.isEmpty)
        }
        let querySeconds = Date().timeIntervalSince(queryStart)
        let indexStart = Date()
        let index = CandidateIndex.build(results: [synthetic], home: root, catalog: [:])
        let indexSeconds = Date().timeIntervalSince(indexStart)
        let reviewStart = Date()
        let files = index.paths.compactMap { index.filesByPath[$0] }.sorted { $0.path < $1.path }
        let bytes = files.reduce(Int64(0)) { $0 + $1.size }
        precondition(bytes == Int64(count) * Int64(count - 1) / 2)
        let selection = Date().timeIntervalSince(reviewStart)
        #if CURRENT
        let summaryStart = Date()
        let summary = try ReviewSummary.build(files, index: index, stop: ScanCancellation())
        precondition(summary.personalCount == count / 10)
        let summaryTime = Date().timeIntervalSince(summaryStart)
        #else
        let summaryTime: Double = 0
        #endif
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        print("\(scanSeconds) \(latency) \(querySeconds) \(indexSeconds) \(selection) \(summaryTime) \(usage.ru_maxrss)")
    }
}
