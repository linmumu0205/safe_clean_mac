import Foundation

func runPolicyTests(home: URL) throws {
    let fm = FileManager.default
    let fixture = home.appendingPathComponent("policy-fixtures")
    let cache = fixture.appendingPathComponent("Library/Caches")
    let logs = fixture.appendingPathComponent("Library/Logs")
    let container = fixture.appendingPathComponent("Library/Containers/com.fixture.one/Data/Library/Caches")
    let developer = fixture.appendingPathComponent("Library/Developer/Xcode/DerivedData")
    func snapshot(_ root: URL, _ name: String) throws -> FileSnapshot {
        let url = root.appendingPathComponent(name)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: url)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: url.path)
        return try FileSnapshot.capture(url: url, root: root)
    }
    let one = AppIdentity(id: "com.fixture.one", name: "Same Name", appPath: nil)
    let two = AppIdentity(id: "com.fixture.two", name: "Same Name", appPath: nil)
    let catalog = [one.id: one, two.id: two]
    let files = try [snapshot(cache, "com.fixture.one/App/a"), snapshot(logs, "com.fixture.one/log"),
                     snapshot(cache, "com.fixture.two/file"), snapshot(cache, "com.fixture.one.extra/file"),
                     snapshot(container, "resource"), snapshot(developer, "build/file")]
    let contexts = files.map { CandidateRules.context($0, home: fixture, catalog: catalog) }
    try expect(contexts[0].owner == one && contexts[1].owner == one && contexts[4].owner == one, "exact ownership across roots")
    try expect(contexts[2].owner == two && contexts[3].owner == nil, "same names and prefixes do not merge apps")
    try expect(contexts[5].owner?.id == "com.apple.dt.Xcode", "developer rule without installed app")
    let noApp = CandidateRules.context(files[4], home: fixture, catalog: [:])
    try expect(noApp.owner?.id == one.id && noApp.confidence.contains("未确认安装"), "missing app is not orphan evidence")
    try expect(contexts[0].explanation.eligibility(days: 90).contains("90") &&
               !contexts[0].explanation.eligibility(days: 90).contains("30"), "actual cutoff explanation")
    for (path, ruleID) in [("Library/Logs", "user-log"), ("Library/Application Support/CrashReporter", "crash-report"),
                            ("Library/Developer/CoreSimulator/Caches", "simulator-cache")] {
        let file = try snapshot(fixture.appendingPathComponent(path), "sample/file")
        let rule = CandidateRules.context(file, home: fixture, catalog: catalog).explanation
        try expect(rule.ruleID == ruleID && rule.version == 1 && !rule.impact.isEmpty, "versioned explanation coverage")
    }
    var areas = Dictionary(grouping: files, by: \.root).map { root, values -> AreaResult in
        var result = AreaResult(id: String(root.dropFirst(fixture.path.count + 1)), path: root)
        result.candidates = values; result.eligible = values.count; result.examined = values.count
        result.bytes = values.reduce(0) { $0 + $1.size }
        return result
    }
    let index = CandidateIndex.build(results: areas + areas, home: fixture, catalog: catalog)
    try expect(index.groups.count == 4 && index.groups.reduce(0) { $0 + $1.eligible } == files.count, "grouping deduplicates paths")
    try expect(index.groups.reduce(Int64(0)) { $0 + $1.bytes } == files.reduce(0) { $0 + $1.size }, "group and area bytes match")
    let store = IgnoreStore(url: fixture.appendingPathComponent("Settings/IgnoreRules.json"))
    var policy = try store.load()
    policy.applicationIDs.insert(one.id)
    try store.save(policy)
    try expect(tryLoadPolicy(store).applicationIDs == [one.id], "application ignore survives reopening")
    var candidatePolicy = CandidatePolicy(ignores: policy, excludedAreas: [], home: fixture, catalog: catalog)
    try expect(!candidatePolicy.permits(files[0]) && !candidatePolicy.permits(files[4]) && candidatePolicy.permits(files[2]), "application ignore covers roots only for exact identity")
    let plan = CleaningPlan(days: 30, results: areas)
    let reviewed = plan.review(allowedAreas: Scanner.areas(home: fixture), permits: candidatePolicy.permits)
    try expect(reviewed.skipped == 3, "old plan rechecks current ignores")
    policy.applicationIDs = []
    try policy.addDirectory(URL(fileURLWithPath: files[0].path).deletingLastPathComponent(), root: cache)
    let sibling = try snapshot(cache, "com.fixture.one/Application/file")
    try expect(policy.ignores(files[0], ownerID: one.id) && !policy.ignores(sibling, ownerID: one.id), "directory component boundary")
    try expect(rejected { try policy.addDirectory(cache.appendingPathComponent("../Logs"), root: cache) }, "escape rejected")
    let symlink = cache.appendingPathComponent("redirected")
    try fm.createSymbolicLink(at: symlink, withDestinationURL: logs)
    try expect(rejected { try policy.addDirectory(symlink, root: cache) }, "symlink ignore rejected")
    try store.save(policy)
    candidatePolicy = CandidatePolicy(ignores: try store.load(), excludedAreas: [], home: fixture, catalog: catalog)
    let filtered = candidatePolicy.filter(areas)
    try expect(filtered.reduce(0) { $0 + $1.eligible } == files.count - 1, "old result filtering updates accounting")
    let scan = Scanner.scan(area: ScanArea(id: "Library/Caches", url: cache), cutoff: Date(), permits: candidatePolicy.permits) { _ in }
    try expect(!scan.candidates.contains { $0.path == files[0].path }, "scan respects ignores")
    let journal = OperationStore(directory: fixture.appendingPathComponent("Settings/Operations"))
    let trash = fixture.appendingPathComponent("Trash")
    try fm.createDirectory(at: trash, withIntermediateDirectories: true)
    var executor = CleaningExecutor(store: journal, service: TestTrash(directory: trash), allowedRoots: [cache, logs, container], trashRoot: trash)
    executor.checkCleanupPolicy = { file in
        let current = CandidatePolicy(ignores: try store.load(), excludedAreas: [], home: fixture, catalog: catalog)
        guard current.permits(file) else { throw IgnoreError.ignored }
    }
    try expect(rejected { _ = try executor.apply(files[0]) }, "execution blocks stale selection")
    let moved = try executor.apply(files[1])
    policy.applicationIDs.insert(one.id)
    try store.save(policy)
    _ = try executor.restore(moved.id)
    try expect(fm.fileExists(atPath: files[1].path), "ignore does not block restoration")
    try Data("broken".utf8).write(to: store.url)
    try expect(rejected { _ = try store.load() } && rejected { try store.save(IgnorePolicy()) }, "corrupt config cannot silently reset")
    try expect(rejected { _ = try executor.apply(files[2]) }, "corruption blocks cleanup without mutating source")
    try files[2].revalidate()
    let linkStore = IgnoreStore(url: fixture.appendingPathComponent("dangling-config.json"))
    try fm.createSymbolicLink(at: linkStore.url, withDestinationURL: fixture.appendingPathComponent("absent.json"))
    try expect(rejected { _ = try linkStore.load() }, "dangling configuration symlink rejected")
    let futureStore = IgnoreStore(url: fixture.appendingPathComponent("future-config.json"))
    try Data("{\"schemaVersion\":99,\"applicationIDs\":[],\"directories\":[]}".utf8).write(to: futureStore.url)
    try expect(rejected { _ = try futureStore.load() }, "unknown policy version rejected")
    let guarded = try snapshot(cache, "com.fixture.two/guarded")
    var checks = 0
    var twice = CleaningExecutor(store: journal, service: TestTrash(directory: trash), allowedRoots: [cache], trashRoot: trash)
    twice.checkCleanupPolicy = { _ in
        checks += 1
        if checks == 2 { throw IgnoreError.ignored }
    }
    try expect(rejected { _ = try twice.apply(guarded) } && checks == 2, "policy rechecked immediately before move")
    try guarded.revalidate()
    let domain = "policy.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let preferences = ScanPreferences(defaults: defaults)
    preferences.excludedAreas = ["Library/Caches"]
    let legacyExcluded = try preferences.validatedExcludedAreas()
    try expect(legacyExcluded == ["Library/Caches"], "legacy exclusions retained")
    defaults.set("broken", forKey: "excludedScanAreas.v1")
    try expect(rejected { _ = try preferences.validatedExcludedAreas() }, "damaged legacy preferences rejected")
    policy.applicationIDs = []
    policy.directories = []
    let restoredPolicy = CandidatePolicy(ignores: policy, excludedAreas: [], home: fixture, catalog: catalog)
    try expect(restoredPolicy.filter(areas).reduce(0) { $0 + $1.eligible } == files.count, "unignore restores retained results")
    areas.removeAll()
    print("PASS: ownership, explanations, grouping, ignores, legacy compatibility, old plans, stale selections, corruption and restore")
}

private func tryLoadPolicy(_ store: IgnoreStore) -> IgnorePolicy { try! store.load() }
