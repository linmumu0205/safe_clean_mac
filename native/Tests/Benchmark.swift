import Foundation

@main
struct Benchmark {
    static func main() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        for region in ["Caches", "Logs"] {
            for app in 0..<10 {
                let dir = home.appendingPathComponent("Library/\(region)/com.fixture.app\(app)")
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                for file in 0..<500 { try Data("fixture".utf8).write(to: dir.appendingPathComponent("\(file).data")) }
            }
        }
        let areas = Scanner.areas(home: home)
        var samples: [Double] = []
        #if BENCHMARK_INDEX
        let catalog = Dictionary(uniqueKeysWithValues: (0..<10).map {
            ("com.fixture.app\($0)", AppIdentity(id: "com.fixture.app\($0)", name: "Fixture \($0)", appPath: nil))
        })
        let policy = CandidatePolicy(ignores: IgnorePolicy(), excludedAreas: [], home: home, catalog: catalog)
        #endif
        for _ in 0..<3 {
            let start = Date()
            #if BENCHMARK_INDEX
            let results = areas.map { Scanner.scan(area: $0, cutoff: Date().addingTimeInterval(3600), permits: policy.permits) { _ in } }
            #else
            let results = areas.map { Scanner.scan(area: $0, cutoff: Date().addingTimeInterval(3600)) { _ in } }
            #endif
            precondition(results.reduce(0) { $0 + $1.eligible } == 10_000)
            samples.append(Date().timeIntervalSince(start))
            #if BENCHMARK_INDEX
            let indexStart = Date()
            let index = CandidateIndex.build(results: policy.filter(results), home: home, catalog: catalog)
            precondition(index.groups.reduce(0) { $0 + $1.eligible } == 10_000)
            print("index_seconds=\(Date().timeIntervalSince(indexStart)) groups=\(index.groups.count) pipeline_seconds=\(Date().timeIntervalSince(start))")
            #endif
        }
        print("files=10000 areas=2 runs=3 scan_seconds=\(samples) median=\(samples.sorted()[1])")
    }
}
