import Foundation
import Darwin

private func cleanupFixture(_ root: URL) throws -> (BatchRunner<TestTrash>, [FileOperation], BatchReport) {
    let (store, executor, files) = try batchFixtures(root)
    let runner = BatchRunner(store: store, executor: executor)
    let report = try runner.run(files, stop: ScanCancellation()) { _ in }
    let records = try report.manifest.files.map { try executor.store.load($0.id) }
    return (runner, records, report)
}

func restoreCrashWorker(root: URL, stage: String) throws {
    let (runner, records, _) = try cleanupFixture(root)
    _ = try runner.restore(records, stop: ScanCancellation(), checkpoint: {
        if $0 == stage { _exit(78) }
    }) { _ in }
}

func runReviewTests(home: URL) throws {
    let fm = FileManager.default
    let root = home.appendingPathComponent("review-probe")
    let (batches, executor, files) = try batchFixtures(root)
    let domain = "review.fixture." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let upgrade = UpgradeCoordinator(base: root, preferences: ScanPreferences(defaults: defaults))
    _ = try upgrade.prepare()
    let policy = CandidatePolicy(ignores: IgnorePolicy(), excludedAreas: [], home: root, catalog: [:])
    let review = FrozenReview(files: files, revision: UUID(), selection: UUID(), ignores: policy.ignores, excluded: [])
    let gate = Preflight(operations: executor.store, batches: batches)
    func inspect(_ stop: ScanCancellation = ScanCancellation()) throws -> [String] {
        try gate.inspect(review, policy: policy, roots: Set(files.map(\.root)), stop: stop) { _ in }
    }
    let notes = try inspect()
    let before = try executor.store.recent()
    try expect(!notes.isEmpty && before.isEmpty, "new user preflight, no operation record")
    var stale = review
    stale.rules += 1
    try expect(rejected { try stale.verify(policy) }, "risk revision invalidates preflight")
    let changed = CandidatePolicy(ignores: IgnorePolicy(), excludedAreas: ["Library/Caches"], home: root, catalog: [:])
    try expect(rejected { try review.verify(changed) }, "changed scope blocks old review")
    let cancelled = ScanCancellation()
    cancelled.cancel()
    try expect(rejected { _ = try inspect(cancelled) }, "cancelled preflight")
    do {
        let lock = try OperationLease(directory: batches.directory)
        defer { withExtendedLifetime(lock) {} }
        try expect(rejected { _ = try inspect() }, "second window cannot preflight during a batch")
    }
    let markerURL = root.appendingPathComponent("Compatibility.json")
    let originalMarker = try Data(contentsOf: markerURL)
    var future = try CompatibilityGuard.manifest(at: root)!
    future.minimumReader += 1
    try PrivateDataFile.write(JSONEncoder().encode(future), to: markerURL)
    try expect(rejected { _ = try inspect() }, "preflight blocks unknown reader")
    try PrivateDataFile.write(originalMarker, to: markerURL)
    let db = executor.store.directory.appendingPathComponent("operations.sqlite3")
    if geteuid() != 0 {
        try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: db.path)
        try expect(rejected { _ = try inspect() }, "non-writable log blocks preflight")
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: db.path)
    }
    var intent = FileOperation(id: UUID(), createdAt: Date(), source: files[0], state: .prepared)
    try executor.store.write(intent)
    try expect(rejected { _ = try inspect() }, "unresolved overlapping evidence")
    intent.state = .failed
    try executor.store.write(intent)
    _ = try inspect()
    try Data("new occupant".utf8).write(to: URL(fileURLWithPath: files[0].path), options: .atomic)
    try expect(rejected { try gate.validate(review, policy: policy, roots: Set(files.map(\.root)), stop: ScanCancellation()) },
               "replacement after preflight prevents execution")
    try fm.moveItem(at: db, to: root.appendingPathComponent("saved-db"))
    try expect(rejected { _ = try upgrade.prepare() } && rejected { try executor.store.write(intent) },
               "missing adopted journal is not silently replaced")
    var rows: [AreaResult] = []
    for (folder, filename, expected) in [
        ("Library/Caches", "unmatched/thing", ReviewRisk.unknown),
        ("Library/Logs", "com.example.app/debug.log", .log),
        ("Library/Logs", "com.example.app/image.JPG.tmp", .personal),
        ("Library/Developer/Xcode/DerivedData", "Build/artifact", .derived)
    ] {
        let path = root.appendingPathComponent(folder).path
        var row = AreaResult(id: folder, path: path)
        let sample = FileSnapshot(path: path + "/" + filename, root: path, device: 0, inode: 10,
            size: 12, modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
        row.candidates = [sample]
        rows.append(row)
        let rule = CandidateRules.context(sample, home: root, catalog: [:]).explanation.ruleID
        try expect(ReviewRisk.classify(sample, rule: rule) == expected, "risk rule " + filename)
    }
    let owner = AppIdentity(id: "com.example.app", name: "Fixture", appPath: nil)
    let index = CandidateIndex.build(results: rows, home: root, catalog: [owner.id: owner])
    let all = FrozenReview(files: rows.flatMap(\.candidates), revision: UUID(), selection: UUID(),
                           ignores: IgnorePolicy(), excluded: [])
    let selection = try ReviewPlan(all, index: index, stop: ScanCancellation())
    let summary = selection.summary
    try expect(summary.personalCount == 1 && summary.unknownCount == 1 &&
               summary.groups.reduce(0) { $0 + $1.bytes } == 48, "mutually exclusive counts and bytes")
    let scoped = try selection.scope(including: [], stop: ScanCancellation())
    try expect(scoped.review.files.count == 3 && scoped.bytes == 36 && scoped.source.files == all.files &&
               !scoped.review.files.contains(rows[2].candidates[0]), "unknown included, personal withheld in same directory")
    let grant = summary.groups.first { $0.id.risk == .personal }!.id
    let expanded = try selection.scope(including: [grant], stop: ScanCancellation())
    try expect(expanded.review.files.count == 4 && expanded.bytes == 48, "explicit opt-in")
    try expect(rejected { _ = try selection.scope(including: [.init(owner: nil, directory: "/other", risk: .personal)], stop: ScanCancellation()) },
               "no unrelated grants")
    try expect(rejected { _ = try selection.scope(including: [], stop: cancelled) }, "cancel scope")
    try expect(scoped.runningWarning([owner.id]).contains(owner.id) && scoped.runningWarning([]).contains("不代表"),
               "running and unmatched applications")
    print("PASS: per-file risk, compound names, scope/rule invalidation, first use, conflict, read-only log, cancellation, missing DB")
    let integrated = home.appendingPathComponent("integrated")
    let (store, engine, selected) = try batchFixtures(integrated)
    _ = try UpgradeCoordinator(base: integrated, preferences: ScanPreferences(defaults: defaults)).prepare()
    let protected = integrated.appendingPathComponent("Library/Caches/keep.jpg")
    try Data("protected".utf8).write(to: protected)
    let personal = try FileSnapshot.capture(url: protected, root: protected.deletingLastPathComponent())
    let userSelection = FrozenReview(files: Array(selected.prefix(2)) + [personal], revision: UUID(),
                                     selection: UUID(), ignores: IgnorePolicy(), excluded: [])
    let current = CandidateIndex.build(results: [AreaResult(id: "cache", path: personal.root, candidates: userSelection.files)],
                                       home: integrated, catalog: [:])
    let plan = try ReviewPlan(userSelection, index: current, stop: ScanCancellation())
    let scope = try plan.scope(including: [], stop: ScanCancellation())
    let live = CandidatePolicy(ignores: IgnorePolicy(), excludedAreas: [], home: integrated, catalog: [:])
    let check = Preflight(operations: engine.store, batches: store)
    let roots = Set(selected.map(\.root))
    let unrelated = FileOperation(id: UUID(), createdAt: Date(), source: selected[2], state: .prepared)
    try engine.store.write(unrelated)
    let checked = try CheckedReview(scope, gate: check, policy: live, roots: roots, running: [], stop: ScanCancellation()) { _ in }
    let snapshot = checked.scope.review
    try expect(checked.notes.contains { $0.contains("其他未决") }, "unrelated unresolved intent warns instead of blocking")
    let batchesRunner = BatchRunner(store: store, executor: engine)
    let clean = try batchesRunner.run(snapshot.files, stop: ScanCancellation(), validate: {
        try check.validate(snapshot, policy: live, roots: roots, stop: ScanCancellation())
    }) { _ in }
    let history = try clean.manifest.files.map { try engine.store.load($0.id) }
    let parents = Dictionary(uniqueKeysWithValues: history.map { ($0.id, RestoreParent($0.source)!) })
    let restored = try batchesRunner.restore(history, parents: parents, stop: ScanCancellation()) { _ in }
    try expect(clean.counts.moved == 2 && restored.counts.moved == 2 && clean.id != restored.id, "end-to-end batches")
    for i in 0..<2 {
        let data = try Data(contentsOf: URL(fileURLWithPath: selected[i].path))
        try expect(data == Data("exact fixture \(i)".utf8), "byte-exact integrated restoration")
    }
    try selected[2].revalidate()
    try personal.revalidate()
    let allBatches = try store.dataFilesForUpgrade()
    try expect(allBatches.count == 8, "both formats validated for the next upgrade")
    print("PASS: isolated preflight through batch cleanup, unchanged unrelated file, exact batch restoration")
    let (runner, records, original) = try cleanupFixture(home.appendingPathComponent("batch-restore"))
    let occupied = URL(fileURLWithPath: records[0].source.path)
    try Data("occupant".utf8).write(to: occupied)
    try expect(runner.executor.eligibility(records[0]) == .occupied, "collision classification")
    try expect(runner.executor.eligibility(records[1]) == .ready, "read-only recovery check")
    let result = try runner.restore(records, stop: ScanCancellation()) { event in
        precondition(event.counts.total == 3)
    }
    try expect(result.counts.skipped == 1 && result.counts.moved == 2 && result.manifest.restoring, "partial batch restore")
    let saved = try runner.store.load(original.id)
    let data = try Data(contentsOf: occupied)
    try expect(saved.counts.moved == 3 && data == Data("occupant".utf8), "unchanged cleanup evidence, no overwrite")
    try expect(rejected { _ = try runner.restore(records, stop: ScanCancellation()) { _ in } },
               "another window cannot re-submit restored operations")
    let staleRecord = try runner.executor.store.load(records[1].id)
    try expect(runner.executor.eligibility(staleRecord) == .restored, "confirmed restoration")
    try expect(rejected { _ = try runner.restore([records[0], records[0]], stop: ScanCancellation()) { _ in } }, "duplicate refusal")
    do {
        let lock = try OperationLease(directory: runner.store.directory)
        defer { withExtendedLifetime(lock) {} }
        try expect(rejected { _ = try runner.restore(records, stop: ScanCancellation()) { _ in } }, "restore lock")
    }
    let (race, victims, _) = try cleanupFixture(home.appendingPathComponent("restore-parent-race"))
    let parent = URL(fileURLWithPath: victims[0].source.root)
    let parentIdentity = RestoreParent(victims[0].source)!
    let renamed = parent.deletingLastPathComponent().appendingPathComponent("renamed")
    let stop = ScanCancellation()
    let raceResult = try race.restore(victims, stop: stop, checkpoint: { stage in
        if stage == "restore-intent" {
            try! fm.moveItem(at: parent, to: renamed)
            try! fm.createDirectory(at: parent, withIntermediateDirectories: false)
            stop.cancel()
        }
    }) { _ in }
    try expect(raceResult.counts.moved == 0 && raceResult.counts.pending == 2, "parent replacement blocked at file boundary")
    for record in victims {
        try record.trashSnapshot!.revalidate()
        try expect(!fm.fileExists(atPath: record.source.path), "replacement never receives file")
    }
    let oldReview = try race.restore([victims[0]], parents: [victims[0].id: parentIdentity], stop: ScanCancellation()) { _ in }
    try expect(oldReview.counts.skipped == 1, "parent swap after review cannot redirect restoration")
    try victims[0].trashSnapshot!.revalidate()
    try fm.removeItem(atPath: victims[0].trashPath!)
    try expect(race.executor.eligibility(victims[0]) == .missing, "missing Trash evidence")
    let (failed, retry, _) = try cleanupFixture(home.appendingPathComponent("restore-summary-failure"))
    var failing = failed.store
    failing.checkpoint = { if $0 == "moved" { throw CocoaError(.fileWriteOutOfSpace) } }
    let partial = try BatchRunner(store: failing, executor: failed.executor).restore(retry, stop: ScanCancellation()) { _ in }
    let reopened = try failed.recover(partial.id)
    try expect(partial.counts.moved == 1 && reopened.counts.moved == 1 && reopened.counts.pending == 2, "durable restore before summary failure")
    for stage in ["created", "in-flight", "restore-intent", "restore-moved", "applied", "summarized"] {
        let folder = home.appendingPathComponent("restore-crash-" + stage)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--restore-crash-worker", folder.path, stage]
        try child.run(); child.waitUntilExit()
        try expect(child.terminationStatus == 78, "restore crash reached " + stage)
        let store = BatchStore(directory: folder.appendingPathComponent("Operations/Batches"))
        let ids = try store.identifiers()
        let batchID = try ids.first { try store.load($0).manifest.restoring }!
        let trash = folder.appendingPathComponent("Trash")
        let cache = folder.appendingPathComponent("Library/Caches")
        let worker = CleaningExecutor(store: OperationStore(directory: folder.appendingPathComponent("Operations")),
            service: TestTrash(directory: trash), allowedRoots: [cache], trashRoot: trash)
        let report = try BatchRunner(store: store, executor: worker).recover(batchID)
        let expected = stage == "summarized" ? 3 : (["restore-moved", "applied"].contains(stage) ? 1 : 0)
        let actual = try fm.contentsOfDirectory(atPath: cache.path).count
        try expect(report.counts.total == 3 && report.counts.moved == expected && actual == expected, "no auto-resume: " + stage)
    }
    print("PASS: restore batches, identity, locks, occupancy, parent replacement, stop, missing evidence, summary failure, six crash windows")
}
