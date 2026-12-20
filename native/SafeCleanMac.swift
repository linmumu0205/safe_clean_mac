import AppKit
import SwiftUI


@MainActor
final class ScanModel: ObservableObject {
    var previewOnly: Bool {
        #if SAFE_CLEAN_UI_PREVIEW
        return true
        #else
        return false
        #endif
    }
    @Published var results: [AreaResult] = [] {
        didSet {
            bytes = results.reduce(0) { $0 + $1.bytes }
            candidateCount = results.reduce(0) { $0 + $1.eligible }
        }
    }
    @Published private(set) var bytes: Int64 = 0
    @Published private(set) var candidateCount = 0
    @Published var running = false
    @Published var stopping = false
    @Published var current = "尚未扫描"
    @Published var days = 30
    @Published var planStatus = ""
    @Published var planBusy = false
    @Published var operations: [FileOperation] = []
    @Published var savedPlans: [PlanSummary] = []
    @Published var actionReport: ActionReport?
    @Published var batchProgress: BatchProgress?
    @Published var batchReport: BatchReport?
    @Published var restoringBatch = false
    @Published var historyError = ""
    @Published var eligibility: [UUID: RestoreEligibility] = [:]
    @Published var historyGroups: [UUID: Set<UUID>] = [:]
    private var restoreParents: [UUID: RestoreParent] = [:]
    private var historyStop: ScanCancellation?
    @Published var batchActive = false
    @Published var batchStopping = false
    @Published var batchError = ""
    @Published var batchSummaries: [BatchSummary] = []
    var batchHistoryLoaded = false
    var batchTask: Task<Void, Never>?
    private var batchCancellation: ScanCancellation?
    private var batchGeneration = UUID()
    @Published var availableAreas: [ScanArea] = []
    @Published var discovering = false
    @Published var coverage: [CoverageEntry] = []
    @Published var excludedAreas = ScanPreferences(defaults: .standard).excludedAreas
    @Published var candidateIndex = CandidateIndex(contexts: [:], groups: []) {
        didSet {
            filesByPath = candidateIndex.filesByPath
            refreshSelectedSummary()
        }
    }
    @Published var ignorePolicy = IgnorePolicy()
    @Published var policyError = ""
    @Published var policyRevision = UUID()
    @Published var selectedPaths = Set<String>() { didSet { selectionRevision = UUID(); refreshSelectedSummary() } }
    private(set) var selectionRevision = UUID()
    @Published private(set) var selectedFiles: [FileSnapshot] = []
    @Published private(set) var selectedBytes: Int64 = 0
    private var filesByPath: [String: FileSnapshot] = [:]
    @Published var storageReady = false
    @Published var upgradeError = ""
    @Published var upgradeStatus = "等待数据兼容检查"
    var storageBlocked: Bool { (!previewOnly && !storageReady) || !upgradeError.isEmpty }
    var rawResults: [AreaResult] = []
    var catalog: [String: AppIdentity] = [:]
    var scanDays = 30
    private var interrupted = false
    private var cancellation: ScanCancellation?
    private var scanGeneration = UUID()

    private func refreshSelectedSummary() {
        selectedFiles = selectedPaths.compactMap { filesByPath[$0] }.sorted { $0.path < $1.path }
        selectedBytes = selectedFiles.reduce(0) { $0 + $1.size }
    }

    func start() {
        guard !previewOnly else { return }
        guard !running, !planBusy, !storageBlocked else { return }
        results = []
        coverage = []
        rawResults = []
        selectedPaths = []
        candidateIndex = CandidateIndex(contexts: [:], groups: [])
        planStatus = ""
        scanDays = days
        interrupted = false
        running = true
        stopping = false
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        let token = ScanCancellation()
        cancellation = token
        let generation = UUID()
        scanGeneration = generation
        let exclusions = excludedAreas
        DispatchQueue.global(qos: .utility).async {
            let policy: CandidatePolicy
            do {
                try CompatibilityGuard.check(PlanStore.application.directory.deletingLastPathComponent())
                policy = CandidatePolicy(ignores: try IgnoreStore.application.load(),
                    excludedAreas: try ScanPreferences(defaults: .standard).validatedExcludedAreas(),
                    home: FileManager.default.homeDirectoryForCurrentUser, catalog: ApplicationCatalog.discover())
            } catch {
                DispatchQueue.main.async {
                    self.policyError = error.localizedDescription
                    self.running = false; self.stopping = false; self.cancellation = nil
                }
                return
            }
            let discovery = Scanner.discover(home: FileManager.default.homeDirectoryForCurrentUser,
                                             excluded: exclusions, cancelled: { token.isCancelled })
            let areas = discovery.areas
            DispatchQueue.main.async {
                guard self.scanGeneration == generation else { return }
                self.availableAreas = areas
                self.coverage = discovery.coverage
                self.catalog = policy.catalog
            }
            for area in areas where !exclusions.contains(area.id) {
                if token.isCancelled { break }
                DispatchQueue.main.async {
                    guard self.scanGeneration == generation, !self.stopping else { return }
                    self.current = area.id
                    self.setCoverage(area.id, status: .scanning)
                }
                let result = Scanner.scan(area: area, cutoff: cutoff,
                                          cancelled: { token.isCancelled }, permits: policy.permits) { snapshot in
                    DispatchQueue.main.async {
                        guard self.scanGeneration == generation, self.running, !self.stopping else { return }
                        self.receive(snapshot)
                    }
                }
                DispatchQueue.main.async {
                    guard self.scanGeneration == generation else { return }
                    self.receive(result)
                }
            }
            DispatchQueue.main.async {
                guard self.scanGeneration == generation else { return }
                self.interrupted = token.isCancelled
                for index in self.coverage.indices where [.pending, .scanning].contains(self.coverage[index].status) {
                    self.coverage[index].status = .cancelled
                }
                let limited = self.coverage.contains { [.partial, .denied, .redirected, .discoveryFailed].contains($0.status) }
                self.current = token.isCancelled ? "已停止，显示部分结果" : (limited ? "扫描结束，部分范围未覆盖" : "扫描完成")
                self.running = false
                self.stopping = false
                self.cancellation = nil
                self.rawResults = self.results
                self.refreshCandidates()
            }
        }
    }

    func stop() {
        guard running, !stopping else { return }
        stopping = true
        current = "正在停止，等待当前文件检查结束"
        cancellation?.cancel()
    }

    func discoverAreas() {
        guard !previewOnly else { return }
        guard !discovering, !storageBlocked else { return }
        discovering = true
        Task {
            availableAreas = await Task.detached {
                Scanner.areas(home: FileManager.default.homeDirectoryForCurrentUser)
            }.value
            discovering = false
        }
    }

    func setIncluded(_ included: Bool, area: ScanArea) {
        guard !previewOnly else { return }
        guard !running, !planBusy, !storageBlocked, policyError.isEmpty else { return }
        do {
            let lease = try OperationLease(directory: OperationStore.application.directory)
            defer { withExtendedLifetime(lease) {} }
            try CompatibilityGuard.check(PlanStore.application.directory.deletingLastPathComponent())
            let preferences = ScanPreferences(defaults: .standard)
            var current = try preferences.validatedExcludedAreas()
            if included { current.remove(area.id) } else { current.insert(area.id) }
            preferences.excludedAreas = current
            excludedAreas = current
            refreshCandidates()
        } catch { planStatus = "扫描范围未更改：\(error.localizedDescription)" }
    }

    nonisolated static func executor(respectExclusions: Bool = false, catalog: [String: AppIdentity] = [:]) -> CleaningExecutor<SystemTrash> {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var executor = CleaningExecutor(store: .application, service: SystemTrash(),
            allowedRoots: Scanner.areas(home: home)
                .filter { !respectExclusions || ScanPreferences(defaults: .standard).includes($0) }.map { $0.url },
            trashRoot: home.appendingPathComponent(".Trash"))
        if respectExclusions {
            executor.checkCleanupPolicy = { file in
                let policy = CandidatePolicy(ignores: try IgnoreStore.application.load(),
                    excludedAreas: try ScanPreferences(defaults: .standard).validatedExcludedAreas(), home: home, catalog: catalog)
                guard policy.permits(file) else { throw IgnoreError.ignored }
            }
        }
        return executor
    }

    func freeze() -> FrozenReview {
        FrozenReview(files: selectedFiles, revision: policyRevision, selection: selectionRevision,
                     ignores: ignorePolicy, excluded: excludedAreas)
    }

    func currentReview(_ review: FrozenReview) -> Bool {
        !planBusy && !running && !storageBlocked && policyError.isEmpty &&
        !BatchWindowRegistry.shared.terminationPending && review.revision == policyRevision &&
        review.selection == selectionRevision && review.rules == ReviewRisk.version &&
        review.ignores == ignorePolicy && review.excluded == excludedAreas && !review.files.isEmpty
    }

    nonisolated static func livePolicy(_ apps: [String: AppIdentity]) throws -> CandidatePolicy {
        try CandidatePolicy(ignores: IgnoreStore.application.load(),
            excludedAreas: ScanPreferences(defaults: .standard).validatedExcludedAreas(),
            home: FileManager.default.homeDirectoryForCurrentUser, catalog: apps)
    }

    func clean(_ review: FrozenReview) {
        startBatch(review: review, restores: [])
    }

    func restore(_ records: [FileOperation]) {
        guard !records.isEmpty, records.allSatisfy({ eligibility[$0.id] == .ready }) else { return }
        startBatch(review: nil, restores: records)
    }

    private func startBatch(review: FrozenReview?, restores: [FileOperation]) {
        guard !BatchWindowRegistry.shared.terminationPending else {
            planStatus = "应用正在等待安全退出，不能启动新批次。"
            return
        }
        guard !previewOnly else { return }
        guard !running, !planBusy, !storageBlocked, !batchActive else { return }
        if let review {
            guard currentReview(review), review.files == selectedFiles else {
                planStatus = ReviewError.stale.localizedDescription
                return
            }
        }
        restoringBatch = review == nil
        planBusy = true
        batchActive = true
        batchStopping = false
        batchProgress = nil
        batchReport = nil
        batchError = ""
        let stop = ScanCancellation()
        batchCancellation = stop
        let generation = UUID()
        batchGeneration = generation
        let apps = catalog
        let parents = restoreParents
        batchTask = Task {
            do {
                let report = try await Task.detached {
                    let emit: (BatchProgress) -> Void = { event in
                        Task { @MainActor in
                            guard self.batchGeneration == generation, self.batchActive else { return }
                            self.batchProgress = event
                        }
                    }
                    guard let review else {
                        return try BatchRunner(store: .application, executor: Self.executor())
                            .restore(restores, parents: parents, stop: stop, progress: emit)
                    }
                    var executor = Self.executor(respectExclusions: true, catalog: apps)
                    executor.checkCleanupPolicy = { file in
                        let policy = try Self.livePolicy(apps)
                        try review.verify(policy)
                        guard policy.permits(file) else { throw IgnoreError.ignored }
                    }
                    return try BatchRunner(store: .application, executor: executor)
                        .run(review.files, stop: stop, validate: {
                            try Preflight(operations: .application, batches: .application)
                                .validate(review, policy: Self.livePolicy(apps),
                                          roots: Set(executor.allowedRoots.map(\.path)), stop: stop)
                        }, progress: emit)
                }.value
                if !report.manifest.restoring {
                    let movedIDs = Set(report.outcomes.filter { $0.state == .moved }.map(\.id))
                    let movedPaths = Set(report.manifest.files.filter { movedIDs.contains($0.id) }.map { $0.source.path })
                    for index in results.indices { results[index].removeCandidates(paths: movedPaths) }
                    for index in rawResults.indices { rawResults[index].removeCandidates(paths: movedPaths) }
                    selectedPaths.subtract(movedPaths)
                    results.sort { $0.bytes > $1.bytes }
                }
                batchReport = report
                batchProgress = BatchProgress(id: report.id, counts: report.counts, stage: .finished, path: "")
                planStatus = report.header.state.title
            } catch is CancellationError {
                batchError = "已停止准备，没有启动文件操作。"
            } catch {
                // Runner only throws before the first file is started.
                batchError = "批次准备失败，未开始文件移动：" + error.localizedDescription
            }
            batchActive = false
            batchStopping = false
            batchCancellation = nil
            planBusy = false
            batchTask = nil
            refreshCandidates()
        }
    }

    func stopBatch() {
        guard batchActive, !batchStopping else { return }
        batchStopping = true
        batchCancellation?.cancel()
    }

    func loadBatchHistory() async throws {
        let (summaries, interrupted) = try await Task.detached {
            let runner = BatchRunner(store: BatchStore.application, executor: Self.executor())
            var summaries: [BatchSummary] = []
            var interrupted: BatchReport?
            for id in try BatchStore.application.identifiers() {
                let report = try runner.recover(id)
                summaries.append(BatchSummary(report))
                if report.header.state == .interrupted,
                   interrupted == nil || report.manifest.createdAt > interrupted!.manifest.createdAt { interrupted = report }
            }
            return (summaries.sorted { $0.createdAt > $1.createdAt }, interrupted)
        }.value
        batchSummaries = summaries
        if batchReport == nil, let report = interrupted {
            restoringBatch = report.manifest.restoring
            batchReport = report
            batchProgress = BatchProgress(id: report.id, counts: report.counts, stage: .finished, path: "")
        }
        batchHistoryLoaded = true
    }

    func openBatch(_ id: UUID) {
        guard !previewOnly, !planBusy, !running, !storageBlocked else { return }
        planBusy = true
        Task {
            do {
                let report = try await Task.detached { try BatchStore.application.load(id) }.value
                restoringBatch = report.manifest.restoring
                batchReport = report
                batchProgress = BatchProgress(id: id, counts: report.counts, stage: .finished, path: "")
            } catch { planStatus = "批次读取失败：" + error.localizedDescription }
            planBusy = false
        }
    }

    func refreshHistory() {
        guard !previewOnly, !planBusy, !running, !storageBlocked else { return }
        planBusy = true
        historyError = ""
        operations = []
        eligibility = [:]
        batchSummaries = []
        historyGroups = [:]
        restoreParents = [:]
        let stop = ScanCancellation()
        historyStop = stop
        Task {
            defer { planBusy = false; historyStop = nil }
            do {
                let result = try await Task.detached {
                    let executor = Self.executor()
                    let records = try executor.store.recent(stop: stop)
                    var states: [UUID: RestoreEligibility] = [:]
                    var parents: [UUID: RestoreParent] = [:]
                    var groups: [UUID: Set<UUID>] = [:]
                    var summaries: [BatchSummary] = []
                    let lookup = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.source) })
                    let pending = try PendingEvidence.load(records: records, batches: .application, stop: stop) { report in
                        summaries.append(BatchSummary(report))
                        groups[report.id] = Set(report.manifest.files.compactMap {
                            lookup[$0.id] == $0.source ? $0.id : nil
                        })
                    }
                    for op in records {
                        if stop.isCancelled { throw CancellationError() }
                        let state: RestoreEligibility = pending.conflicts(op.source) ? .uncertain : executor.eligibility(op)
                        if state == .ready { parents[op.id] = RestoreParent(op.source) }
                        states[op.id] = state == .ready && parents[op.id] == nil ? .parent : state
                    }
                    return (records, states, groups, parents, summaries.sorted { $0.createdAt > $1.createdAt })
                }.value
                guard !stop.isCancelled else { return }
                (operations, eligibility, historyGroups, restoreParents, batchSummaries) = result
            } catch is CancellationError { }
            catch { historyError = "历史读取失败，请检查数据和权限后刷新：" + error.localizedDescription }
        }
    }

    func cancelHistory() { historyStop?.cancel() }

    func savePlan() {
        guard !previewOnly else { return }
        guard !running, !planBusy, !storageBlocked, !results.isEmpty else { return }
        let plan = CleaningPlan(days: scanDays, results: results, interrupted: interrupted, coverage: coverage)
        planBusy = true
        Task {
            do {
                let destination = try await Task.detached { try PlanStore.application.save(plan) }.value
                planStatus = "计划已保存：\(plan.files.count) 个文件"
                NSWorkspace.shared.activateFileViewerSelecting([destination])
            } catch { planStatus = "保存失败：\(error.localizedDescription)" }
            planBusy = false
        }
    }

    func verifyRecentPlan() {
        guard !previewOnly else { return }
        guard !running, !planBusy, !storageBlocked else { return }
        planBusy = true
        Task {
            do {
                let report: PlanVerification? = try await Task.detached {
                    try PlanStore.application.recent().first?.verify()
                }.value
                if let report {
                    planStatus = "最近计划：\(report.valid) 个文件未变化，\(report.rejected.count) 个文件核验失败"
                } else { planStatus = "暂无保存的计划" }
            } catch { planStatus = "读取失败：\(error.localizedDescription)" }
            planBusy = false
        }
    }

    func refreshPlans() {
        guard !previewOnly, !running, !planBusy, !storageBlocked else { return }
        planBusy = true
        Task {
            do { savedPlans = try await Task.detached { try PlanStore.application.summaries() }.value }
            catch { planStatus = "计划列表读取失败：\(error.localizedDescription)" }
            planBusy = false
        }
    }

    func reviewSavedPlan(_ id: UUID) async -> Bool {
        guard !previewOnly, !running, !planBusy, !storageBlocked else { return false }
        planBusy = true
        defer { planBusy = false }
            do {
                let (plan, review) = try await Task.detached {
                    let plan = try PlanStore.application.load(id: id)
                    let policy = ScanPreferences(defaults: .standard)
                    let areas = Scanner.areas(home: FileManager.default.homeDirectoryForCurrentUser).filter { policy.includes($0) }
                    let current = CandidatePolicy(ignores: try IgnoreStore.application.load(),
                        excludedAreas: try policy.validatedExcludedAreas(), home: FileManager.default.homeDirectoryForCurrentUser,
                        catalog: ApplicationCatalog.discover())
                    return (plan, plan.review(allowedAreas: areas, permits: current.permits))
                }.value
                results = review.areas
                rawResults = review.areas
                selectedPaths = []
                scanDays = plan.days
                days = plan.days
                interrupted = plan.partial
                coverage = plan.coverage ?? [CoverageEntry(id: "legacy-plan", path: "", status: .unknown)]
                current = "已载入计划 · \(plan.createdAt.formatted(date: .abbreviated, time: .shortened))"
                planStatus = "核验通过 \(review.areas.reduce(0) { $0 + $1.eligible }) 个文件，跳过已变化或不在当前范围的 \(review.skipped) 个文件"
                await updateCandidates()
                return true
            } catch {
                planStatus = "计划载入失败：\(error.localizedDescription)"
                return false
            }
    }

    private func receive(_ result: AreaResult) {
        setCoverage(result.id, status: result.coverageStatus, reason: result.accessReason)
        if let index = results.firstIndex(where: { $0.id == result.id }) {
            results[index] = result
        } else { results.append(result) }
        results.sort { $0.bytes > $1.bytes }
    }

    private func setCoverage(_ id: String, status: CoverageStatus, reason: String = "") {
        guard let index = coverage.firstIndex(where: { $0.id == id }) else { return }
        coverage[index].status = status
        coverage[index].reason = reason
    }
}

struct MainView: View {
    @StateObject private var model = ScanModel()
    @State private var review: AreaResult?
    @State private var showHistory = false
    @State private var showScope = false
    @State private var showPlans = false
    @State private var showIgnores = false
    @State private var showCoverage = false
    @State private var showSelected = false
    @State private var grouping = "applications"
    @State private var query = ""
    @State private var category = ScanCategory.all
    @State private var mainHiddenCount = 0

    init() {}
    init(model: ScanModel) { _model = StateObject(wrappedValue: model) }
    private var showingBatch: Bool { model.batchActive || model.batchReport != nil || !model.batchError.isEmpty }

    private var visibleAreas: [AreaResult] {
        model.results.filter {
            (category == .all || ScanCategory.classify($0.id) == category) &&
            (query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) ||
             DesktopStyle.name($0.id).localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                header
                Divider()
                if !showingBatch {
                HStack(spacing: 32) {
                    MetricView(label: "符合筛选的逻辑大小", value: DesktopStyle.bytes(model.bytes), symbol: "internaldrive")
                    MetricView(label: "候选文件", value: model.candidateCount.formatted(), symbol: "doc.on.doc")
                    MetricView(label: "已检查区域", value: model.results.count.formatted(), symbol: "square.grid.2x2")
                }.padding(24)
                if !model.coverage.isEmpty {
                    CoverageBand(entries: model.coverage) { showCoverage = true }
                        .padding(.horizontal, 24).padding(.bottom, 12)
                }
                Divider()
                HStack(spacing: 16) {
                    Picker("查看方式", selection: $grouping) {
                        Text("按应用").tag("applications"); Text("按区域").tag("areas")
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 160)
                    Picker("分类", selection: $category) {
                        ForEach(ScanCategory.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).frame(width: 310)
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索应用或区域", text: $query).textFieldStyle(.plain)
                    }.padding(7).frame(width: 200)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }.padding(.horizontal, 24).padding(.vertical, 14)
                }
                if showingBatch {
                    BatchExecutionView(model: model)
                } else if grouping == "applications" && !model.results.isEmpty && !model.running {
                    ApplicationResultsView(model: model, category: category, query: query) { review = $0 }
                } else { areaList }
                Divider()
                footer
            }.background(Color(nsColor: .textBackgroundColor))
        }
        .frame(minWidth: 1040, minHeight: 650)
        .background(BatchWindowGuard(model: model).frame(width: 0, height: 0))
        .tint(DesktopStyle.accent)
        .sheet(item: $review) { FileReviewView(area: $0, model: model) }
        .sheet(isPresented: $showHistory) { OperationHistoryView(model: model) }
        .sheet(isPresented: $showScope) { ScanScopeView(model: model) }
        .sheet(isPresented: $showPlans) { SavedPlansView(model: model) }
        .sheet(isPresented: $showIgnores) { IgnoreManagementView(model: model) }
        .sheet(isPresented: $showCoverage) { CoverageDetailsView(entries: model.coverage) }
        .sheet(isPresented: $showSelected) { SelectedFilesView(model: model) }
        .onChange(of: model.batchStopping) { stopping in
            if stopping { DesktopStyle.announce("正在停止，请等待当前文件收尾") }
        }
        .onChange(of: model.batchReport?.id) { _ in
            if let report = model.batchReport { DesktopStyle.announce(report.header.state.title) }
        }
        .task { model.refreshCandidates() }
        .onChange(of: query) { _ in updateHiddenSelection() }
        .onChange(of: grouping) { _ in updateHiddenSelection() }
        .onChange(of: category) { _ in updateHiddenSelection() }
        .onChange(of: model.selectedPaths) { _ in updateHiddenSelection() }
        .onChange(of: model.policyRevision) { _ in updateHiddenSelection() }
    }

    private func updateHiddenSelection() {
        if grouping == "areas" {
            let roots = Set(visibleAreas.map(\.path))
            mainHiddenCount = model.selectedFiles.filter { !roots.contains($0.root) }.count
        } else {
            let groups = category == .all ? model.candidateIndex.groups : model.candidateIndex.categoryGroups[category.rawValue] ?? []
            let ids = Set(groups.filter {
                query.isEmpty || model.title(for: $0).localizedCaseInsensitiveContains(query) ||
                $0.id.localizedCaseInsensitiveContains(query) || $0.sourceRoots.contains { $0.localizedCaseInsensitiveContains(query) }
            }.map(\.id))
            mainHiddenCount = model.selectedFiles.filter {
                let owner = model.candidateIndex.contexts[$0.path]?.owner?.id ?? "unknown"
                return !ids.contains("application:" + owner) || (category != .all && ScanCategory.classify($0.root) != category)
            }.count
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 10) {
                if let icon = DesktopStyle.appIcon {
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: 38, height: 38)
                } else {
                    Image(systemName: "externaldrive.badge.checkmark")
                        .font(.system(size: 25)).foregroundStyle(DesktopStyle.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Safe Clean").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text("MAC 空间管理").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
            }.padding(.top, 12)
            VStack(alignment: .leading, spacing: 6) {
                Label("空间扫描", systemImage: "square.grid.2x2")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).foregroundStyle(DesktopStyle.accent)
                    .background(DesktopStyle.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                sideButton("扫描范围", symbol: "slider.horizontal.3") {
                    showScope = true; model.discoverAreas()
                }
                sideButton("忽略列表", symbol: "eye.slash") { showIgnores = true }
                sideButton("历史与恢复", symbol: "clock.arrow.circlepath") {
                    showHistory = true; model.refreshHistory()
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("扫描计划").font(.caption).foregroundStyle(.secondary)
                sideButton("保存当前计划", symbol: "square.and.arrow.down", disabled: model.results.isEmpty) { model.savePlan() }
                sideButton("核验最近计划", symbol: "checkmark.shield") { model.verifyRecentPlan() }
                sideButton("浏览已存计划", symbol: "tray.full") { showPlans = true; model.refreshPlans() }
            }
            Spacer()
            Label("仅在本机处理", systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary)
            Text("\(AppDataVersion.application) (\(AppDataVersion.build)) · 本地测试版").font(.caption2).foregroundStyle(.tertiary)
        }.padding(18).frame(width: 188)
            .background(Color(nsColor: .windowBackgroundColor))
    }

    private func sideButton(_ title: String, symbol: String, disabled: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8).padding(.horizontal, 10).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(disabled || model.running || model.planBusy || model.storageBlocked)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(showingBatch ? (model.restoringBatch ? "批次恢复" : "批次清理") : "空间扫描").font(.system(size: 24, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle().fill(model.running ? DesktopStyle.accent : Color.secondary.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text(model.batchActive ? "已确认清单，逐文件核验与处理" : model.current).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 20)
                if model.batchActive {
                    Button(model.batchStopping ? "正在停止" : (model.restoringBatch ? "停止后续恢复" : "停止后续处理")) { model.stopBatch() }.disabled(model.batchStopping)
                } else if model.running {
                    Button(action: model.stop) {
                        Label(model.stopping ? "正在停止" : "停止扫描", systemImage: "stop.fill")
                    }.disabled(model.stopping)
                } else if !showingBatch {
                    Button(action: model.start) {
                        Label(model.results.isEmpty ? "开始扫描" : "重新扫描", systemImage: "magnifyingglass")
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.planBusy || model.storageBlocked)
                }
            }
            if !showingBatch { HStack {
                Text("未修改时间").font(.callout).foregroundStyle(.secondary)
                Picker("未修改时间", selection: $model.days) {
                    Text("30 天").tag(30); Text("60 天").tag(60); Text("90 天").tag(90)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 220).disabled(model.running || model.planBusy)
                Spacer()
                if model.running { ProgressView().controlSize(.small) }
                if model.planBusy { ProgressView().controlSize(.small) }
            } }
        }.padding(24)
    }

    @ViewBuilder private var areaList: some View {
        if model.results.isEmpty && !model.running {
            BlankState(title: "准备就绪", symbol: "internaldrive")
        } else if visibleAreas.isEmpty {
            BlankState(title: model.running ? "正在发现文件…" : "没有匹配的区域", symbol: "magnifyingglass")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(visibleAreas) { area in
                        Button { review = area } label: {
                            HStack(spacing: 14) {
                                Image(systemName: DesktopStyle.symbol(area.id))
                                    .font(.system(size: 19)).foregroundStyle(DesktopStyle.accent)
                                    .frame(width: 38, height: 38)
                                    .background(DesktopStyle.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(DesktopStyle.name(area.id)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    Text(area.id).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    if area.incomplete {
                                        Label("部分结果", systemImage: "exclamationmark.circle")
                                            .font(.caption2).foregroundStyle(.orange)
                                    }
                                }
                                Spacer(minLength: 16)
                                VStack(alignment: .trailing, spacing: 5) {
                                    Text(DesktopStyle.bytes(area.bytes)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                                    Text("\(area.eligible.formatted()) 个候选文件").font(.caption).foregroundStyle(.secondary)
                                }
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }.padding(.vertical, 14).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(model.running || model.planBusy)
                        Divider()
                    }
                }.padding(.horizontal, 24)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !showingBatch { HStack {
                Text("全局已选 \(model.selectedFiles.count) 项 · \(DesktopStyle.bytes(model.selectedBytes)) · 当前筛选隐藏 \(mainHiddenCount) 项")
                Spacer()
                Button("查看完整已选清单") { showSelected = true }
                    .disabled(model.selectedFiles.isEmpty || model.running || model.planBusy || model.storageBlocked || !model.policyError.isEmpty)
            }.font(.callout) }
            if !model.upgradeError.isEmpty {
                Label(model.upgradeError, systemImage: "exclamationmark.lock").foregroundStyle(.orange)
                Button("重试数据兼容检查") { model.refreshCandidates() }.disabled(model.planBusy || model.running)
            } else {
                Text(model.upgradeStatus).font(.caption2).foregroundStyle(.secondary)
            }
            if !model.policyError.isEmpty {
                Label(model.policyError, systemImage: "exclamationmark.shield").foregroundStyle(.orange)
                Button("重新载入忽略配置") { model.refreshCandidates() }.disabled(model.planBusy || model.running)
            }
            if !model.planStatus.isEmpty {
                Text(model.planStatus).font(.callout).textSelection(.enabled)
            }
            Label("文件年龄仅作筛选依据；逻辑大小不等于可释放空间。", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.horizontal, 24).padding(.vertical, 14)
    }
}


struct FileReviewView: View {
    let area: AreaResult
    @ObservedObject var model: ScanModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private var selected: Set<String> {
        get { model.selectedPaths }
        nonmutating set { model.selectedPaths = newValue }
    }
    @State private var confirm = false
    @StateObject private var queryModel = FileQueryModel()
    @AppStorage("review.sort") private var savedSort = "size"
    @AppStorage("review.pageSize") private var savedSize = 50
    private var sort: String { savedSort == "name" ? "name" : "size" }
    @State private var manualFile: FileSnapshot?
    @State private var clearAll = false
    @State private var pageDraft = "1"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: DesktopStyle.symbol(area.id)).font(.title2).foregroundStyle(DesktopStyle.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title(for: area)).font(.title3.weight(.semibold)).lineLimit(1)
                    Text(area.path.isEmpty ? "跨区域聚合 · 保留原始文件路径" : area.id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            HStack {
                TextField("搜索文件路径", text: $query).textFieldStyle(.roundedBorder)
                Picker("排序", selection: Binding(get: { sort }, set: { savedSort = $0 })) {
                    Text("大小优先").tag("size"); Text("名称顺序").tag("name")
                }.frame(width: 155)
            }
            HStack {
                Button(queryModel.pageSelectedCount == queryModel.visible.count && !queryModel.visible.isEmpty ? "取消本页选择" : "全选本页") {
                    selected = queryModel.selectingPage(selected, included: queryModel.pageSelectedCount != queryModel.visible.count, eligible: model.candidateIndex.bulkPaths)
                }.disabled(queryModel.visible.isEmpty || queryModel.loading || !queryModel.error.isEmpty || model.planBusy)
                Menu("批量选择") {
                    Button("全部匹配（范围 \(queryModel.rows.count) 项）") { selected = queryModel.selectingMatches(selected, eligible: model.candidateIndex.bulkPaths) }
                    Button("取消当前匹配") { selected = queryModel.selectingMatches(selected, eligible: [], included: false) }
                    Button("取消本页选择") { selected = queryModel.selectingPage(selected, included: false) }
                    Divider()
                    Button("清除全部选择（\(model.selectedFiles.count) 项）") { clearAll = true }
                }.fixedSize().disabled(queryModel.loading || !queryModel.error.isEmpty || model.planBusy)
                Text("本页已选 \(queryModel.pageSelectedCount) / \(queryModel.visible.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if queryModel.loading { ProgressView().controlSize(.small); Text("正在更新，旧结果只读").font(.caption) }
            }
            Text(queryModel.bulkNotice.isEmpty ? "批量仅新增派生数据和日志。其余项目请逐项查看说明。" : queryModel.bulkNotice)
                .font(.callout).foregroundStyle(.secondary)
            ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                ForEach(queryModel.visible, id: \.path) { file in
                HStack {
                Toggle(isOn: Binding(get: { selected.contains(file.path) }, set: { value in
                    if !value { selected.remove(file.path) }
                    else if model.candidateIndex.riskFor(file).manual { manualFile = file }
                    else { selected.insert(file.path) }
                })) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(URL(fileURLWithPath: file.path).lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(area.path.isEmpty ? file.path : String(file.path.dropFirst(area.path.count + 1)))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }.help(file.path)
                        Spacer()
                        let risk = model.candidateIndex.riskFor(file)
                        Label(risk.rawValue, systemImage: risk.manual ? "hand.raised" : "info.circle")
                            .font(.callout).help(risk.hint).fixedSize()
                        Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                    }.padding(.vertical, 5)
                }.toggleStyle(.checkbox).disabled(model.planBusy || queryModel.loading || !queryModel.error.isEmpty)
                CandidateActionsView(file: file, model: model)
                }.accessibilityElement(children: .contain).padding(.vertical, 6).id(file.path)
                Divider()
                }
                }.padding(.horizontal, 8)
            }.disabled(queryModel.loading || !queryModel.error.isEmpty).overlay {
                if queryModel.rows.isEmpty && !queryModel.loading && queryModel.error.isEmpty {
                    Text("当前列表无可处理候选，请检查搜索条件或忽略规则。").font(.callout).foregroundStyle(.secondary)
                }
            }
            .onChange(of: queryModel.page) { _ in if let first = queryModel.visible.first { scroll.scrollTo(first.path, anchor: .top) } }
            .onChange(of: queryModel.visible.first?.path) { path in if let path { scroll.scrollTo(path, anchor: .top) } }
            .onChange(of: queryModel.pageSize) { _ in if let first = queryModel.visible.first { scroll.scrollTo(first.path, anchor: .top) } }
            .onChange(of: queryModel.loading) { loading in
                if !loading, queryModel.error.isEmpty, let first = queryModel.visible.first { scroll.scrollTo(first.path, anchor: .top) }
            }
            }
            if !queryModel.error.isEmpty {
                Text("查询失败，旧结果只读：" + queryModel.error).foregroundStyle(.orange)
                Button("重试查询") {
                    queryModel.submit(files: area.candidates, allowed: model.activePaths,
                                      revision: model.policyRevision, text: query, sort: FileQuerySort(rawValue: sort) ?? .size)
                }
            }
            HStack {
                Text("第 \(queryModel.firstRow)–\(queryModel.lastRow) 项 / 共 \(queryModel.rows.count.formatted()) 项").font(.caption).monospacedDigit()
                Spacer()
                Picker("每页", selection: Binding(get: { queryModel.pageSize }, set: { savedSize = $0; queryModel.setPageSize($0) })) {
                    Text("50 项").tag(50); Text("100 项").tag(100); Text("200 项").tag(200)
                }.frame(width: 125)
                Button { queryModel.setPage(queryModel.page - 1) } label: { Image(systemName: "chevron.left") }
                    .help("上一页").accessibilityLabel("上一页").disabled(queryModel.page <= 1)
                TextField("页码", text: $pageDraft).textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center).frame(width: 45)
                    .accessibilityLabel("跳转页码").help("输入页码后按 Return 跳转，不改变选择")
                    .onSubmit {
                        queryModel.setPage(Int(pageDraft) ?? queryModel.page)
                        pageDraft = String(queryModel.page)
                    }
                Text("/ \(queryModel.pageCount) 页").font(.caption).monospacedDigit()
                Button { queryModel.setPage(queryModel.page + 1) } label: { Image(systemName: "chevron.right") }
                    .help("下一页").accessibilityLabel("下一页").disabled(queryModel.page >= queryModel.pageCount)
            }.disabled(queryModel.loading || !queryModel.error.isEmpty || model.planBusy)
            HStack(spacing: 16) {
                Text("本组候选逻辑大小：\(DesktopStyle.bytes(queryModel.totalBytes))")
                Text(queryModel.loading ? "正在更新匹配统计…" : "匹配结果：\(DesktopStyle.bytes(queryModel.matchingBytes))")
                Spacer()
            }.font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.planBusy)
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: area.path)) } label: {
                    Label("Finder", systemImage: "folder")
                }.disabled(area.path.isEmpty).help(area.path.isEmpty ? "跨区域聚合没有单独位置，可在文件说明中打开原路径。" : "在 Finder 中打开本区域")
                Spacer()
                Text("全局已选 \(model.selectedFiles.count) 项 · \(DesktopStyle.bytes(model.selectedBytes))")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Button { confirm = true } label: {
                    Label("审查已选（\(model.selectedFiles.count)）", systemImage: "checklist")
                }.buttonStyle(.borderedProminent).disabled(model.selectedFiles.isEmpty || queryModel.loading || !queryModel.error.isEmpty || model.planBusy || model.storageBlocked || !model.policyError.isEmpty)
            }
            Text((queryModel.loading || !queryModel.error.isEmpty ? "查询未完成，隐藏项数量待核对。" :
                  "其他页已选 \(queryModel.selectedCount - queryModel.pageSelectedCount) 项 · 当前筛选外已选 \(model.selectedFiles.count - queryModel.selectedCount) 项。") + model.planStatus).font(.footnote).lineLimit(3)
        }.padding(24).frame(width: 900, height: 660).controlSize(.regular).tint(DesktopStyle.accent)
        .onAppear { queryModel.setPageSize([50, 100, 200].contains(savedSize) ? savedSize : 50) }
        .alert("清除所有应用、所有页和筛选外的选择？", isPresented: $clearAll) {
            Button("取消", role: .cancel) {}
            Button("清除全部选择", role: .destructive) { selected.removeAll() }
        }
        .sheet(isPresented: Binding(get: { manualFile != nil }, set: { if !$0 { manualFile = nil } })) {
            if let file = manualFile {
                VStack(alignment: .leading, spacing: 16) {
                    ScrollView {
                        CandidateExplanationView(file: file, model: model)
                        Text(file.path).textSelection(.enabled)
                    }
                    HStack {
                        Button("返回") { manualFile = nil }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("已了解影响，仅选择此项") {
                            if model.candidateIndex.filesByPath[file.path] == file { selected.insert(file.path) }
                            manualFile = nil
                        }.disabled(model.planBusy || queryModel.loading || !queryModel.error.isEmpty || !model.policyError.isEmpty)
                    }
                }.padding(24).frame(width: 620, height: 480)
            }
        }
        .task(id: query + "|" + sort + "|" + model.policyRevision.uuidString) {
            guard !Task.isCancelled else { return }
            queryModel.submit(files: area.candidates, allowed: model.activePaths,
                              revision: model.policyRevision, text: query, sort: FileQuerySort(rawValue: sort) ?? .size)
        }
        .onChange(of: queryModel.bulkNotice) { DesktopStyle.announce($0) }
        .onChange(of: model.selectedPaths) { _ in queryModel.updateSelection(selected) }
        .onChange(of: queryModel.loading) { _ in queryModel.updateSelection(selected) }
        .onChange(of: queryModel.page) { pageDraft = String($0) }
        .onDisappear { queryModel.cancel() }
        .onChange(of: model.batchActive) { active in if active { dismiss() } }
        .interactiveDismissDisabled(model.planBusy)
        .sheet(item: $model.actionReport, onDismiss: { dismiss() }) { ActionReportView(report: $0) }
        .sheet(isPresented: $confirm) {
            SelectedFilesView(model: model)
        }
    }
}


#if !SAFE_CLEAN_UI_PREVIEW
@main
struct SafeCleanMacApp: App {
    @NSApplicationDelegateAdaptor(SafeCleanAppDelegate.self) private var delegate
    var body: some Scene {
        WindowGroup { MainView() }
    }
}
#endif
