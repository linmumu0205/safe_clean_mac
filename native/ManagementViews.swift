import SwiftUI
import AppKit

struct ScanScopeView: View {
    @ObservedObject var model: ScanModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category = ScanCategory.all
    @State private var onlyExcluded = false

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
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3").font(.title2).foregroundStyle(DesktopStyle.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("扫描范围").font(.title3.weight(.semibold))
                    Text("已发现 \(model.availableAreas.count) 个区域 · 已启用 \(model.availableAreas.filter { !model.excludedAreas.contains($0.id) }.count) 项")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.discovering { ProgressView().controlSize(.small) }
                Button(action: model.discoverAreas) { Image(systemName: "arrow.clockwise") }
                    .help("重新检测区域").disabled(model.discovering)
            }
            HStack(spacing: 16) {
                TextField("搜索区域或应用标识", text: $query).textFieldStyle(.roundedBorder)
                Toggle("仅看已排除", isOn: $onlyExcluded).toggleStyle(.switch).controlSize(.small)
            }
            Picker("分类", selection: $category) {
                ForEach(ScanCategory.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).frame(width: 360)
            Divider()
            if matching.isEmpty {
                BlankState(title: model.discovering ? "正在检测区域…" : "没有匹配的区域", symbol: "magnifyingglass")
            } else {
                List(matching) { area in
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
                    }.toggleStyle(.checkbox).disabled(model.planBusy || model.running)
                }.listStyle(.inset)
            }
            Divider()
            HStack {
                Text("\(matching.count) 项匹配").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 800, height: 580).tint(DesktopStyle.accent)
    }
}

private enum HistoryFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case restorable = "可恢复"
    case restored = "已恢复"
    case attention = "需检查"
    var id: String { rawValue }
    func includes(_ state: OperationState) -> Bool {
        switch self {
        case .all: return true
        case .restorable: return state == .trashed
        case .restored: return state == .restored
        case .attention: return state == .prepared || state == .restoring || state == .failed
        }
    }
}

struct OperationHistoryView: View {
    @ObservedObject var model: ScanModel
    @Environment(\.dismiss) private var dismiss
    @State private var filter = HistoryFilter.all
    @State private var query = ""

    private var matching: [FileOperation] {
        model.operations.filter {
            filter.includes($0.state) &&
            (query.isEmpty || $0.source.path.localizedCaseInsensitiveContains(query))
        }
    }
    private func title(_ state: OperationState) -> String {
        switch state {
        case .prepared: return "中断记录 · 需要检查"
        case .trashed: return "已移入废纸篓"
        case .restoring: return "恢复中断 · 需要检查"
        case .restored: return "已恢复"
        case .failed: return "执行失败"
        }
    }
    private func color(_ state: OperationState) -> Color {
        switch state {
        case .trashed: return .blue
        case .restored: return DesktopStyle.accent
        default: return .orange
        }
    }
    private func message(_ text: String) -> String {
        switch text {
        case "Interrupted operation requires manual inspection": return "记录已中断，需要人工核对文件位置。"
        case "Recovered completed restoration": return "已核对：文件恢复完成。"
        case "Recovered interrupted trash operation": return "已核对：文件位于废纸篓。"
        default: return text
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath").font(.title2).foregroundStyle(DesktopStyle.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("操作历史").font(.title3.weight(.semibold))
                    Text("\(model.operations.count) 条记录 · \(model.operations.filter { $0.state == .trashed }.count) 项可恢复")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.planBusy { ProgressView().controlSize(.small) }
                Button(action: model.refreshHistory) { Image(systemName: "arrow.clockwise") }
                    .help("刷新历史").disabled(model.planBusy)
            }
            TextField("搜索文件路径", text: $query).textFieldStyle(.roundedBorder)
            if !model.batchSummaries.isEmpty {
                Menu("查看已存批次（\(model.batchSummaries.count)）") {
                    ForEach(model.batchSummaries) { batch in
                        Button("\(batch.createdAt.formatted()) · \(batch.state.title) · \(batch.counts.total) 项") {
                            dismiss(); model.openBatch(batch.id)
                        }
                    }
                }.disabled(model.planBusy)
            }
            if model.previewOnly {
                Label("界面验收数据 · 文件操作已禁用", systemImage: "testtube.2")
                    .font(.caption).foregroundStyle(.orange)
            }
            Picker("状态", selection: $filter) {
                ForEach(HistoryFilter.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).frame(width: 360)
            Divider()
            if matching.isEmpty {
                BlankState(title: model.planBusy ? "正在读取记录…" : (model.operations.isEmpty ? "暂无操作记录" : "没有匹配的记录"),
                           symbol: "clock.arrow.circlepath")
            } else {
                List(matching) { operation in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: operation.state == .restored ? "checkmark.circle" : "doc")
                            .foregroundStyle(color(operation.state)).font(.title3).frame(width: 26)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(URL(fileURLWithPath: operation.source.path).lastPathComponent)
                                .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(operation.source.path).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle).help(operation.source.path)
                            HStack {
                                Text(title(operation.state)).foregroundStyle(color(operation.state))
                                Text(operation.createdAt.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                            }.font(.caption)
                            if let path = operation.restoredPath, path != operation.source.path {
                                Text("恢复位置：" + path).font(.caption).textSelection(.enabled).lineLimit(2)
                            }
                            if let text = operation.message {
                                Text(message(text)).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }
                        Spacer(minLength: 10)
                        VStack(alignment: .trailing, spacing: 10) {
                            Text(DesktopStyle.bytes(operation.source.size)).font(.callout).monospacedDigit()
                            if operation.state == .trashed {
                                Button { model.restore(operation.id) } label: {
                                    Label("恢复", systemImage: "arrow.uturn.backward")
                                }.disabled(model.planBusy || model.previewOnly)
                            }
                        }
                    }.padding(.vertical, 8)
                }.listStyle(.inset)
            }
            Divider()
            if !model.planStatus.isEmpty {
                Text(model.planStatus).font(.footnote).textSelection(.enabled).lineLimit(3)
            }
            HStack {
                Text("\(matching.count) 条匹配").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.planBusy)
            }
        }.padding(24).frame(width: 840, height: 600).tint(DesktopStyle.accent)
        .interactiveDismissDisabled(model.planBusy)
    }
}
