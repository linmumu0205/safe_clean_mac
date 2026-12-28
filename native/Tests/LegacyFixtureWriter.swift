import Foundation

struct FixtureTrash: TrashService {
    let root: URL
    func trash(_ source: URL) throws -> URL {
        let destination = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(at: source, to: destination)
        return destination
    }
}

// Compiled against published sources, not current store implementations.
@main
struct LegacyFixtureWriter {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { throw CocoaError(.fileReadInvalidFileName) }
        let fm = FileManager.default
        let home = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        guard fm.fileExists(atPath: home.appendingPathComponent(".upgrade-test-fixture").path),
              let defaults = UserDefaults(suiteName: CommandLine.arguments[2]) else { throw CocoaError(.fileReadInvalidFileName) }
        let cache = home.appendingPathComponent("Library/Caches")
        let trash = home.appendingPathComponent("FixtureTrash")
        let base = home.appendingPathComponent("Data")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        func fixture(_ name: String) throws -> FileSnapshot {
            let file = cache.appendingPathComponent(name)
            try Data(("legacy " + name).utf8).write(to: file)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: file.path)
            return try FileSnapshot.capture(url: file, root: cache)
        }
        let planned = try fixture("planned.data")
        var area = AreaResult(id: "Library/Caches", path: cache.path)
        area.candidates = [planned]; area.eligible = 1; area.bytes = planned.size
        let plan = CleaningPlan(days: 60, results: [area])
        _ = try PlanStore(directory: base.appendingPathComponent("Plans")).save(plan)
        let source = try fixture("restorable.data")
        let record = try CleaningExecutor(store: OperationStore(directory: base.appendingPathComponent("Operations")),
            service: FixtureTrash(root: trash), allowedRoots: [cache], trashRoot: trash).apply(source)
        let legacyRecord = FileOperation(id: UUID(), createdAt: Date(), source: planned, state: .failed, message: "legacy JSON fixture")
        try JSONEncoder().encode(legacyRecord).write(to: base.appendingPathComponent("Operations/" + legacyRecord.id.uuidString + ".json"))
        ScanPreferences(defaults: defaults).excludedAreas = ["Library/Logs"]
        defaults.synchronize()
        let preferences = ["excludedScanAreas.v1": ScanPreferences(defaults: defaults).excludedAreas.sorted()]
        try JSONEncoder().encode(preferences).write(to: home.appendingPathComponent("FixturePreferences.json"))
        let ids = ["plan": plan.id.uuidString, "operation": record.id.uuidString]
        try JSONEncoder().encode(ids).write(to: home.appendingPathComponent("FixtureIDs.json"))
        #if FIXTURE_V041 || FIXTURE_V050 || FIXTURE_V060
        let batchStore = BatchStore(directory: base.appendingPathComponent("Operations/Batches"))
        let executor = CleaningExecutor(store: OperationStore(directory: base.appendingPathComponent("Operations")),
            service: FixtureTrash(root: trash), allowedRoots: [cache], trashRoot: trash)
        _ = try BatchRunner(store: batchStore, executor: executor).run([fixture("batch.data")], stop: ScanCancellation()) { _ in }
        #endif
        #if FIXTURE_V030 || FIXTURE_V041 || FIXTURE_V050 || FIXTURE_V060
        var ignores = IgnorePolicy()
        ignores.applicationIDs = ["com.fixture.protected"]
        try IgnoreStore(url: base.appendingPathComponent("IgnoreRules.json")).save(ignores)
        _ = try UpgradeCoordinator(base: base, preferences: ScanPreferences(defaults: defaults)).prepare()
        #endif
    }
}
