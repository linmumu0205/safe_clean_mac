import Foundation

private final class CancelObservation: @unchecked Sendable {
    let token = ScanCancellation()
    private let lock = NSLock()
    private var requested: Date?
    func request() {
        lock.lock(); defer { lock.unlock() }
        if requested == nil { requested = Date(); token.cancel() }
    }
    var elapsed: Double {
        lock.lock(); defer { lock.unlock() }
        return requested.map { Date().timeIntervalSince($0) } ?? -1
    }
}

@main
struct BenchmarkV040 {
    static func main() async throws {
        let home = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        let fm = FileManager.default
        let marker = home.appendingPathComponent(".benchmark-fixture")
        guard fm.fileExists(atPath: marker.path) else { throw CocoaError(.fileReadNoPermission) }
        if CommandLine.arguments.contains("--prepare") {
            for area in ["Caches", "Logs"] {
                for app in 0..<10 {
                    let dir = home.appendingPathComponent("Library/\(area)/com.fixture.app\(app)")
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    for file in 0..<500 { try Data("benchmark fixture".utf8).write(to: dir.appendingPathComponent("\(file).data")) }
                }
            }
            return
        }
        let catalog = Dictionary(uniqueKeysWithValues: (0..<10).map {
            ("com.fixture.app\($0)", AppIdentity(id: "com.fixture.app\($0)", name: "Fixture \($0)", appPath: nil))
        })
        let policy = CandidatePolicy(ignores: IgnorePolicy(), excludedAreas: [], home: home, catalog: catalog)
        var scans: [Double] = []
        var pipelines: [Double] = []
        for _ in 0..<5 {
            let start = Date()
            let areas = Scanner.areas(home: home)
            let results = areas.map { Scanner.scan(area: $0, cutoff: Date.distantFuture, permits: policy.permits) { _ in } }
            scans.append(Date().timeIntervalSince(start))
            let index = CandidateIndex.build(results: policy.filter(results), home: home, catalog: catalog)
            precondition(index.groups.reduce(0) { $0 + $1.eligible } == 10_000)
            pipelines.append(Date().timeIntervalSince(start))
        }
        print("real_files=10000 runs=5 scan_median=\(scans.sorted()[2]) pipeline_median=\(pipelines.sorted()[2]) samples=\(scans)")
        let observation = CancelObservation()
        let firstArea = Scanner.areas(home: home)[0]
        let cancelledScan = Scanner.scan(area: firstArea, cutoff: .distantFuture, cancelled: { observation.token.isCancelled }) { result in
            if result.examined >= 500 { observation.request() }
        }
        // This is the observed worker return, not a promise about arbitrary filesystem calls.
        print("scan_cancel_examined=\(cancelledScan.examined) incomplete=\(cancelledScan.incomplete) return_after_request_seconds=\(observation.elapsed)")
        for count in [10_000, 100_000] {
            let files = (0..<count).map { i in
                FileSnapshot(path: "/synthetic-only/item-\(i).data", root: "/synthetic-only", device: 0,
                    inode: UInt64(i), size: Int64(i), modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
            }
            let start = Date()
            #if BENCHMARK_QUERY_INDEX
            let index = FileQueryIndex(files: files)
            _ = try await index.query("", sort: .size, cancellation: ScanCancellation())
            #else
            _ = files.sorted { $0.size > $1.size }
            #endif
            let cold = Date().timeIntervalSince(start)
            var samples: [Double] = []
            for _ in 0..<5 {
                let start = Date()
                for text in ["item", "item-1", "item-12", "item-123", "item-1234"] {
                    #if BENCHMARK_QUERY_INDEX
                    let result = try await index.query(text, sort: .size, cancellation: ScanCancellation())
                    #else
                    let result = files.filter { $0.path.localizedCaseInsensitiveContains(text) }.sorted { $0.size > $1.size }
                    #endif
                    precondition(!result.isEmpty)
                }
                samples.append(Date().timeIntervalSince(start))
            }
            print("synthetic_files=\(count) cold_size_order_seconds=\(cold) five_queries_median=\(samples.sorted()[2]) samples=\(samples)")
            let nameStart = Date()
            #if BENCHMARK_QUERY_INDEX
            _ = try await index.query("item-1234", sort: .name, cancellation: ScanCancellation())
            _ = try await index.query("item-1234", sort: .size, cancellation: ScanCancellation())
            let sortBuilds = await index.sortBuilds
            print("sort_switch_name_then_size_seconds=\(Date().timeIntervalSince(nameStart)) sort_builds=\(sortBuilds)")
            #else
            _ = files.filter { $0.path.localizedCaseInsensitiveContains("item-1234") }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            _ = files.filter { $0.path.localizedCaseInsensitiveContains("item-1234") }.sorted { $0.size > $1.size }
            print("sort_switch_name_then_size_seconds=\(Date().timeIntervalSince(nameStart))")
            #endif
        }
    }
}
