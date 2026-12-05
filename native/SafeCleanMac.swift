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
    @Published var results: [AreaResult] = []
    @Published var running = false
    @Published var stopping = false
    @Published var current = "尚未扫描"
    @Published var days = 30
    @Published var planStatus = ""
    @Published var planBusy = false
    @Published var operations: [FileOperation] = []
    @Published var savedPlans: [PlanSummary] = []
    @Published var actionReport: ActionReport?
    @Published var availableAreas: [ScanArea] = []
    @Published var discovering = false
    @Published var excludedAreas = ScanPreferences(defaults: .standard).excludedAreas
    @Published var candidateIndex = CandidateIndex(contexts: [:], groups: [])
    @Published var ignorePolicy = IgnorePolicy()
    @Published var policyError = ""
    @Published var policyRevision = UUID()
    @Published var selectedPaths = Set<String>()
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

    var bytes: Int64 { results.reduce(0) { $0 + $1.bytes } }

    func start() {
        guard !previewOnly else { return }
        guard !running, !planBusy, !storageBlocked else { return }
        results = []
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
            let areas = Scanner.areas(home: FileManager.default.homeDirectoryForCurrentUser,
                                      cancelled: { token.isCancelled })
            DispatchQueue.main.async {
                guard self.scanGeneration == generation else { return }
                self.availableAreas = areas
                self.catalog = policy.catalog
            }
            for area in areas where !exclusions.contains(area.id) {
                if token.isCancelled { break }
                DispatchQueue.main.async {
                    guard self.scanGeneration == generation, !self.stopping else { return }
                    self.current = area.id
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
                self.current = token.isCancelled ? "已停止，显示部分结果" : "扫描完成"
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

    func clean(_ files: [FileSnapshot]) {
        guard !previewOnly else { return }
        guard !running, !planBusy, !storageBlocked, policyError.isEmpty, !files.isEmpty else { return }
        planBusy = true
        let apps = catalog
        Task {
            let report = await Task.detached {
                let executor = Self.executor(respectExclusions: true, catalog: apps)
                var moved: [String] = []
                var failed: [ActionFailure] = []
                for file in files {
                    do { _ = try executor.apply(file); moved.append(file.path) }
                    catch { failed.append(ActionFailure(path: file.path, reason: error.localizedDescription)) }
                }
                return ActionReport(moved: moved, failures: failed)
            }.value
            let movedPaths = Set(report.moved)
            for index in results.indices {
                results[index].removeCandidates(paths: movedPaths)
            }
            for index in rawResults.indices { rawResults[index].removeCandidates(paths: movedPaths) }
            selectedPaths.subtract(movedPaths)
            results.sort { $0.bytes > $1.bytes }
            planStatus = "已移入废纸篓 \(report.moved.count) 个，未完成 \(report.failures.count) 个"
            planBusy = false
            actionReport = report
            refreshCandidates()
        }
    }

    func refreshHistory() {
        guard !previewOnly else { return }
        guard !planBusy, !storageBlocked else { return }
        planBusy = true
        Task {
            do {
                operations = try await Task.detached {
                    let executor = Self.executor()
                    return try OperationStore.application.recent().map { try executor.reconcile($0.id) }
                }.value
            } catch { planStatus = "历史读取失败：\(error.localizedDescription)" }
            planBusy = false
        }
    }

    func restore(_ id: UUID) {
        guard !previewOnly else { return }
        guard !planBusy, !running, !storageBlocked else { return }
        planBusy = true
        Task {
            do {
                _ = try await Task.detached { try Self.executor().restore(id) }.value
                planStatus = "文件已恢复"
            } catch { planStatus = "恢复失败：\(error.localizedDescription)" }
            planBusy = false
            refreshHistory()
        }
    }

    func savePlan() {
        guard !previewOnly else { return }
        guard !running, !planBusy, !storageBlocked, !results.isEmpty else { return }
        let plan = CleaningPlan(days: scanDays, results: results, interrupted: interrupted)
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
        if let index = results.firstIndex(where: { $0.id == result.id }) {
            results[index] = result
        } else { results.append(result) }
        results.sort { $0.bytes > $1.bytes }
    }
}

struct MainView: View {
    @StateObject private var model = ScanModel()
    @State private var review: AreaResult?
    @State private var showHistory = false
    @State private var showScope = false
    @State private var showPlans = false
    @State private var showIgnores = false
    @State private var grouping = "applications"
    @State private var query = ""
    @State private var category = ScanCategory.all

    init() {}
    init(model: ScanModel) { _model = StateObject(wrappedValue: model) }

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
                HStack(spacing: 32) {
                    MetricView(label: "符合筛选的逻辑大小", value: DesktopStyle.bytes(model.bytes), symbol: "internaldrive")
                    MetricView(label: "候选文件", value: model.results.reduce(0) { $0 + $1.eligible }.formatted(), symbol: "doc.on.doc")
                    MetricView(label: "已检查区域", value: model.results.count.formatted(), symbol: "square.grid.2x2")
                }.padding(24)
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
                if grouping == "applications" && !model.results.isEmpty && !model.running {
                    ApplicationResultsView(model: model, category: category, query: query) { review = $0 }
                } else { areaList }
                Divider()
                footer
            }.background(Color(nsColor: .textBackgroundColor))
        }
        .frame(minWidth: 1040, minHeight: 650)
        .tint(DesktopStyle.accent)
        .sheet(item: $review) { FileReviewView(area: $0, model: model) }
        .sheet(isPresented: $showHistory) { OperationHistoryView(model: model) }
        .sheet(isPresented: $showScope) { ScanScopeView(model: model) }
        .sheet(isPresented: $showPlans) { SavedPlansView(model: model) }
        .sheet(isPresented: $showIgnores) { IgnoreManagementView(model: model) }
        .task { model.refreshCandidates() }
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
                sideButton("操作历史", symbol: "clock.arrow.circlepath") {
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
                    Text("空间扫描").font(.system(size: 24, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle().fill(model.running ? DesktopStyle.accent : Color.secondary.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text(model.current).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 20)
                if model.running {
                    Button(action: model.stop) {
                        Label(model.stopping ? "正在停止" : "停止扫描", systemImage: "stop.fill")
                    }.disabled(model.stopping)
                } else {
                    Button(action: model.start) {
                        Label(model.results.isEmpty ? "开始扫描" : "重新扫描", systemImage: "magnifyingglass")
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.planBusy || model.storageBlocked)
                }
            }
            HStack {
                Text("未修改时间").font(.callout).foregroundStyle(.secondary)
                Picker("未修改时间", selection: $model.days) {
                    Text("30 天").tag(30); Text("60 天").tag(60); Text("90 天").tag(90)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 220).disabled(model.running || model.planBusy)
                Spacer()
                if model.running { ProgressView().controlSize(.small) }
                if model.planBusy { ProgressView().controlSize(.small) }
            }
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
    @State private var matching: [FileSnapshot] = []
    @State private var pageSize = 300
    @State private var sort = "size"
    @State private var loading = false

    private var visible: [FileSnapshot] {
        Array(matching.prefix(pageSize))
    }
    private var candidates: [FileSnapshot] { area.candidates.filter { model.candidateIndex.contexts[$0.path] != nil } }
    private var selectedHere: [FileSnapshot] { candidates.filter { selected.contains($0.path) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: DesktopStyle.symbol(area.id)).font(.title2).foregroundStyle(DesktopStyle.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title(for: area)).font(.title3.weight(.semibold)).lineLimit(1)
                    Text(area.path.isEmpty ? "跨区域聚合 · 保留原始文件路径" : area.id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(DesktopStyle.bytes(candidates.reduce(0) { $0 + $1.size })).font(.title3).monospacedDigit()
            }
            HStack {
                TextField("搜索文件路径", text: $query).textFieldStyle(.roundedBorder)
                Picker("排序", selection: $sort) {
                    Text("大小优先").tag("size"); Text("名称顺序").tag("name")
                }.frame(width: 155)
            }
            HStack {
                Text("显示 \(visible.count.formatted()) / \(matching.count.formatted()) 项").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button("清除选择") { selected.removeAll() }.disabled(selected.isEmpty || model.planBusy)
            }
            List(visible, id: \.path) { file in
                HStack {
                Toggle(isOn: Binding(get: { selected.contains(file.path) }, set: { value in
                    if value { selected.insert(file.path) } else { selected.remove(file.path) }
                })) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(URL(fileURLWithPath: file.path).lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(area.path.isEmpty ? file.path : String(file.path.dropFirst(area.path.count + 1)))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }.help(file.path)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                    }.padding(.vertical, 5)
                }.toggleStyle(.checkbox).disabled(model.planBusy)
                CandidateActionsView(file: file, model: model)
                }
            }.overlay {
                if matching.isEmpty && !loading {
                    Text("当前列表无可处理候选，请检查搜索条件或忽略规则。").font(.callout).foregroundStyle(.secondary)
                }
            }
            if visible.count < matching.count {
                Button("显示更多") { pageSize += 300 }.frame(maxWidth: .infinity)
            }
            Divider()
            HStack {
                Button("关闭") { dismiss() }.disabled(model.planBusy)
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: area.path)) } label: {
                    Label("Finder", systemImage: "folder")
                }.disabled(area.path.isEmpty)
                Spacer()
                Text(DesktopStyle.bytes(selectedHere.reduce(0) { $0 + $1.size }))
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Button(role: .destructive) { confirm = true } label: {
                    Label("移入废纸篓（\(selectedHere.count)）", systemImage: "trash")
                }.buttonStyle(.borderedProminent).tint(.red).disabled(candidates.allSatisfy { !selected.contains($0.path) } || model.planBusy || model.storageBlocked || !model.policyError.isEmpty)
            }
            Text(model.planStatus).font(.footnote).lineLimit(3)
        }.padding(24).frame(width: 820, height: 600).tint(DesktopStyle.accent)
        .task(id: query + "|" + sort + "|" + model.policyRevision.uuidString) {
            loading = true
            let search = query
            let order = sort
            let candidates = candidates
            let worker = Task.detached {
                candidates.filter { search.isEmpty || $0.path.localizedCaseInsensitiveContains(search) }
                    .sorted { order == "size" ? $0.size > $1.size : $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            }
            let rows = await worker.value
            guard !Task.isCancelled else { return }
            matching = rows
            pageSize = 300
            loading = false
        }
        .interactiveDismissDisabled(model.planBusy)
        .sheet(item: $model.actionReport, onDismiss: { dismiss() }) { ActionReportView(report: $0) }
        .confirmationDialog("将当前列表选中的 \(selectedHere.count) 个文件移入废纸篓？", isPresented: $confirm) {
            Button("确认移入废纸篓", role: .destructive) {
                let files = selectedHere
                model.clean(files)
                selected.subtract(files.map(\.path))
            }
        } message: { Text("请先关闭相关应用。已变化的文件会被跳过；恢复时不会覆盖原路径的新文件。") }
    }
}


#if !SAFE_CLEAN_UI_PREVIEW
@main
struct SafeCleanMacApp: App {
    var body: some Scene {
        WindowGroup { MainView() }
    }
}
#endif
