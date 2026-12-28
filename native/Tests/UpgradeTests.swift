import Foundation
import SQLite3
import Darwin

func upgradeCrashWorker(root: URL, stage: String) throws {
    guard let suite = ProcessInfo.processInfo.environment["SAFE_CLEAN_UPGRADE_DEFAULTS"],
          let defaults = UserDefaults(suiteName: suite) else { throw UpgradeError.corrupt }
    let exported = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: root.appendingPathComponent("FixturePreferences.json")))
    defaults.set(exported["excludedScanAreas.v1"], forKey: "excludedScanAreas.v1")
    let coordinator = UpgradeCoordinator(base: root.appendingPathComponent("Data"), preferences: ScanPreferences(defaults: defaults),
        checkpoint: { checkpoint in if checkpoint == stage { _exit(79) } })
    _ = try coordinator.prepare()
}

func runUpgradeTests(home: URL) throws {
    let fm = FileManager.default
    guard let writer = ProcessInfo.processInfo.environment["SAFE_CLEAN_LEGACY_WRITER"] else { throw UpgradeError.corrupt }
    var suiteIDs: [String] = []
    defer { for id in suiteIDs { UserDefaults(suiteName: id)?.removePersistentDomain(forName: id) } }
    func fixture(_ name: String, writerOverride: String? = nil) throws -> (URL, ScanPreferences, [String: String]) {
        let root = home.appendingPathComponent("upgrade-" + name)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent(".upgrade-test-fixture"))
        let suite = "com.safeclean.upgrade-test." + UUID().uuidString
        suiteIDs.append(suite)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: writerOverride ?? writer)
        process.arguments = [root.path, suite]
        try process.run(); process.waitUntilExit()
        try expect(process.terminationStatus == 0, "published fixture writer succeeds")
        let ids = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: root.appendingPathComponent("FixtureIDs.json")))
        // Import the old writer's actual preference representation into an isolated suite.
        // CLI subprocess preference domains are not assumed to share a daemon/cache.
        let exported = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: root.appendingPathComponent("FixturePreferences.json")))
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(exported["excludedScanAreas.v1"], forKey: "excludedScanAreas.v1")
        return (root, ScanPreferences(defaults: defaults), ids)
    }
    let (root, preferences, ids) = try fixture("normal")
    print("Upgrade test: published fixture loaded")
    let base = root.appendingPathComponent("Data")
    let dbURL = base.appendingPathComponent("Operations/operations.sqlite3")
    try expect(tryValue { try DatabaseUpgrade.inspect(dbURL) } == 0, "published database starts at unversioned schema zero")
    let planStore = PlanStore(directory: base.appendingPathComponent("Plans"))
    let planID = UUID(uuidString: ids["plan"]!)!
    let planURL = planStore.directory.appendingPathComponent(planID.uuidString + ".json")
    let planBytes = try Data(contentsOf: planURL)
    var ignores = IgnorePolicy()
    ignores.applicationIDs = ["com.fixture.protected"]
    try IgnoreStore(url: base.appendingPathComponent("IgnoreRules.json")).save(ignores)
    // Keep committed records in an uncheckpointed WAL during the upgrade backup.
    let liveDB = try DatabaseUpgrade.open(dbURL, readonly: false)
    defer { sqlite3_close(liveDB) }
    guard sqlite3_exec(liveDB, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0", nil, nil, nil) == SQLITE_OK else { throw UpgradeError.database }
    let oldPlan = try planStore.load(id: planID)
    let extra = FileOperation(id: UUID(), createdAt: Date(), source: oldPlan.files[0], state: .failed)
    let hex = try JSONEncoder().encode(extra).map { String(format: "%02x", $0) }.joined()
    guard sqlite3_exec(liveDB, "INSERT INTO operations VALUES('\(extra.id.uuidString)',X'\(hex)')", nil, nil, nil) == SQLITE_OK else { throw UpgradeError.database }
    let report = try UpgradeCoordinator(base: base, preferences: preferences).prepare()
    print("Upgrade test: adoption completed")
    guard let backup = report.backup else { throw UpgradeError.backup }
    let backupMode = try fm.attributesOfItem(atPath: backup.path)[.posixPermissions] as? NSNumber
    let preferencesMode = try fm.attributesOfItem(atPath: backup.appendingPathComponent("Preferences.json").path)[.posixPermissions] as? NSNumber
    try expect(backupMode?.intValue == 0o700 && preferencesMode?.intValue == 0o600, "upgrade backups remain private")
    try expect(tryValue { try DatabaseUpgrade.inspect(dbURL) } == 1, "legacy database adopted without changing payload format")
    let backed = try OperationDatabase(directory: backup.appendingPathComponent("Operations")).read()
    try expect(backed.contains { $0.id == extra.id }, "online backup includes committed live WAL record")
    let backedPlanBytes = try Data(contentsOf: backup.appendingPathComponent("Plans/" + planID.uuidString + ".json"))
    let currentPlanBytes = try Data(contentsOf: planURL)
    try expect(backedPlanBytes == planBytes && currentPlanBytes == planBytes, "old plan bytes preserved and backed up")
    let savedExclusions = try JSONDecoder().decode([String].self, from: Data(contentsOf: backup.appendingPathComponent("Preferences.json")))
    try expect(savedExclusions == ["Library/Logs"] && preferences.excludedAreas == ["Library/Logs"], "old preferences backed up and retained")
    let reloaded = try IgnoreStore(url: base.appendingPathComponent("IgnoreRules.json")).load()
    try expect(reloaded.applicationIDs == ignores.applicationIDs, "existing 0.3 ignore rules survive adoption")
    let review = try planStore.load(id: planID).review(allowedAreas: Scanner.areas(home: root))
    try expect(review.skipped == 0 && review.areas.reduce(0) { $0 + $1.eligible } == 1, "old plan rehydrates in current version")
    let journal = OperationStore(directory: base.appendingPathComponent("Operations"))
    let history = try journal.recent()
    try expect(history.count == 3 && history.contains { $0.message == "legacy JSON fixture" }, "SQLite and legacy JSON histories remain readable")
    let operation = try journal.load(UUID(uuidString: ids["operation"]!)!)
    let executor = CleaningExecutor(store: journal, service: TestTrash(directory: root.appendingPathComponent("FixtureTrash")),
        allowedRoots: [root.appendingPathComponent("Library/Caches")], trashRoot: root.appendingPathComponent("FixtureTrash"))
    _ = try executor.restore(operation.id)
    let restored = try Data(contentsOf: URL(fileURLWithPath: operation.source.path))
    print("Upgrade test: legacy restoration completed")
    try expect(restored == Data("legacy restorable.data".utf8), "current executor restores file moved by published version")
    try expect(tryValue { try UpgradeCoordinator(base: base, preferences: preferences).prepare().backup } == nil, "completed upgrade is idempotent")
    let lease = try OperationLease(directory: journal.directory)
    try expect(rejected { _ = try UpgradeCoordinator(base: base, preferences: preferences).prepare() }, "concurrent upgrade refused")
    withExtendedLifetime(lease) {}

    for stage in ["backed-up", "database-migrated", "before-manifest"] {
        print("Upgrade test: subprocess checkpoint \(stage)")
        let (crashRoot, prefs, _) = try fixture(stage)
        let crashBase = crashRoot.appendingPathComponent("Data")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--upgrade-worker", crashRoot.path, stage]
        var environment = ProcessInfo.processInfo.environment
        environment["SAFE_CLEAN_UPGRADE_DEFAULTS"] = suiteIDs.last!
        child.environment = environment
        try child.run(); child.waitUntilExit()
        try expect(child.terminationStatus == 79, "upgrade subprocess exited at requested checkpoint")
        try expect(rejected { try CompatibilityGuard.check(crashBase) }, "interrupted migration blocks ordinary stores")
        let pending = try JSONDecoder().decode(UpgradePending.self, from: Data(contentsOf: crashBase.appendingPathComponent("UpgradePending.json")))
        let result = try UpgradeCoordinator(base: crashBase, preferences: prefs).prepare()
        try expect(result.resumed && result.backup?.lastPathComponent == pending.backupID.uuidString, "resume reuses verified backup")
        let backedPreferences = try JSONDecoder().decode([String].self, from: Data(contentsOf: result.backup!.appendingPathComponent("Preferences.json")))
        try expect(backedPreferences == ["Library/Logs"], "subprocess backup retains exported legacy preferences")
        try CompatibilityGuard.check(crashBase)
        let backups = try fm.contentsOfDirectory(atPath: crashBase.appendingPathComponent("Backups").path)
        try expect(backups.count == 1, "resume does not make duplicate backup")
    }
    let (failureRoot, failurePrefs, _) = try fixture("backup-failure")
    let failureBase = failureRoot.appendingPathComponent("Data")
    try Data("not a directory".utf8).write(to: failureBase.appendingPathComponent("Backups"))
    try expect(rejected { _ = try UpgradeCoordinator(base: failureBase, preferences: failurePrefs).prepare() }, "backup write failure stops migration")
    try expect(tryValue { try DatabaseUpgrade.inspect(failureBase.appendingPathComponent("Operations/operations.sqlite3")) } == 0, "backup failure leaves source schema unchanged")
    if geteuid() != 0 {
        let (permissionRoot, permissionPrefs, _) = try fixture("permission-failure")
        let permissionBase = permissionRoot.appendingPathComponent("Data")
        let backups = permissionBase.appendingPathComponent("Backups")
        try fm.createDirectory(at: backups, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path) }
        try expect(rejected { _ = try UpgradeCoordinator(base: permissionBase, preferences: permissionPrefs).prepare() }, "insufficient permission blocks backup")
        let mode = try fm.attributesOfItem(atPath: backups.path)[.posixPermissions] as? NSNumber
        try expect(mode?.intValue == 0o500, "upgrade does not loosen owner permissions")
        try expect(tryValue { try DatabaseUpgrade.inspect(permissionBase.appendingPathComponent("Operations/operations.sqlite3")) } == 0, "permission failure leaves source schema unchanged")
    }
    let (spaceRoot, spacePrefs, _) = try fixture("space-failure")
    let spaceBase = spaceRoot.appendingPathComponent("Data")
    let spaceCoordinator = UpgradeCoordinator(base: spaceBase, preferences: spacePrefs,
        checkpoint: { _ in throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)) })
    try expect(rejected { _ = try spaceCoordinator.prepare() }, "injected ENOSPC stops before schema migration")
    try expect(tryValue { try DatabaseUpgrade.inspect(spaceBase.appendingPathComponent("Operations/operations.sqlite3")) } == 0, "ENOSPC preserves old schema")
    _ = try UpgradeCoordinator(base: spaceBase, preferences: spacePrefs).prepare()

    let (tamperedRoot, tamperedPrefs, _) = try fixture("tampered-backup")
    let tamperedBase = tamperedRoot.appendingPathComponent("Data")
    let interrupted = UpgradeCoordinator(base: tamperedBase, preferences: tamperedPrefs,
        checkpoint: { _ in throw UpgradeError.interrupted })
    try expect(rejected { _ = try interrupted.prepare() }, "fixture upgrade interrupted before mutation")
    let pending = try JSONDecoder().decode(UpgradePending.self, from: Data(contentsOf: tamperedBase.appendingPathComponent("UpgradePending.json")))
    try Data("tampered".utf8).write(to: tamperedBase.appendingPathComponent("Backups/" + pending.backupID.uuidString + "/Preferences.json"))
    try expect(rejected { _ = try UpgradeCoordinator(base: tamperedBase, preferences: tamperedPrefs).prepare() }, "tampered backup prevents resume")
    try expect(tryValue { try DatabaseUpgrade.inspect(tamperedBase.appendingPathComponent("Operations/operations.sqlite3")) } == 0, "backup integrity failure preserves source schema")

    let (futureRoot, futurePrefs, futureIDs) = try fixture("future")
    let futureBase = futureRoot.appendingPathComponent("Data")
    var marker = CompatibilityManifest(backupID: UUID())
    marker.minimumReader = 99; marker.lastWriterBuild = 999; marker.minimumWriterBuild = 999
    try PrivateDataFile.write(JSONEncoder().encode(marker), to: futureBase.appendingPathComponent("Compatibility.json"))
    try expect(rejected { _ = try UpgradeCoordinator(base: futureBase, preferences: futurePrefs).prepare() }, "future compatibility manifest refuses upgrade")
    let futurePlans = PlanStore(directory: futureBase.appendingPathComponent("Plans"))
    try expect(rejected { _ = try futurePlans.load(id: UUID(uuidString: futureIDs["plan"]!)!) }, "future data refuses normal reads")
    try expect(rejected { _ = try futurePlans.save(oldPlan) }, "future data refuses plan writes")
    try expect(rejected { _ = try OperationDatabase(directory: futureBase.appendingPathComponent("Operations")) }, "future data refuses database writes")
    try expect(rejected { try IgnoreStore(url: futureBase.appendingPathComponent("IgnoreRules.json")).save(IgnorePolicy()) }, "future data refuses config writes")
    let futureBatches = BatchStore(directory: futureBase.appendingPathComponent("Operations/Batches"))
    try expect(rejected {
        try futureBatches.create(BatchManifest(id: UUID(), createdAt: Date(), files: oldPlan.files.map { BatchFile(id: UUID(), source: $0) }))
    }, "future data refuses batch writes before creating directories")
    try expect(!fm.fileExists(atPath: futureBatches.directory.path), "future gate leaves batch directory absent")
    try expect(tryValue { try DatabaseUpgrade.inspect(futureBase.appendingPathComponent("Operations/operations.sqlite3")) } == 0, "future rejection leaves source schema unchanged")
    var corruptMarker = marker
    corruptMarker.minimumReader = 1; corruptMarker.minimumWriterBuild = 4; corruptMarker.lastWriterBuild = 4
    try PrivateDataFile.write(Data("broken".utf8), to: futureBase.appendingPathComponent("Compatibility.json"))
    try expect(rejected { _ = try UpgradeCoordinator(base: futureBase, preferences: futurePrefs).prepare() }, "damaged marker not reset")
    try PrivateDataFile.write(JSONEncoder().encode(corruptMarker), to: futureBase.appendingPathComponent("Compatibility.json"))
    let futureDB = try DatabaseUpgrade.open(futureBase.appendingPathComponent("Operations/operations.sqlite3"), readonly: false)
    sqlite3_exec(futureDB, "PRAGMA user_version=99", nil, nil, nil); sqlite3_close(futureDB)
    try expect(rejected { _ = try OperationDatabase(directory: futureBase.appendingPathComponent("Operations")) }, "future database schema refuses normal opener")
    let freshSuite = "com.safeclean.upgrade-test." + UUID().uuidString
    suiteIDs.append(freshSuite)
    let freshBase = home.appendingPathComponent("upgrade-new-user/Data")
    let freshCoordinator = UpgradeCoordinator(base: freshBase, preferences: ScanPreferences(defaults: UserDefaults(suiteName: freshSuite)!))
    _ = try freshCoordinator.prepare()
    let emptyRecords = try OperationDatabase(directory: freshBase.appendingPathComponent("Operations")).read()
    try expect(emptyRecords.isEmpty && tryValue { try DatabaseUpgrade.inspect(freshBase.appendingPathComponent("Operations/operations.sqlite3")) } == 1, "new user receives versioned empty store")
    try expect(tryValue { try freshCoordinator.prepare().backup } == nil, "new user repeat startup is idempotent")
    for (key, build, reader) in [("V030", 4, 1), ("V041", 6, 2), ("V050", 7, 3), ("V060", 8, 3)] {
        guard let writer = ProcessInfo.processInfo.environment["SAFE_CLEAN_" + key + "_WRITER"] else { throw UpgradeError.corrupt }
        for stage in ["normal", "backed-up", "database-migrated", "before-manifest"] {
            let (oldRoot, oldPrefs, oldIDs) = try fixture(key + "-" + stage, writerOverride: writer)
            let oldBase = oldRoot.appendingPathComponent("Data")
            let oldMarker = try CompatibilityGuard.manifest(at: oldBase)!
            try expect(oldMarker.lastWriterBuild == build && oldMarker.minimumReader == reader, key + " writer marker")
            let planURL = oldBase.appendingPathComponent("Plans/" + oldIDs["plan"]! + ".json")
            let before = try Data(contentsOf: planURL)
            if stage != "normal" {
                let child = Process()
                child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                child.arguments = ["--upgrade-worker", oldRoot.path, stage]
                var environment = ProcessInfo.processInfo.environment
                environment["SAFE_CLEAN_UPGRADE_DEFAULTS"] = suiteIDs.last!
                child.environment = environment
                try child.run(); child.waitUntilExit()
                try expect(child.terminationStatus == 79, key + " upgrade interruption at " + stage)
            }
            let result = try UpgradeCoordinator(base: oldBase, preferences: oldPrefs).prepare()
            try expect(result.backup != nil && result.resumed == (stage != "normal"), key + " backup and resume")
            let after = try Data(contentsOf: planURL)
            try expect(before == after && oldPrefs.excludedAreas == ["Library/Logs"], key + " plan bytes and exclusions preserved")
            let policy = try IgnoreStore(url: oldBase.appendingPathComponent("IgnoreRules.json")).load()
            try expect(policy.applicationIDs == ["com.fixture.protected"], key + " ignores preserved")
            let journal = OperationStore(directory: oldBase.appendingPathComponent("Operations"))
            let record = try journal.load(UUID(uuidString: oldIDs["operation"]!)!)
            let executor = CleaningExecutor(store: journal, service: TestTrash(directory: oldRoot.appendingPathComponent("FixtureTrash")),
                allowedRoots: [oldRoot.appendingPathComponent("Library/Caches")], trashRoot: oldRoot.appendingPathComponent("FixtureTrash"))
            _ = try executor.restore(record.id)
            let restored = try Data(contentsOf: URL(fileURLWithPath: record.source.path))
            try expect(restored == Data("legacy restorable.data".utf8), key + " moved file restores exactly after upgrade")
            let newMarker = try CompatibilityGuard.manifest(at: oldBase)!
            try expect(newMarker.minimumWriterBuild == AppDataVersion.build &&
                       newMarker.applicationVersion == AppDataVersion.application, key + " adopted by current writer")
            try expect(rejected { try CompatibilityGuard.validate(newMarker, reader: reader, build: build) }, key + " guard refuses downgraded writer")
            if build >= 6 {
                let batches = BatchStore(directory: journal.directory.appendingPathComponent("Batches"))
                let saved = try batches.load(batches.identifiers().first!)
                try expect(saved.counts.moved == 1 && saved.manifest.formatVersion == 1, key + " cleanup batch preserved")
                _ = try executor.restore(saved.manifest.files[0].id)
            }
        }
    }
    var adopted = CompatibilityManifest(backupID: UUID())
    adopted.lastWriterBuild = 7; adopted.minimumWriterBuild = 7; adopted.applicationVersion = "0.5.0"
    try PrivateDataFile.write(JSONEncoder().encode(adopted), to: freshBase.appendingPathComponent("Compatibility.json"))
    try fm.moveItem(at: freshBase.appendingPathComponent("Operations/operations.sqlite3"), to: freshBase.appendingPathComponent("other-db"))
    try expect(rejected { _ = try freshCoordinator.prepare() }, "missing build 7 DB must not become a new database")
    print("PASS: published 0.3, 0.4.1, 0.5.0 and 0.6.0 writers, three upgrade interruption windows, unchanged plans/preferences/ignores, exact restoration, downgrade guard")
    print("PASS: published 0.2 fixtures, live WAL backup, plan/history/ignore continuity, actual restore, upgrade crash resume, permissions/write failure, ENOSPC, new user and future-version guards")
}

private func tryValue<T>(_ body: () throws -> T) -> T { try! body() }
