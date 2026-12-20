import Foundation
import Darwin

private struct StopAfterMoveTrash: TrashService {
    let directory: URL
    let stop: ScanCancellation
    func trash(_ source: URL) throws -> URL {
        let result = try TestTrash(directory: directory).trash(source)
        stop.cancel()
        return result
    }
}

private struct ThrowAfterMoveTrash: TrashService {
    let directory: URL
    func trash(_ source: URL) throws -> URL {
        _ = try TestTrash(directory: directory).trash(source)
        throw CocoaError(.fileWriteUnknown)
    }
}

func batchFixtures(_ root: URL) throws -> (BatchStore, CleaningExecutor<TestTrash>, [FileSnapshot]) {
    let fm = FileManager.default
    let cache = root.appendingPathComponent("Library/Caches")
    let trash = root.appendingPathComponent("Trash")
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    try fm.createDirectory(at: trash, withIntermediateDirectories: true)
    let files = try (0..<3).map { i in
        let url = cache.appendingPathComponent("file-\(i)")
        try Data("exact fixture \(i)".utf8).write(to: url)
        return try FileSnapshot.capture(url: url, root: cache)
    }
    let operations = OperationStore(directory: root.appendingPathComponent("Operations"))
    return (BatchStore(directory: operations.directory.appendingPathComponent("Batches")),
            CleaningExecutor(store: operations, service: TestTrash(directory: trash), allowedRoots: [cache], trashRoot: trash), files)
}

func batchCrashWorker(root: URL, stage: String) throws {
    let (store, executor, files) = try batchFixtures(root)
    _ = try BatchRunner(store: store, executor: executor).run(files, stop: ScanCancellation(), checkpoint: {
        if $0 == stage { _exit(77) }
    }) { _ in }
}

func runBatchTests(home: URL) throws {
    let fm = FileManager.default
    let (store, executor, files) = try batchFixtures(home.appendingPathComponent("batch-normal"))
    let report = try BatchRunner(store: store, executor: executor).run(files, stop: ScanCancellation()) { event in
        precondition(event.counts.total == 3)
        precondition(event.counts.processed <= 3)
    }
    try expect(report.counts.moved == 3 && report.header.state == .completed, "all batch files moved")
    let persisted = try store.load(report.id)
    try expect(persisted.counts.moved == 3, "batch persisted exact outcomes")
    for file in report.manifest.files {
        let record = try executor.store.load(file.id)
        try expect(record.source == file.source, "batch frozen selection associated to file journal")
    }
    let mismatched = BatchManifest(id: UUID(), createdAt: Date(), files: [BatchFile(id: report.manifest.files[0].id, source: files[1])])
    try store.create(mismatched)
    try store.write(BatchOutcome(id: mismatched.files[0].id, state: .inFlight), batch: mismatched.id)
    let mismatch = try BatchRunner(store: store, executor: executor).recover(mismatched.id)
    try expect(mismatch.counts.attention == 1 && mismatch.counts.moved == 0, "batch association must match exact file snapshot, not just operation UUID")
    // The stop token must not interrupt the current file transaction.
    let (stopStore, stopExecutor, stopFiles) = try batchFixtures(home.appendingPathComponent("batch-stop"))
    let token = ScanCancellation()
    let stopping = CleaningExecutor(store: stopExecutor.store,
        service: StopAfterMoveTrash(directory: stopExecutor.trashRoot, stop: token),
        allowedRoots: stopExecutor.allowedRoots, trashRoot: stopExecutor.trashRoot)
    let stopped = try BatchRunner(store: stopStore, executor: stopping).run(stopFiles, stop: token) { _ in }
    try expect(stopped.header.state == .stopped && stopped.counts.moved == 1 && stopped.counts.pending == 2,
               "stop completes in-flight file and never starts next")
    try stopFiles[1].revalidate(); try stopFiles[2].revalidate()
    let (failedStore, failedExecutor, failedFiles) = try batchFixtures(home.appendingPathComponent("batch-summary-fail"))
    var injected = failedStore
    injected.checkpoint = { phase in if phase == "moved" { throw CocoaError(.fileWriteOutOfSpace) } }
    let partial = try BatchRunner(store: injected, executor: failedExecutor).run(failedFiles, stop: ScanCancellation()) { _ in }
    try expect(partial.counts.moved == 1 && partial.counts.failed == 0 && partial.counts.pending == 2,
               "item summary failure never reclassifies successful move as failure")
    let recovered = try BatchRunner(store: failedStore, executor: failedExecutor).recover(partial.id)
    try expect(recovered.header.state == .interrupted && recovered.counts.moved == 1 && recovered.counts.pending == 2,
               "reopen uses file journal without resuming pending files")
    var prepareFailure = failedStore
    prepareFailure.checkpoint = { _ in throw CocoaError(.fileWriteOutOfSpace) }
    try expect(rejected {
        _ = try BatchRunner(store: prepareFailure, executor: failedExecutor).run(Array(failedFiles.dropFirst()), stop: ScanCancellation()) { _ in }
    }, "preparation failure rejects execution")
    try failedFiles[1].revalidate(); try failedFiles[2].revalidate()

    let (uncertainStore, original, uncertainFiles) = try batchFixtures(home.appendingPathComponent("batch-uncertain"))
    let uncertainExecutor = CleaningExecutor(store: original.store, service: ThrowAfterMoveTrash(directory: original.trashRoot),
        allowedRoots: original.allowedRoots, trashRoot: original.trashRoot)
    let uncertain = try BatchRunner(store: uncertainStore, executor: uncertainExecutor).run(uncertainFiles, stop: ScanCancellation()) { _ in }
    try expect(uncertain.header.state == .interrupted && uncertain.counts.attention == 1 && uncertain.counts.pending == 2,
               "ambiguous move stops later files and is not failed or successful")
    try uncertainFiles[1].revalidate(); try uncertainFiles[2].revalidate()
    let reconciled = try BatchRunner(store: uncertainStore, executor: original).recover(uncertain.id)
    try expect(reconciled.counts.moved == 1 && reconciled.counts.pending == 2 && reconciled.counts.attention == 0,
               "attention recovers only from per-file journal and identity evidence, never resumes")

    for mode in ["rejected", "partial", "before-stop", "after-stop", "empty"] {
        let (scenarioStore, original, scenarioFiles) = try batchFixtures(home.appendingPathComponent("batch-" + mode))
        var executor = original
        let stop = ScanCancellation()
        if mode == "before-stop" { stop.cancel() }
        if mode == "rejected" { executor.checkCleanupPolicy = { _ in throw IgnoreError.ignored } }
        if mode == "partial" {
            executor.checkCleanupPolicy = { file in
                if file.path.hasSuffix("file-0") { throw CocoaError(.fileReadNoPermission) }
            }
        }
        if mode == "empty" {
            try expect(rejected { _ = try BatchRunner(store: scenarioStore, executor: executor).run([], stop: stop) { _ in } }, "empty batch rejected")
            continue
        }
        let result = try BatchRunner(store: scenarioStore, executor: executor).run(scenarioFiles, stop: stop,
            checkpoint: { if mode == "after-stop" && $0 == "summarized" { stop.cancel() } }) { _ in }
        switch mode {
        case "rejected": try expect(result.counts.skipped == 3 && result.counts.moved == 0, "all rejected, no file moves")
        case "partial": try expect(result.counts.failed == 1 && result.counts.moved == 2, "partial failure has disjoint terminal counts")
        case "before-stop": try expect(result.counts.pending == 3 && result.header.state == .stopped, "stop before first file")
        default: try expect(result.counts.moved == 3 && result.header.state == .completed, "late stop cannot rewrite completed result")
        }
    }

    for stage in ["created", "in-flight", "applied", "summarized"] {
        let root = home.appendingPathComponent("batch-crash-" + stage)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--batch-crash-worker", root.path, stage]
        try child.run(); child.waitUntilExit()
        try expect(child.terminationStatus == 77, "batch subprocess reached " + stage)
        let batchStore = BatchStore(directory: root.appendingPathComponent("Operations/Batches"))
        let id = try batchStore.identifiers().first!
        let saved = try batchStore.load(id)
        let recovery = CleaningExecutor(store: OperationStore(directory: root.appendingPathComponent("Operations")),
            service: TestTrash(directory: root.appendingPathComponent("Trash")),
            allowedRoots: [root.appendingPathComponent("Library/Caches")], trashRoot: root.appendingPathComponent("Trash"))
        let reopened = try BatchRunner(store: batchStore, executor: recovery).recover(id)
        let expectedMoved = stage == "summarized" ? 3 : (stage == "applied" ? 1 : 0)
        try expect(reopened.counts.total == 3 && reopened.counts.moved == expectedMoved, "batch crash recovery counts " + stage)
        try expect(reopened.counts.attention == (stage == "in-flight" ? 1 : 0), "missing file journal stays uncertain")
        let sourceCount = try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Library/Caches").path).count
        try expect(sourceCount == 3 - expectedMoved, "no automatic resume after " + stage)
        try expect(saved.id == reopened.id, "batch identity stable after crash")
    }
    let suite = "com.safeclean.batch-upgrade-test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let originalSelection = store.directory.appendingPathComponent(report.id.uuidString + "/Selection.json")
    let selectionBytes = try Data(contentsOf: originalSelection)
    let adopted = try UpgradeCoordinator(base: store.base, preferences: ScanPreferences(defaults: defaults)).prepare()
    guard let backup = adopted.backup else { throw UpgradeError.backup }
    let backedSelection = try Data(contentsOf: backup.appendingPathComponent("Operations/Batches/" + report.id.uuidString + "/Selection.json"))
    try expect(backedSelection == selectionBytes, "batch immutable selection included byte-for-byte in verified upgrade backup")
    let backedBatch = BatchStore(directory: backup.appendingPathComponent("Operations/Batches"))
    let backupReport = try backedBatch.load(report.id)
    try expect(backupReport.counts.moved == 3, "batch outcomes survive upgrade backup")
    var previous = try CompatibilityGuard.manifest(at: store.base)!
    previous.minimumReader = 2
    previous.minimumWriterBuild = 5
    previous.lastWriterBuild = 5
    previous.applicationVersion = "0.4.0"
    try PrivateDataFile.write(JSONEncoder().encode(previous), to: store.base.appendingPathComponent("Compatibility.json"))
    let upgraded = try UpgradeCoordinator(base: store.base, preferences: ScanPreferences(defaults: defaults)).prepare()
    try expect(upgraded.backup != nil, "0.4.0-compatible batch data receives verified backup on build upgrade")
    let current = try CompatibilityGuard.manifest(at: store.base)!
    try expect(current.lastWriterBuild == AppDataVersion.build && current.minimumReader == 3,
               "restore batches require reader 3")
    let retained = try store.load(report.id)
    try expect(retained.counts.moved == 3, "build upgrade preserves batch outcomes")
    try expect(rejected { try CompatibilityGuard.validate(current, reader: 2, build: 5) }, "old build cannot write newer metadata")
    if geteuid() != 0 {
        let deniedRoot = home.appendingPathComponent("batch-denied-parent")
        let (denied, _, _) = try batchFixtures(deniedRoot)
        try fm.createDirectory(at: denied.directory, withIntermediateDirectories: true)
        let parent = denied.directory.deletingLastPathComponent()
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: parent.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path) }
        try expect(rejected { _ = try denied.identifiers() }, "unreadable batch parent cannot be silently treated as empty history")
    }
    print("PASS: durable batches, stop at file boundary, summary failure, prepare failure, four subprocess crash windows, no automatic resume, batch upgrade backup")
}
