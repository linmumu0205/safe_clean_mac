import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw NSError(domain: message, code: 1) }
}

func rejected(_ operation: () throws -> Void) -> Bool {
    do { try operation(); return false } catch { return true }
}

struct TestTrash: TrashService {
    let directory: URL
    func trash(_ source: URL) throws -> URL {
        let destination = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(at: source, to: destination)
        return destination
    }
}


@main
struct CoreTests {
    static func main() async throws {
        setbuf(stdout, nil)
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--restore-crash-worker" {
            try restoreCrashWorker(root: URL(fileURLWithPath: CommandLine.arguments[2]), stage: CommandLine.arguments[3])
            return
        }
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--batch-crash-worker" {
            try batchCrashWorker(root: URL(fileURLWithPath: CommandLine.arguments[2]), stage: CommandLine.arguments[3])
            return
        }
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--upgrade-worker" {
            try upgradeCrashWorker(root: URL(fileURLWithPath: CommandLine.arguments[2]), stage: CommandLine.arguments[3])
            return
        }
        if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--crash-worker" {
            try crashWorker(root: URL(fileURLWithPath: CommandLine.arguments[2]), stage: CommandLine.arguments[3])
            return
        }
        if let path = ProcessInfo.processInfo.environment["SAFE_CLEAN_INFO_PLIST"] {
            let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: URL(fileURLWithPath: path)), format: nil) as! [String: Any]
            try expect(info["CFBundleShortVersionString"] as? String == AppDataVersion.application &&
                       info["CFBundleVersion"] as? String == String(AppDataVersion.build), "runtime and package versions agree")
        }
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        var completed = false
        defer {
            if completed { try? fm.removeItem(at: home) }
            else { print("Failed test fixtures and operation journals retained at: \(home.path)") }
        }
        let cache = home.appendingPathComponent("Library/Caches")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        let file = cache.appendingPathComponent("old <file>.txt")
        try Data("old".utf8).write(to: file)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: file.path)
        let recent = cache.appendingPathComponent("recent")
        try Data("new".utf8).write(to: recent)
        let outside = home.appendingPathComponent("personal")
        try Data("private".utf8).write(to: outside)
        let link = cache.appendingPathComponent("shortcut")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)

        let areas = Scanner.areas(home: home)
        try expect(areas.count == 1, "only existing allowlisted areas")
        let preferencesID = "com.linmumu0205.safecleanmac.test." + UUID().uuidString
        let isolatedDefaults = UserDefaults(suiteName: preferencesID)!
        defer { isolatedDefaults.removePersistentDomain(forName: preferencesID) }
        let preferences = ScanPreferences(defaults: isolatedDefaults)
        try expect(preferences.includes(areas[0]), "scan areas included by default")
        preferences.excludedAreas = [areas[0].id]
        let reopenedPreferences = ScanPreferences(defaults: UserDefaults(suiteName: preferencesID)!)
        try expect(!reopenedPreferences.includes(areas[0]), "excluded area preferences reload")
        reopenedPreferences.excludedAreas = []
        try expect(preferences.includes(areas[0]), "excluded area can be included again")
        let result = Scanner.scan(area: areas[0], cutoff: Date().addingTimeInterval(-86400)) { _ in }
        try expect(result.examined == 2 && result.eligible == 1, "age and symlink filtering")
        try expect(result.bytes == 3 && !result.incomplete, "candidate accounting")
        try expect(result.candidates.count == 1, "snapshot captured")
        var remaining = result
        remaining.removeCandidates(paths: ["not-a-candidate"])
        try expect(remaining.bytes == result.bytes && remaining.eligible == result.eligible,
                   "unrelated result paths leave counters unchanged")
        remaining.removeCandidates(paths: Set(result.candidates.map { $0.path }))
        try expect(remaining.candidates.isEmpty && remaining.bytes == 0 && remaining.eligible == 0 && remaining.examined == result.examined,
                   "successful actions update candidates and bytes without rewriting scan count")
        let snapshot = result.candidates[0]
        try snapshot.revalidate()
        let encoded = try JSONEncoder().encode(snapshot)
        try JSONDecoder().decode(FileSnapshot.self, from: encoded).revalidate()
        let store = PlanStore(directory: home.appendingPathComponent("Plans"))
        let plan = CleaningPlan(days: 30, results: [result])
        try expect(CleaningPlan(days: 30, results: [], interrupted: true).partial,
                   "interrupted between areas remains partial")
        let saved = try store.save(plan)
        let loaded = try store.load(id: plan.id)
        try expect(loaded.files.count == 1 && loaded.verify().valid == 1, "plan round trip")
        let recentPlans = try store.recent()
        try expect(recentPlans.count == 1 && recentPlans[0].id == plan.id, "history reload")
        let summaries = try store.summaries()
        try expect(summaries.count == 1 && summaries[0].id == plan.id, "plan metadata listing")
        let loadedReview = loaded.review(allowedAreas: areas)
        try expect(loadedReview.areas.count == 1 && loadedReview.areas[0].candidates.count == 1,
                   "saved plan rebuilds verified areas")
        let excludedReview = loaded.review(allowedAreas: [])
        try expect(excludedReview.areas.isEmpty && excludedReview.skipped == 1,
                   "saved plan cannot bypass current scan scope")
        var freshArea = AreaResult(id: areas[0].id, path: cache.path)
        freshArea.candidates = [try FileSnapshot.capture(url: recent, root: cache)]
        let freshPlan = CleaningPlan(days: 30, results: [freshArea])
        let freshReview = freshPlan.review(allowedAreas: areas)
        try expect(freshReview.areas.isEmpty && freshReview.skipped == 1,
                   "saved plan rechecks age eligibility")
        try expect(rejected { _ = try store.save(plan) }, "existing plan cannot be overwritten")
        let permissions = try fm.attributesOfItem(atPath: saved.path)[.posixPermissions] as? NSNumber
        try expect(permissions?.intValue == 0o600, "private plan permissions")
        try expect(rejected { _ = try FileSnapshot.capture(url: outside, root: cache) }, "outside rejected")
        try expect(rejected { _ = try FileSnapshot.capture(url: link, root: cache) }, "link rejected")
        try Data("changed".utf8).write(to: file)
        try expect(rejected { try snapshot.revalidate() }, "modified file rejected")
        try expect(loaded.verify().valid == 0 && loaded.verify().rejected.count == 1,
                   "saved plan detects changes")
        let changedReview = loaded.review(allowedAreas: areas)
        try expect(changedReview.areas.isEmpty && changedReview.skipped == 1,
                   "changed files not restored to actionable plan")
        let replacementSnapshot = try FileSnapshot.capture(url: file, root: cache)
        try fm.removeItem(at: file)
        try Data("changed".utf8).write(to: file)
        try expect(rejected { try replacementSnapshot.revalidate() }, "replacement rejected")
        let fresh = try FileSnapshot.capture(url: file, root: cache)
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: outside)
        try expect(rejected { try fresh.revalidate() }, "symlink replacement rejected")

        let redirectedHome = home.appendingPathComponent("redirected")
        try fm.createDirectory(at: redirectedHome.appendingPathComponent("Library"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: redirectedHome.appendingPathComponent("Library/Caches"), withDestinationURL: cache)
        try expect(Scanner.areas(home: redirectedHome).isEmpty, "redirected root rejected")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return Scanner.scan(area: areas[0], cutoff: Date()) { _ in }
        }
        let cancelled = await task.value
        try expect(cancelled.incomplete, "cancel reports partial results")
        let longArea = home.appendingPathComponent("Library/Logs")
        try fm.createDirectory(at: longArea, withIntermediateDirectories: true)
        for index in 0..<1200 {
            try Data("fixture".utf8).write(to: longArea.appendingPathComponent("file-\(index)"))
        }
        final class ProgressCheck: @unchecked Sendable {
            let lock = NSLock()
            var sawCandidates = false
            func record(_ result: AreaResult) {
                lock.lock(); defer { lock.unlock() }
                sawCandidates = sawCandidates || !result.candidates.isEmpty
            }
            func leaked() -> Bool {
                lock.lock(); defer { lock.unlock() }
                return sawCandidates
            }
        }
        let progressCheck = ProgressCheck()
        let midScan = Task {
            Scanner.scan(area: ScanArea(id: "logs", url: longArea), cutoff: Date()) { progress in
                progressCheck.record(progress)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        let stopped = await midScan.value
        let leaked = progressCheck.leaked()
        try expect(stopped.incomplete && stopped.examined > 0 && stopped.examined < 1200,
                   "mid-scan cancellation stops before completion")
        try expect(!leaked, "progress does not copy candidate arrays")
        let full = Scanner.scan(area: ScanArea(id: "logs", url: longArea), cutoff: Date()) { _ in }
        try expect(full.candidates.count == 1200 && !full.incomplete, "final result retains all candidates")
        let explicitCancellation = ScanCancellation()
        let cancelledOnQueue = Scanner.scan(area: ScanArea(id: "logs", url: longArea), cutoff: Date(),
            cancelled: { explicitCancellation.isCancelled }) { _ in explicitCancellation.cancel() }
        try expect(cancelledOnQueue.incomplete && cancelledOnQueue.examined < 1200,
                   "explicit cancellation works without a Swift task")
        let trash = home.appendingPathComponent("TestTrash")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationStore(directory: home.appendingPathComponent("Operations"))
        var heldLease: OperationLease? = try OperationLease(directory: journal.directory)
        try expect(rejected { _ = try OperationLease(directory: journal.directory) }, "concurrent lease rejected")
        withExtendedLifetime(heldLease) {}
        heldLease = nil
        do {
            let releasedLease = try OperationLease(directory: journal.directory)
            withExtendedLifetime(releasedLease) {}
        }
        let executor = CleaningExecutor(store: journal, service: TestTrash(directory: trash),
                                       allowedRoots: [cache], trashRoot: trash)
        let disposable = cache.appendingPathComponent("execution-test")
        try Data("keep me".utf8).write(to: disposable)
        let original = try FileSnapshot.capture(url: disposable, root: cache)
        let moved = try executor.apply(original)
        try expect(moved.state == .trashed && !fm.fileExists(atPath: disposable.path), "trash execution")
        try expect(tryState(journal, moved.id) == .trashed, "durable trashed state")
        try expect(rejected { _ = try executor.apply(original) }, "repeated apply rejected")
        try Data("new occupant".utf8).write(to: disposable)
        try expect(rejected { _ = try executor.restore(moved.id) }, "restore collision rejected")
        let occupant = try Data(contentsOf: disposable)
        try expect(occupant == Data("new occupant".utf8), "collision leaves new file intact")
        try fm.removeItem(at: disposable)
        let restored = try executor.restore(moved.id)
        try expect(restored.state == .restored, "restoration complete")
        try expect(restored.restoredPath != nil, "restoration logs actual location")
        var interruptedRestore = restored
        interruptedRestore.state = .restoring
        try journal.write(interruptedRestore)
        let reconciled = try executor.reconcile(restored.id)
        try expect(reconciled.state == .restored, "completed interrupted restoration reconciled")
        var uncertain = restored
        uncertain.state = .prepared
        uncertain.trashPath = nil
        try journal.write(uncertain)
        let unresolved = try executor.reconcile(uncertain.id)
        try expect(unresolved.state == .prepared, "ambiguous operation not retried")
        try journal.write(restored)
        let restoredBytes = try Data(contentsOf: disposable)
        try expect(restoredBytes == Data("keep me".utf8), "restored exact bytes")
        try expect(rejected { _ = try executor.restore(moved.id) }, "repeated restore rejected")
        let protected = try FileSnapshot.capture(url: outside, root: home)
        try expect(rejected { _ = try executor.apply(protected) }, "executor enforces roots")
        let second = try FileSnapshot.capture(url: disposable, root: cache)
        let secondMove = try executor.apply(second)
        try Data("tampered".utf8).write(to: URL(fileURLWithPath: secondMove.trashPath!))
        try expect(rejected { _ = try executor.restore(secondMove.id) }, "modified trash rejected")
        let blockedJournal = home.appendingPathComponent("not-a-directory")
        try Data("block".utf8).write(to: blockedJournal)
        let failureExecutor = CleaningExecutor(store: OperationStore(directory: blockedJournal),
            service: TestTrash(directory: trash), allowedRoots: [cache], trashRoot: trash)
        let mustRemain = cache.appendingPathComponent("must-remain")
        try Data("unchanged".utf8).write(to: mustRemain)
        let mustRemainSnapshot = try FileSnapshot.capture(url: mustRemain, root: cache)
        do {
            let busyLease = try OperationLease(directory: journal.directory)
            try expect(rejected { _ = try executor.apply(mustRemainSnapshot) }, "busy journal blocks mutation")
            try mustRemainSnapshot.revalidate()
            withExtendedLifetime(busyLease) {}
        }
        try expect(rejected { _ = try failureExecutor.apply(mustRemainSnapshot) }, "journal failure blocks move")
        try mustRemainSnapshot.revalidate()
        let pinnedFile = cache.appendingPathComponent("pinned-file")
        let pinnedRenamed = cache.appendingPathComponent("pinned-renamed")
        let pinnedDestination = trash.appendingPathComponent("pinned-destination")
        try Data("selected identity".utf8).write(to: pinnedFile)
        let pinnedSnapshot = try FileSnapshot.capture(url: pinnedFile, root: cache)
        let pinnedReference = try pinnedSnapshot.operationReference()
        try fm.moveItem(at: pinnedFile, to: pinnedRenamed)
        try Data("new occupant".utf8).write(to: pinnedFile)
        try pinnedReference.move(to: pinnedDestination.path)
        let pinnedOriginalBytes = try Data(contentsOf: pinnedDestination)
        let pinnedReplacementBytes = try Data(contentsOf: pinnedFile)
        try expect(pinnedOriginalBytes == Data("selected identity".utf8), "native move follows pinned identity")
        try expect(pinnedReplacementBytes == Data("new occupant".utf8), "native move leaves replacement untouched")
        try expect(rejected { _ = try pinnedSnapshot.operationReference() }, "replaced path cannot create old identity reference")
        let restoreParent = cache.appendingPathComponent("restore-parent")
        let renamedParent = cache.appendingPathComponent("restore-parent-renamed")
        try fm.createDirectory(at: restoreParent, withIntermediateDirectories: true)
        let targetPath = restoreParent.appendingPathComponent("restored")
        let target = SCMRestoreTarget(path: targetPath.path)!
        let beforeRestoreSnapshot = try FileSnapshot.capture(url: pinnedDestination, root: trash)
        let beforeRestoreReference = try beforeRestoreSnapshot.operationReference()
        try fm.moveItem(at: restoreParent, to: renamedParent)
        try fm.createDirectory(at: restoreParent, withIntermediateDirectories: true)
        try beforeRestoreReference.move(toTarget: target)
        let pinnedRestoreBytes = try Data(contentsOf: renamedParent.appendingPathComponent("restored"))
        try expect(pinnedRestoreBytes == Data("selected identity".utf8), "restore follows open directory identity")
        try expect(!fm.fileExists(atPath: targetPath.path), "replacement parent does not receive restored data")
        try expect(target.actualPath?.hasSuffix("restore-parent-renamed/restored") == true,
                   "actual restoration location recorded")
        let interruptedFile = cache.appendingPathComponent("crash-window")
        try Data("recoverable".utf8).write(to: interruptedFile)
        let crashSource = try FileSnapshot.capture(url: interruptedFile, root: cache)
        var crashRecord = FileOperation(id: UUID(), createdAt: Date(), source: crashSource, state: .prepared)
        try journal.write(crashRecord)
        let crashDestination = try TestTrash(directory: trash).trash(interruptedFile)
        let recoveredMove = try executor.reconcile(crashRecord.id)
        try expect(recoveredMove.state == .trashed && recoveredMove.trashPath == crashDestination.path,
                   "recover move before destination was journaled")
        var beforeRestore = recoveredMove
        beforeRestore.state = .restoring
        try journal.write(beforeRestore)
        let recoveredBeforeRestore = try executor.reconcile(beforeRestore.id)
        try expect(recoveredBeforeRestore.state == .trashed, "recover intent before restore mutation")
        _ = try executor.restore(crashRecord.id)
        let crashBytes = try Data(contentsOf: interruptedFile)
        try expect(crashBytes == Data("recoverable".utf8), "interrupted move restoration bytes")

        let anotherSource = try FileSnapshot.capture(url: interruptedFile, root: cache)
        crashRecord = FileOperation(id: UUID(), createdAt: Date(), source: anotherSource, state: .prepared)
        let anotherDestination = try TestTrash(directory: trash).trash(interruptedFile)
        crashRecord.trashPath = anotherDestination.path
        try journal.write(crashRecord)
        let recordedDestination = try executor.reconcile(crashRecord.id)
        try expect(recordedDestination.state == .trashed, "recover journaled destination before final commit")
        _ = try executor.restore(crashRecord.id)

        let ambiguousSource = try FileSnapshot.capture(url: interruptedFile, root: cache)
        let ambiguous = FileOperation(id: UUID(), createdAt: Date(), source: ambiguousSource, state: .prepared)
        let ambiguousDestination = try TestTrash(directory: trash).trash(interruptedFile)
        let duplicateLink = trash.appendingPathComponent("ambiguous-hard-link")
        try fm.linkItem(at: ambiguousDestination, to: duplicateLink)
        try journal.write(ambiguous)
        let unresolvedMove = try executor.reconcile(ambiguous.id)
        try expect(unresolvedMove.state == .prepared, "multiple identity matches remain blocked")
        try fm.removeItem(at: duplicateLink)
        _ = try executor.reconcile(ambiguous.id)
        _ = try executor.restore(ambiguous.id)

        let missingSource = try FileSnapshot.capture(url: interruptedFile, root: cache)
        let missingRecord = FileOperation(id: UUID(), createdAt: Date(), source: missingSource, state: .prepared)
        try fm.removeItem(at: interruptedFile)
        try journal.write(missingRecord)
        let missingResult = try executor.reconcile(missingRecord.id)
        try expect(missingResult.state == .prepared, "missing source without trash evidence remains blocked")
        let legacyDir = home.appendingPathComponent("LegacyOperations")
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        let legacyPath = legacyDir.appendingPathComponent(restored.id.uuidString + ".json")
        let legacyBytes = try JSONEncoder().encode(restored)
        try legacyBytes.write(to: legacyPath)
        let legacyStore = OperationStore(directory: legacyDir)
        try expect(tryState(legacyStore, restored.id) == .restored, "legacy JSON readable")
        var updatedLegacy = restored
        updatedLegacy.message = "updated in SQLite"
        try legacyStore.write(updatedLegacy)
        let combined = try legacyStore.recent()
        try expect(combined.count == 1 && combined[0].message == updatedLegacy.message,
                   "SQLite supersedes legacy record without duplicate history")
        let preservedLegacy = try Data(contentsOf: legacyPath)
        try expect(preservedLegacy == legacyBytes, "legacy JSON preserved")
        let dbPermissions = try fm.attributesOfItem(atPath: legacyDir.appendingPathComponent("operations.sqlite3").path)
        try expect((dbPermissions[.posixPermissions] as? NSNumber)?.intValue == 0o600,
                   "private SQLite permissions")
        let corruptDir = home.appendingPathComponent("CorruptDB")
        try fm.createDirectory(at: corruptDir, withIntermediateDirectories: true)
        try Data("not a database".utf8).write(to: corruptDir.appendingPathComponent("operations.sqlite3"))
        let corruptExecutor = CleaningExecutor(store: OperationStore(directory: corruptDir),
            service: TestTrash(directory: trash), allowedRoots: [cache], trashRoot: trash)
        try expect(rejected { _ = try corruptExecutor.apply(mustRemainSnapshot) }, "corrupt DB prevents moving")
        try mustRemainSnapshot.revalidate()
        if CommandLine.arguments.contains("--system-trash") {
            let nativeExecutor = CleaningExecutor(store: journal, service: SystemTrash(),
                allowedRoots: [cache], trashRoot: fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
            let nativeOperation = try nativeExecutor.apply(mustRemainSnapshot)
            try expect(!fm.fileExists(atPath: mustRemain.path), "native trash moved fixture")
            _ = try nativeExecutor.restore(nativeOperation.id)
            let bytes = try Data(contentsOf: mustRemain)
            try expect(bytes == Data("unchanged".utf8), "native trash restored fixture bytes")
            print("PASS: native system Trash round trip (temporary fixture only)")
            let selectedNative = cache.appendingPathComponent("native-pinned-file")
            let renamedNative = cache.appendingPathComponent("native-pinned-renamed")
            try Data("selected native".utf8).write(to: selectedNative)
            let nativeSnapshot = try FileSnapshot.capture(url: selectedNative, root: cache)
            let reference = try nativeSnapshot.operationReference()
            try fm.moveItem(at: selectedNative, to: renamedNative)
            try Data("native replacement".utf8).write(to: selectedNative)
            let actualTrashPath = try reference.trash()
            let nativeReplacement = try Data(contentsOf: selectedNative)
            let nativeSelected = try Data(contentsOf: URL(fileURLWithPath: actualTrashPath))
            try expect(nativeReplacement == Data("native replacement".utf8), "native Trash leaves replacement untouched")
            try expect(nativeSelected == Data("selected native".utf8), "native Trash follows pinned identity")
            let returnSnapshot = try FileSnapshot.capture(url: URL(fileURLWithPath: actualTrashPath),
                root: fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
            try returnSnapshot.operationReference().move(to: renamedNative.path)
            print("PASS: native reference Trash after same-path replacement, fixture returned")
        }
        try runPolicyTests(home: home)
        try await runCoverageQueryTests(home: home)
        try runBatchTests(home: home)
        try runReviewTests(home: home)
        try runUpgradeTests(home: home)
        try runCrashTests(home: home)
        print("PASS: discovery, filtering, snapshots, mutations, cancellation, plan persistence, history, permissions")
        print("PASS: journal, trash/restore, duplicates, collision, authority, modified trash, write failure")
        print("PASS: interrupted move/restore recovery, identity ambiguity, missing evidence")
        print("PASS: SQLite persistence, legacy compatibility, private database, corrupt database rejection")
        print("PASS: Objective-C reference bridge identity matching and path replacement")
        completed = true
    }
}

func tryState(_ store: OperationStore, _ id: UUID) -> OperationState? {
    try? store.load(id).state
}
