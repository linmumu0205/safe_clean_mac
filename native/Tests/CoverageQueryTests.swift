import Foundation
import Darwin

private final class QueryCheckpoint: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var count = 0
    let token: ScanCancellation
    init(_ token: ScanCancellation) { self.token = token }
    func hit() {
        lock.lock(); defer { lock.unlock() }
        count += 1
        if count == 100 { token.cancel() }
    }
}

func runCoverageQueryTests(home: URL) async throws {
    let discovery = Scanner.discover(home: home, excluded: ["Library/Logs"], inspect: { url in
        if url.lastPathComponent == "DerivedData" { throw NSError(domain: NSPOSIXErrorDomain, code: 13) }
        return try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
    }, children: { _ in throw NSError(domain: NSPOSIXErrorDomain, code: 1) })
    try expect(discovery.coverage.contains { $0.id == "Library/Logs" && $0.status == .ignored }, "ignored coverage retained")
    try expect(discovery.coverage.contains { $0.id.hasSuffix("DerivedData") && $0.status == .denied }, "permission failure not missing")
    try expect(discovery.coverage.contains { $0.discovery && $0.status == .discoveryFailed }, "unknown container count reported")
    try expect(discovery.coverage.contains { $0.status == .missing }, "missing known areas recorded")
    let redirectedHome = home.appendingPathComponent("coverage-redirect")
    try FileManager.default.createDirectory(at: redirectedHome.appendingPathComponent("Library"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: redirectedHome.appendingPathComponent("Library/Caches"),
                                             withDestinationURL: home.appendingPathComponent("Library/Caches"))
    let redirected = Scanner.discover(home: redirectedHome)
    try expect(redirected.coverage.contains { $0.id == "Library/Caches" && $0.status == .redirected }, "redirected roots reported not silently absent")
    let cancelled = Scanner.discover(home: home, cancelled: { true })
    try expect(cancelled.areas.isEmpty && cancelled.coverage.allSatisfy { $0.status == .cancelled }, "cancelled discovery explicit")
    let area = ScanArea(id: "fixture", url: home.appendingPathComponent("Library/Caches"))
    let result = Scanner.scan(area: area, cutoff: Date.distantFuture, cancelled: { true }) { _ in }
    try expect(result.coverageStatus == .cancelled && result.incomplete, "cancelled scan not completed")
    if geteuid() != 0 {
        let blocked = home.appendingPathComponent("coverage-enumeration/blocked")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data("private fixture".utf8).write(to: blocked.appendingPathComponent("child"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: blocked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: blocked.path) }
        let partial = Scanner.scan(area: ScanArea(id: "partial", url: blocked.deletingLastPathComponent()), cutoff: .distantFuture) { _ in }
        try expect(partial.coverageStatus == .partial && partial.accessErrors > 0 && partial.incomplete, "mid-enumeration permission failure remains partial")
    }
    let plan = CleaningPlan(days: 30, results: [], coverage: discovery.coverage)
    try expect(plan.partial, "discovery failure keeps plan partial")
    let data = try JSONEncoder().encode(plan)
    var old = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    old.removeValue(forKey: "coverage")
    let legacy = try JSONDecoder().decode(CleaningPlan.self, from: JSONSerialization.data(withJSONObject: old))
    try expect(legacy.coverage == nil, "old plan coverage remains unknown")
    let roundtrip = try JSONDecoder().decode(CleaningPlan.self, from: data)
    try expect(roundtrip.coverage?.count == discovery.coverage.count, "coverage persisted")

    let files = (0..<10_000).map { i in
        FileSnapshot(path: "/synthetic-only/\(10_000-i).data", root: "/synthetic-only", device: 0,
                     inode: UInt64(i), size: Int64(i), modifiedSeconds: 0, modifiedNanos: 0,
                     changedSeconds: 0, changedNanos: 0)
    }
    let index = FileQueryIndex(files: files)
    let token = ScanCancellation()
    let checkpoint = QueryCheckpoint(token)
    do {
        _ = try await index.query("", sort: .size, cancellation: token, checkpoint: { checkpoint.hit() })
        throw NSError(domain: "sort should cancel", code: 1)
    } catch is CancellationError {}
    let cancelledBuilds = await index.sortBuilds
    try expect(checkpoint.count == 100 && cancelledBuilds == 0, "sort cancellation stops actual work and cannot cache partial order")
    let rows = try await index.query("", sort: .size, cancellation: ScanCancellation())
    try expect(rows.count == files.count && rows.first?.size == 9_999, "query stable size order")
    let filtered = try await index.query("/123.data", sort: .size, cancellation: ScanCancellation())
    let builds = await index.sortBuilds
    try expect(filtered.count == 1 && builds == 1, "query reuses sort index across text changes")
    let filterToken = ScanCancellation()
    let filterCheckpoint = QueryCheckpoint(filterToken)
    do {
        _ = try await index.query("nothing", sort: .size, cancellation: filterToken, checkpoint: { filterCheckpoint.hit() })
        throw NSError(domain: "filter should cancel", code: 1)
    } catch is CancellationError {}
    try expect(filterCheckpoint.count == 100, "filter cancellation stops actual work")
    print("PASS: coverage denied/missing/ignored/cancelled/unknown; old plan compatibility; deterministic query cancellation and sort cache")
}
