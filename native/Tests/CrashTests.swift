import Foundation
import Darwin

func crashWorker(root: URL, stage: String) throws {
    let sourceURL = root.appendingPathComponent("Library/Caches/fixture")
    let cache = sourceURL.deletingLastPathComponent()
    let trash = root.appendingPathComponent("Trash")
    let db = try OperationDatabase(directory: root.appendingPathComponent("Operations"))
    let lease = try OperationLease(directory: root.appendingPathComponent("Operations"))
    let snapshot = try FileSnapshot.capture(url: sourceURL, root: cache)
    var record = FileOperation(id: UUID(), createdAt: Date(), source: snapshot, state: .prepared)
    func exitNow() -> Never {
        // Keep the connection and its WAL open: bypass normal teardown/checkpointing.
        withExtendedLifetime((db, lease)) { _exit(77) }
    }
    try db.write(record)
    if stage == "prepared" { exitNow() }
    let destination = try TestTrash(directory: trash).trash(sourceURL)
    if stage == "moved" { exitNow() }
    record.trashPath = destination.path
    try db.write(record)
    if stage == "destination" { exitNow() }
    record.trashSnapshot = try FileSnapshot.capture(url: destination, root: trash)
    record.state = .restoring
    try db.write(record)
    if stage == "restoring" { exitNow() }
    if stage == "restored" {
        try FileManager.default.moveItem(at: destination, to: sourceURL)
        exitNow()
    }
    throw NSError(domain: "UnknownCrashStage", code: 1)
}

func runCrashTests(home: URL) throws {
    let fm = FileManager.default
    for stage in ["prepared", "moved", "destination", "restoring", "restored"] {
        let root = home.appendingPathComponent("crash-process-" + stage)
        let cache = root.appendingPathComponent("Library/Caches")
        let trash = root.appendingPathComponent("Trash")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let file = cache.appendingPathComponent("fixture")
        let expected = Data(("fixture-" + stage).utf8)
        try expected.write(to: file)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--crash-worker", root.path, stage]
        try child.run()
        child.waitUntilExit()
        try expect(child.terminationStatus == 77, "child reached crash point: " + stage)
        let store = OperationStore(directory: root.appendingPathComponent("Operations"))
        let records = try store.recent()
        try expect(records.count == 1, "committed WAL record survives exit: " + stage)
        let executor = CleaningExecutor(store: store, service: TestTrash(directory: trash),
                                       allowedRoots: [cache], trashRoot: trash)
        let recovered = try executor.reconcile(records[0].id)
        switch stage {
        case "prepared":
            try expect(recovered.state == .prepared, "unmoved intent remains non-executable")
        case "restored":
            try expect(recovered.state == .restored, "restore detected after child exit")
        default:
            try expect(recovered.state == .trashed, "interrupted move recovered: " + stage)
            _ = try executor.restore(recovered.id)
        }
        let actual = try Data(contentsOf: file)
        try expect(actual == expected, "fixture content preserved: " + stage)
        let leftovers = try fm.contentsOfDirectory(atPath: trash.path)
        try expect(leftovers.isEmpty, "no stranded test file: " + stage)
    }
    print("PASS: five subprocess crash windows, WAL reopen, reconciliation and exact-content recovery")
}
