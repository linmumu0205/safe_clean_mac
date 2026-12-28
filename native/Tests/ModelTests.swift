import Foundation

@main
struct ModelTests {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--windows") {
            try await runWorkspaceTests()
            return
        }
        if CommandLine.arguments.contains("--query-perf") {
            try await runQueryCoordinationBenchmark()
            return
        }
        let model = ScanModel()
        precondition(model.previewOnly, "Model tests must not enable real file operations")
        let home = URL(fileURLWithPath: "/UI-Preview")
        let owner = AppIdentity(id: "com.fixture.editor", name: "Fixture", appPath: nil)
        model.catalog = [owner.id: owner]
        model.excludedAreas = []
        var area = AreaResult(id: "Library/Caches", path: "/UI-Preview/Library/Caches")
        area.candidates = ["com.fixture.editor/cache/a", "unknown/b"].map {
            FileSnapshot(path: area.path + "/" + $0, root: area.path, device: 0, inode: 0, size: 10,
                         modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
        }
        area.eligible = 2; area.bytes = 20
        model.rawResults = [area]; model.results = [area]
        model.candidateIndex = CandidateIndex.build(results: [area], home: home, catalog: model.catalog)
        model.selectedPaths = Set(area.candidates.map(\.path))
        precondition(model.activePaths.count == 2 && model.selectedBytes == 20 && model.selectedFiles.count == 2,
                     "Revision-built path/snapshot cache drives selection without per-query reconstruction")
        let frozen = model.freeze()
        precondition(model.currentReview(frozen))
        model.selectedPaths = []
        model.selectedPaths = Set(area.candidates.map(\.path))
        precondition(!model.currentReview(frozen), "Reselection must invalidate an earlier review")
        model.ignoreApplication(owner)
        precondition(model.results[0].eligible == 1 && model.selectedPaths == [area.candidates[1].path])
        precondition(model.candidateIndex.groups.count == 1 && model.bytes == 10)
        let previousGroup = CandidateIndex.build(results: [area], home: home, catalog: model.catalog).groups.first { $0.id == "application:" + owner.id }!
        precondition(model.title(for: previousGroup) == owner.name, "An ignored group keeps its known title")
        model.changeIgnore { $0.applicationIDs.remove(owner.id) }
        precondition(model.bytes == 20 && model.selectedPaths == [area.candidates[1].path], "Unignore must not select files")
        model.policyError = IgnoreError.corrupt.localizedDescription
        model.ignoreApplication(owner)
        precondition(model.ignorePolicy.applicationIDs.isEmpty, "Error state prevents policy changes")
        precondition(!model.currentReview(model.freeze()))
        precondition(!model.planBusy && model.actionReport == nil, "Preview never runs file operations")
        model.policyError = ""
        model.selectedPaths = Set(area.candidates.map(\.path))
        model.failUpgrade(UpgradeError.incompatible.localizedDescription)
        precondition(model.storageBlocked && model.selectedPaths.isEmpty)
        model.ignoreApplication(owner)
        precondition(model.ignorePolicy.applicationIDs.isEmpty, "Upgrade failure prevents config mutations")
        precondition(!model.currentReview(model.freeze()))
        precondition(!model.planBusy && model.actionReport == nil)
        print("PASS: isolated model selection pruning, count updates, unignore, corruption guard and no mutation")
        try await runQueryModelTests()
        await runPaginationTests()
        await runReviewSessionTests()
        await runQueryErrorTests()
        await runLifetimeTests()
    }
}

@MainActor private func runPaginationTests() async {
    let query = FileQueryModel(debounce: {})
    let files = (0..<125).map { i in
        FileSnapshot(path: "/pagination/\(i)", root: "/pagination", device: 0, inode: UInt64(i), size: Int64(i),
                     modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
    }
    let revision = UUID()
    query.submit(files: files, allowed: Set(files.map(\.path)), revision: revision, text: "", sort: .size)
    await query.completion!.value
    precondition(query.pageCount == 3 && query.visible.count == 50 && query.firstRow == 1 && query.lastRow == 50)
    let chosen = query.selectingPage(["/outside/selected"], included: true)
    query.updateSelection(chosen)
    precondition(chosen.count == 51 && query.pageSelectedCount == 50 && query.selectedCount == 50)
    query.setPage(3)
    precondition(query.visible.count == 25 && query.firstRow == 101 && query.lastRow == 125 && query.pageSelectedCount == 0)
    let all = query.selectingMatches(chosen)
    precondition(all.count == 126 && all.contains("/outside/selected"))
    precondition(query.selectingMatches(all, included: false) == ["/outside/selected"])
    let cleared = query.selectingPage(all, included: false)
    precondition(cleared.count == 101 && cleared.contains("/outside/selected"))
    query.setPageSize(100)
    precondition(query.page == 1 && query.visible.count == 100 && query.pageCount == 2)
    query.setPage(999)
    precondition(query.page == 2 && query.visible.count == 25)
    query.submit(files: files, allowed: Set(files.map(\.path)), revision: revision, text: "no-match", sort: .name)
    precondition(query.selectingMatches(chosen) == chosen, "Updating results cannot change selection")
    await query.completion!.value
    precondition(query.page == 1 && query.pageCount == 1 && query.firstRow == 0 && query.lastRow == 0 && query.matchingBytes == 0)
    print("PASS: pagination, page sizes, last/empty page, scoped bulk selection, outside-selection preservation and update guard")
}

@MainActor private func runReviewSessionTests() async {
    let model = ScanModel()
    model.excludedAreas = []
    let home = URL(fileURLWithPath: "/UI-Preview")
    let root = home.path + "/Library/Caches"
    let files = (0..<102).map { i -> FileSnapshot in
        let folder = i % 2 == 0 ? "a/emoticon_desc" : "b/emoticon_desc"
        let name = i < 100 ? "file-\(i)" : "image-\(i).jpg"
        return FileSnapshot(path: root + "/" + folder + "/" + name, root: root,
            device: 1, inode: UInt64(i + 1), size: Int64(102 - i),
            modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
    }
    let row = AreaResult(id: "Library/Caches", path: root, candidates: files)
    model.candidateIndex = CandidateIndex.build(results: [row], home: home, catalog: [:])
    let list = FileQueryModel(debounce: {})
    let revision = model.policyRevision
    list.submit(files: files, allowed: model.activePaths, revision: revision, text: "", sort: .size)
    await list.completion?.value
    precondition(list.isCurrent("", sort: .size, policy: revision))
    precondition(!list.isCurrent("changed", sort: .size, policy: revision))
    precondition(list.directories.count == 2 && list.directories[0].files.count == 25)
    precondition(list.visible.allSatisfy { model.candidateIndex.riskFor($0) == .unknown })
    let page = list.selectingPage([], included: true)
    list.updateSelection(page)
    precondition(page.count == 50 && list.pageSelectedCount == 50)
    let cleared = list.selectingPage(page, included: false)
    precondition(cleared.isEmpty && list.undo(cleared) == page)
    let folder = list.directories[0]
    let partial = list.selecting(folder.files, in: [], included: true)
    let full = list.selectingMatches(partial, directory: folder.id)
    precondition(partial.count == 25 && full.count == 51 && full.contains(files[100].path))
    precondition(list.undo(full) == partial)
    let single = list.toggle(files[9], in: [], included: true, extend: false, ordered: list.visible)
    let range = list.toggle(files[3], in: single, included: true, extend: true, ordered: list.visible)
    precondition(range == Set(files[3...9].map(\.path)))
    list.setPage(2)
    let next = list.toggle(files[55], in: range, included: true, extend: true, ordered: list.visible)
    precondition(next.count == 8 && list.canUndo(next))
    list.submit(files: files, allowed: model.activePaths, revision: UUID(), text: "b/emoticon", sort: .name)
    await list.completion?.value
    precondition(!list.canUndo(next) && list.directories.count == 1 && list.rows.count == 51)
    precondition(list.selectingMatches([], directory: folder.id).isEmpty)
    model.selectedPaths = model.activePaths
    let review = ReviewSession(model.freeze())
    review.inspect(model)
    await review.task?.value
    precondition(review.scope?.review.files.count == 100 && review.notes.count == 1 && review.checked == nil)
    let groups = review.plan!.summary.groups.filter { $0.id.risk == .personal }
    precondition(groups.count == 2)
    let key = groups[0].id
    review.setGrant(key, included: true, model: model)
    precondition(review.notes.isEmpty && review.busy && review.checked == nil)
    await review.task?.value
    precondition(review.scope?.review.files.count == 101 && review.scope!.review.files.contains(groups[0].files[0]))
    precondition(!review.scope!.review.files.contains(groups[1].files[0]))
    review.setGrant(key, included: false, model: model)
    review.setGrant(key, included: true, model: model)
    review.setGrant(key, included: false, model: model)
    await review.task?.value
    precondition(review.scope?.review.files.count == 100 && review.grants.isEmpty)
    review.simulateBlock = true
    review.inspect(model)
    await review.task?.value
    precondition(review.issue.contains("阻断") && review.notes.isEmpty && review.checked == nil)
    review.simulateBlock = false
    review.inspect(model)
    review.cancel()
    await review.task?.value
    precondition(!review.busy && review.notes.isEmpty && review.issue.contains("取消"))
    review.inspect(model)
    model.selectedPaths = [files.last!.path]
    await review.task?.value
    precondition(review.notes.isEmpty && !model.currentReview(review.source))
    let onlyPersonal = ReviewSession(model.freeze())
    onlyPersonal.inspect(model)
    await onlyPersonal.task?.value
    precondition(onlyPersonal.scope?.review.files.isEmpty == true && onlyPersonal.notes.isEmpty && onlyPersonal.checked == nil)
    precondition(AppAppearance.system.style == nil && AppAppearance.light.style != AppAppearance.dark.style)
    print("PASS: 50 unknown files, directory scope, Shift range, undo, policy change, individual group opt-in, auto preflight cancellation, blocking and stale callbacks")
}

@MainActor private func runLifetimeTests() async {
    let first = ScanModel(), second = ScanModel()
    let files = DebounceGate(), stopped = DebounceGate()
    first.batchActive = true; second.batchActive = true
    let fileOne = Task { await files.wait() }
    let fileTwo = Task { await files.wait() }
    first.batchTask = fileOne; second.batchTask = fileTwo
    await files.arrived(2)
    let registry = BatchWindowRegistry.shared
    registry.register(first); registry.register(second)
    precondition(registry.active.count == 2, "Quit includes every active window")
    let blocked = ScanModel()
    let file = FileSnapshot(path: "/fixture/file", root: "/fixture", device: 1, inode: 1, size: 1,
                            modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
    let review = FrozenReview(files: [file], revision: blocked.policyRevision, selection: blocked.selectionRevision,
                              ignores: blocked.ignorePolicy, excluded: blocked.excludedAreas)
    precondition(blocked.currentReview(review))
    registry.beginTermination()
    precondition(!blocked.currentReview(review), "Quit waiting forbids new batches in other windows")
    var completed = false
    let completion = Task { @MainActor in
        await registry.stopAndWait([first, second], onStopped: { Task { await stopped.wait() } })
        completed = true
    }
    await stopped.arrived(1)
    precondition(first.batchStopping && second.batchStopping, "Close/quit requests stop before waiting")
    await files.release(1)
    await fileOne.value
    precondition(second.batchStopping && !completed, "A completed first window cannot bypass the second file boundary")
    await files.release(2)
    await completion.value
    precondition(completed)
    await stopped.release(1)
    first.batchActive = false; second.batchActive = false
    first.batchTask = nil; second.batchTask = nil
    registry.endTermination()
    precondition(registry.active.isEmpty)
    print("PASS: all-window close/quit stop-and-wait coordination with deterministic file-boundary barriers")
}

@MainActor private func runQueryCoordinationBenchmark() async throws {
    for count in [10_000, 100_000] {
        let files = (0..<count).map { i in
            FileSnapshot(path: "/synthetic-only/item-\(i).data", root: "/synthetic-only", device: 0, inode: UInt64(i),
                size: Int64(i), modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
        }
        let allowed = Set(files.map(\.path)), revision = UUID()
        let model = FileQueryModel()
        model.submit(files: files, allowed: allowed, revision: revision, text: "", sort: .size)
        await model.completion!.value
        var latencies: [Double] = [], submissions: [Double] = []
        for _ in 0..<3 {
            let previous = model.queryExecutions
            let start = Date()
            for i in 0..<20 {
                model.submit(files: files, allowed: allowed, revision: revision,
                    text: i == 19 ? "item-123" : "cancelled-\(i)", sort: .size)
            }
            submissions.append(Date().timeIntervalSince(start))
            let lastInput = Date()
            await model.completion!.value
            latencies.append(Date().timeIntervalSince(lastInput))
            precondition(model.queryExecutions - previous == 1 && !model.loading && !model.rows.isEmpty,
                         "Only final debounced query executes; no stale backlog")
        }
        print("coordinator_files=\(count) burst_inputs=20 actual_queries_per_burst=1 samples=3 debounce_seconds=0.2 latest_result_median_seconds=\(latencies.sorted()[1]) main_actor_submit_20_median_seconds=\(submissions.sorted()[1]) latencies=\(latencies)")
    }
}

private actor DebounceGate {
    private var arrivals = 0
    private var pending: [Int: CheckedContinuation<Void, Never>] = [:]
    private var observers: [(Int, CheckedContinuation<Void, Never>)] = []
    func wait() async {
        arrivals += 1
        let id = arrivals
        await withCheckedContinuation { continuation in
            pending[id] = continuation
            let ready = observers.filter { $0.0 <= arrivals }
            observers.removeAll { $0.0 <= arrivals }
            ready.forEach { $0.1.resume() }
        }
    }
    func arrived(_ count: Int) async {
        if arrivals >= count { return }
        await withCheckedContinuation { observers.append((count, $0)) }
    }
    func release(_ id: Int) { pending.removeValue(forKey: id)?.resume() }
}

private actor QueryFaultGate {
    let gate: DebounceGate
    private var calls = 0
    init(_ gate: DebounceGate) { self.gate = gate }
    func wait() async throws {
        calls += 1
        let current = calls
        await gate.wait()
        if current == 1 || current == 3 { throw CocoaError(.fileReadUnknown) }
    }
}

@MainActor private func runQueryErrorTests() async {
    let gate = DebounceGate(), revision = UUID()
    let fault = QueryFaultGate(gate)
    let model = FileQueryModel(debounce: { try await fault.wait() })
    let file = FileSnapshot(path: "/synthetic-only/result", root: "/synthetic-only", device: 0, inode: 1,
        size: 1, modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
    model.submit(files: [file], allowed: [file.path], revision: revision, text: "old", sort: .size)
    let old = model.completion!
    await gate.arrived(1)
    model.submit(files: [file], allowed: [file.path], revision: revision, text: "result", sort: .size)
    let current = model.completion!
    await gate.arrived(2)
    await gate.release(1); await old.value
    precondition(model.loading && model.error.isEmpty, "Late old errors cannot overwrite current loading or error")
    await gate.release(2); await current.value
    precondition(model.rows.count == 1 && model.error.isEmpty)
    model.submit(files: [file], allowed: [file.path], revision: revision, text: "failure", sort: .size)
    let failed = model.completion!
    await gate.arrived(3); await gate.release(3); await failed.value
    precondition(!model.loading && !model.error.isEmpty && model.rows == [file],
                 "Current error retains old rows with explicit error, not a false empty result")
    model.submit(files: [file], allowed: [file.path], revision: revision, text: "result", sort: .size)
    let retry = model.completion!
    await gate.arrived(4); await gate.release(4); await retry.value
    precondition(!model.loading && model.error.isEmpty && model.rows == [file], "Explicit retry clears current failure")
    print("PASS: deterministic stale-error rejection, current error vs empty result, explicit retry")
}

@MainActor
private func runQueryModelTests() async throws {
    let gate = DebounceGate()
    let query = FileQueryModel(debounce: { await gate.wait() })
    let files = (0..<1_000).map { i in
        FileSnapshot(path: "/query-fixture/\(i)", root: "/query-fixture", device: 0, inode: UInt64(i),
                     size: Int64(i), modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
    }
    let paths = Set(files.map(\.path))
    let revision = UUID()
    query.submit(files: files, allowed: paths, revision: revision, text: "old", sort: .size)
    let old = query.completion!
    await gate.arrived(1)
    query.submit(files: files, allowed: paths, revision: revision, text: "/99", sort: .size)
    let current = query.completion!
    await gate.arrived(2)
    await gate.release(1)
    await old.value
    precondition(query.loading && query.rows.isEmpty, "Old cancelled task cannot clear new loading")
    await gate.release(2)
    await current.value
    precondition(!query.loading && query.rows.count == 11 && query.rows.allSatisfy { $0.path.contains("/99") })
    query.updateSelection([files[0].path, files[99].path])
    precondition(query.selectedCount == 1, "Hidden global selections counted independently")
    query.submit(files: files, allowed: paths, revision: revision, text: "", sort: .name)
    let closing = query.completion!
    await gate.arrived(3)
    query.cancel()
    await gate.release(3)
    await closing.value
    precondition(!query.loading && query.rows.count == 11, "Closing cancels actual work without publishing stale rows")
    print("PASS: injected debounce barriers, stale loading protection, matching selection count, close cancellation")
}
