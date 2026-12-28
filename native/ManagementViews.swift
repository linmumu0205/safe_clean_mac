import SwiftUI
import AppKit

struct ScanScopeView: View {
    @ObservedObject var model: ScanModel
    @Environment(\.closeWorkspace) private var close
    @State private var query = ""
    @State private var category = ScanCategory.all
    @State private var onlyExcluded = false

    private func refresh() {
        guard !model.discovering, !model.running, !model.storageBlocked else { return }
        model.discoverAreas()
    }

    private var matching: [ScanArea] {
        model.availableAreas.filter {
            (category == .all || ScanCategory.classify($0.id) == category) &&
            (!onlyExcluded || model.excludedAreas.contains($0.id)) &&
            (query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) ||
             DesktopStyle.name($0.id).localizedCaseInsensitiveContains(query))
        }.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                let enabled = model.availableAreas.filter { !model.excludedAreas.contains($0.id) }.count
                WorkspaceHeading(symbol: "slider.horizontal.3",
                    title: model.discovering ? "正在检测区域…" : "已启用 \(enabled) / \(model.availableAreas.count) 个区域",
                    detail: "取消勾选后，该区域将从候选结果和现有选择中移除。")
                if model.discovering { ProgressView().controlSize(.small) }
                #if SAFE_CLEAN_UI_PREVIEW
                Text("模拟刷新 \(model.previewRefreshes)").font(.caption)
                #endif
                Button(action: refresh) { Label("重新检测", systemImage: "arrow.clockwise") }
                    .disabled(model.discovering || model.running || model.storageBlocked).help("重新检测 (Command+R)")
            }
            WorkspaceSearch(prompt: "搜索区域或应用标识", text: $query)
            HStack {
                Picker("分类", selection: $category) {
                    ForEach(ScanCategory.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).frame(width: 340)
                Spacer()
                Toggle("仅看已排除", isOn: $onlyExcluded).toggleStyle(.switch)
            }
            let items = matching
            if items.isEmpty {
                VStack {
                    Spacer()
                    Text(model.discovering ? "正在检测区域…" : "没有匹配的区域").foregroundStyle(.secondary)
                    if !query.isEmpty || category != .all || onlyExcluded {
                        Button("重置筛选") { query = ""; category = .all; onlyExcluded = false }
                    }
                    Spacer()
                }.frame(maxWidth: .infinity)
            } else {
                List(items) { area in
                    Toggle(isOn: Binding(get: { !model.excludedAreas.contains(area.id) },
                                         set: { model.setIncluded($0, area: area) })) {
                        HStack(spacing: 12) {
                            Image(systemName: DesktopStyle.symbol(area.id))
                                .foregroundStyle(DesktopStyle.accent).frame(width: 24)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(DesktopStyle.name(area.id)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(area.id).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(model.excludedAreas.contains(area.id) ? "已排除" : "已启用")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 5).help(area.url.path)
                    }.toggleStyle(.checkbox).disabled(model.planBusy || model.running || model.previewOnly ||
                                                      model.storageBlocked || !model.policyError.isEmpty)
                }.workspaceList()
            }
            Divider()
            HStack {
                Text("匹配 \(items.count) 个区域").fontWeight(.medium)
                Spacer()
                Text(model.previewOnly ? "仅演示，不更改扫描范围" : "更改自动保存，重新启用后请再次扫描。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.padding(20).windowCommands(escape: close, refresh: refresh)
    }
}

private enum HistoryFilter: String, CaseIterable, Identifiable {
    case all = "全部", restorable = "可恢复", restored = "已恢复", attention = "需检查"
    var id: String { rawValue }
    func includes(_ state: RestoreEligibility) -> Bool {
        switch self {
        case .all: return true
        case .restorable: return state == .ready
        case .restored: return state == .restored
        case .attention: return state != .ready && state != .restored
        }
    }
}

struct OperationHistoryView: View {
    @ObservedObject var model: ScanModel
    @Environment(\.closeWorkspace) private var close
    @State private var filter = HistoryFilter.all
    @State private var query = ""
    @State private var batch: UUID?
    @State private var chosen = Set<UUID>()
    @State private var frozen: [FileOperation] = []
    @State private var rows: [FileOperation] = []
    @State private var searching = false

    private func status(_ op: FileOperation) -> RestoreEligibility {
        model.eligibility[op.id] ?? .uncertain
    }

    private var canRefresh: Bool { frozen.isEmpty && !model.planBusy && !model.running && !model.storageBlocked }
    private func refresh() {
        guard canRefresh else { return }
        chosen = []
        batch = nil
        model.refreshHistory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            history
        }.padding(20).tint(DesktopStyle.accent)
            .windowCommands(escape: close, refresh: refresh)
            .sheet(isPresented: Binding(get: { !frozen.isEmpty }, set: { if !$0 { frozen = [] } })) {
                VStack(alignment: .leading, spacing: 14) { review }
                    .padding(22).frame(width: 690, height: 460)
            }
            .onDisappear { model.cancelHistory() }
            .onChange(of: searching) { active in
                if !active { DesktopStyle.announce(model.historyError.isEmpty ? "历史核对完成，匹配 \(rows.count) 条" : "历史读取失败") }
            }
            .onChange(of: model.batchActive) { if $0 { frozen = [] } }
            .onChange(of: model.historyError) { value in
                if !value.isEmpty { DesktopStyle.announce("历史读取失败，请检查后刷新") }
            }
    }

    @ViewBuilder private var history: some View {
        HStack {
            WorkspaceHeading(symbol: "clock.arrow.circlepath",
                title: model.planBusy ? "正在核对记录…" : "共 \(model.operations.count.formatted()) 条操作记录",
                detail: model.previewOnly ? "隔离夹具 · 不操作文件" : "仅可选择已核对且可恢复的文件，不覆盖原位置已有文件。")
            #if SAFE_CLEAN_UI_PREVIEW
            Text("模拟刷新 \(model.previewRefreshes)").font(.caption)
            #endif
            Button(action: refresh) {
                Label("刷新核对", systemImage: "arrow.clockwise")
            }.disabled(!canRefresh).help("重新核对所有记录并清空恢复选择 (Command+R)")
        }
        HStack {
            Picker("批次", selection: $batch) {
                Text("全部操作记录").tag(nil as UUID?)
                ForEach(model.batchSummaries) { item in
                    Text((item.restoring ? "恢复 " : "清理 ") + item.createdAt.formatted() + " · " +
                         item.state.title + " · \(item.counts.total) 项").tag(Optional(item.id))
                }
            }
            if let batch {
                Button("查看批次结果") { close(); model.openBatch(batch) }.disabled(model.planBusy)
            }
        }
        HStack {
            WorkspaceSearch(prompt: "搜索原文件路径", text: $query)
            Picker("恢复资格", selection: $filter) {
                ForEach(HistoryFilter.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).frame(width: 380)
        }
        Group {
            if model.planBusy || searching {
                ProgressView("正在核对记录…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !model.historyError.isEmpty {
                BlankState(title: model.historyError, symbol: "exclamationmark.triangle")
            } else if rows.isEmpty {
                if model.operations.isEmpty {
                    BlankState(title: "暂无操作记录", symbol: "clock")
                } else {
                    VStack(spacing: 10) {
                        Text("没有匹配的操作记录").foregroundStyle(.secondary)
                        Button("重置筛选") { query = ""; batch = nil; filter = .all }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                List(rows) { op in row(op) }.workspaceList()
            }
        }.task(id: "\(query)|\(filter.rawValue)|\(batch?.uuidString ?? "")|\(model.planBusy)") {
            guard !model.planBusy else { return }
            searching = true
            let records = model.operations, states = model.eligibility, text = query, scope = filter
            let ids = batch.map { model.historyGroups[$0] ?? [] }
            let worker = Task.detached {
                var result: [FileOperation] = []
                for op in records {
                    if Task.isCancelled { return [] as [FileOperation] }
                    if ids?.contains(op.id) != false, scope.includes(states[op.id] ?? .uncertain),
                       text.isEmpty || op.source.path.localizedCaseInsensitiveContains(text) { result.append(op) }
                }
                return result
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            if !Task.isCancelled { rows = result; searching = false }
        }
        Divider()
        HStack {
            Text("匹配 \(rows.count) 条 · 跨筛选已选 \(chosen.count) 项").monospacedDigit()
            Spacer()
            Button("清空恢复选择") { chosen.removeAll() }.disabled(chosen.isEmpty)
            Button("审查恢复（\(chosen.count)）") {
                frozen = model.operations.filter { chosen.contains($0.id) && status($0) == .ready }
            }.buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(chosen.isEmpty || model.planBusy || searching || !model.historyError.isEmpty)
        }
    }

    private func row(_ op: FileOperation) -> some View {
        let state = status(op)
        return HStack {
            Toggle("选择恢复：" + op.source.path, isOn: Binding(get: { chosen.contains(op.id) }, set: { value in
                if value && state == .ready { chosen.insert(op.id) } else { chosen.remove(op.id) }
            })).labelsHidden().toggleStyle(.checkbox).disabled(state != .ready)
                .accessibilityLabel("选择恢复：" + op.source.path).accessibilityValue(state.rawValue)
            VStack(alignment: .leading, spacing: 4) {
                Text((op.source.path as NSString).lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(op.source.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.help(op.source.path).textSelection(.enabled)
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(state.rawValue + " · " + op.createdAt.formatted()).font(.headline)
                Text(state.guidance).font(.callout).foregroundStyle(.secondary)
                if let message = op.message { Text(DesktopStyle.operationReason(message)).lineLimit(2).help(DesktopStyle.operationReason(message)) }
            }.frame(maxWidth: 340, alignment: .trailing)
        }.padding(.vertical, 7)
    }

    @ViewBuilder private var review: some View {
        Label("原位恢复 · \(frozen.count) 项", systemImage: "arrow.uturn.backward.circle").font(.title2)
        Text("含所有批次与筛选外的选择。执行前逐项核验；原位置冲突时不覆盖。")
        List(frozen) { op in
            VStack(alignment: .leading) {
                Text(op.source.path).textSelection(.enabled)
                Text("操作记录：" + op.id.uuidString).font(.caption).foregroundStyle(.secondary)
            }
        }
        HStack {
            Button("返回核对") { frozen = [] }.keyboardShortcut(.cancelAction)
            Spacer()
            Button("继续确认恢复") {
                let alert = NSAlert()
                alert.messageText = "恢复到原位置（\(frozen.count) 项）？"
                alert.informativeText = "不覆盖现有文件。Return 或 Escape 返回核对。"
                alert.addButton(withTitle: "返回核对").keyEquivalent = "\r"
                let restore = alert.addButton(withTitle: "原位恢复（\(frozen.count) 项）")
                restore.keyEquivalent = ""
                restore.isEnabled = !model.previewOnly
                guard alert.runCancellableModal() == .alertSecondButtonReturn else { return }
                model.restore(frozen)
            }.buttonStyle(.borderedProminent).disabled(model.planBusy || model.storageBlocked)
        }
    }
}
