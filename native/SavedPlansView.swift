import SwiftUI

struct SavedPlansView: View {
    @ObservedObject var model: ScanModel
    @Environment(\.closeWorkspace) private var close
    @State private var selection: UUID?
    @State private var query = ""
    @State private var loading: UUID?

    private var canRefresh: Bool { loading == nil && !model.planBusy && !model.running && !model.storageBlocked }
    private func refresh() {
        guard canRefresh else { return }
        selection = nil
        model.refreshPlans()
    }

    var body: some View {
        let rows = model.savedPlans.filter {
            query.isEmpty || $0.id.uuidString.localizedCaseInsensitiveContains(query) ||
                $0.createdAt.formatted(date: .abbreviated, time: .shortened).localizedCaseInsensitiveContains(query)
        }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                WorkspaceHeading(symbol: "tray.full", title: "已保存 \(model.savedPlans.count) 个计划",
                    detail: "载入前会重新核验文件。载入后将替换扫描结果并清空当前选择。")
                if model.planBusy { ProgressView().controlSize(.small) }
                #if SAFE_CLEAN_UI_PREVIEW
                Text("模拟刷新 \(model.previewRefreshes)").font(.caption)
                #endif
                Button(action: refresh) { Label("刷新", systemImage: "arrow.clockwise") }
                    .disabled(!canRefresh).help("刷新计划 (Command+R)")
            }
            WorkspaceSearch(prompt: "搜索日期或计划 ID", text: $query).disabled(loading != nil)
            if rows.isEmpty {
                BlankState(title: model.planBusy ? "正在读取计划…" : (query.isEmpty ? "暂无保存的计划" : "没有匹配的计划"), symbol: "tray")
            } else {
                List(rows, selection: $selection) { plan in
                    HStack(spacing: 12) {
                        Image(systemName: plan.partial ? "doc.badge.clock" : "doc.text")
                            .foregroundStyle(plan.partial ? Color.orange : DesktopStyle.accent).frame(width: 26)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(plan.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 13, weight: .semibold))
                            Text("\(plan.days) 天阈值 · " + (plan.partial ? "部分扫描结果" : "完整扫描结果"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(String(plan.id.uuidString.prefix(8))).font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary).help(plan.id.uuidString)
                    }.padding(.vertical, 8).tag(plan.id)
                }.workspaceList().disabled(model.planBusy)
            }
            Divider()
            if !model.planStatus.isEmpty {
                Text(model.planStatus).font(.footnote).textSelection(.enabled).lineLimit(3)
            }
            HStack {
                Text("匹配 \(rows.count) / \(model.savedPlans.count) 个计划").monospacedDigit()
                Spacer()
                Button {
                    loading = selection
                } label: {
                    Label("核验并载入", systemImage: "checkmark.shield")
                }.buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(!rows.contains { $0.id == selection } || model.planBusy || model.previewOnly)
            }
        }.padding(20).windowCommands(escape: close, refresh: refresh)
            .onChange(of: query) { _ in selection = nil }
            .task(id: loading) {
                guard let id = loading else { return }
                if await model.reviewSavedPlan(id) { close() }
                loading = nil
            }
    }
}
