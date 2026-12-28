import SwiftUI

struct CoverageBand: View {
    let entries: [CoverageEntry]
    let details: () -> Void

    private var summary: String {
        let regions = entries.filter { !$0.discovery }
        let done = regions.filter { $0.status == .completed }.count
        let ignored = regions.filter { $0.status == .ignored }.count
        let restricted = regions.filter { [.denied, .redirected].contains($0.status) }.count
        let unfinished = regions.filter { [.pending, .scanning, .partial, .cancelled].contains($0.status) }.count
        let missing = regions.filter { $0.status == .missing }.count
        let unknown = entries.contains { [.unknown, .discoveryFailed].contains($0.status) || ($0.discovery && $0.status == .redirected) }
        return "完成 \(done) · 忽略 \(ignored) · 受限 \(restricted) · 未完成 \(unfinished) · 缺失 \(missing)" + (unknown ? " · 覆盖范围未确认" : "")
    }

    var body: some View {
        HStack {
            Label(summary, systemImage: "info.circle").font(.caption)
            Spacer()
            Button("覆盖详情", action: details).buttonStyle(.link)
        }.padding(10).background(DesktopStyle.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct CoverageDetailsView: View {
    @ObservedObject var model: ScanModel
    @Environment(\.closeWorkspace) private var close
    @State private var query = ""
    @State private var onlyAttention = false

    var body: some View {
        let items = model.coverage.filter { entry in
            (!onlyAttention || ![.completed, .ignored].contains(entry.status)) &&
                (query.isEmpty || entry.path.localizedCaseInsensitiveContains(query) ||
                 DesktopStyle.name(entry.id).localizedCaseInsensitiveContains(query) ||
                 entry.status.title.localizedCaseInsensitiveContains(query))
        }
        VStack(alignment: .leading, spacing: 14) {
            WorkspaceHeading(symbol: "square.grid.2x2",
                title: model.running ? "正在扫描" : "已完成 \(model.coverage.filter { $0.status == .completed && !$0.discovery }.count) 个区域",
                detail: "未完成或无法访问的区域大小未知，不按零字节计算。发现失败时，区域数量也可能未知。")
            HStack(spacing: 16) {
                WorkspaceSearch(prompt: "搜索区域、路径或状态", text: $query)
                Toggle("排除完成和已忽略", isOn: $onlyAttention).toggleStyle(.switch)
            }
            if items.isEmpty {
                BlankState(title: "没有匹配的区域", symbol: "magnifyingglass")
            } else {
                List(items) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(entry.discovery ? "Containers 区域发现" : DesktopStyle.name(entry.id))
                                .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(entry.status.title).fixedSize()
                                .foregroundStyle(entry.status == .completed ? DesktopStyle.accent : Color.primary)
                        }
                        if !entry.path.isEmpty {
                            Text(entry.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        if !entry.reason.isEmpty { Text(entry.reason).font(.callout).textSelection(.enabled) }
                    }.padding(.vertical, 5)
                }.workspaceList()
            }
            HStack {
                Text("匹配 \(items.count) / \(model.coverage.count) 条").monospacedDigit()
                Spacer()
                Button("重置筛选") { query = ""; onlyAttention = false }
                    .disabled(query.isEmpty && !onlyAttention)
            }
        }.padding(20).windowCommands(escape: close)
    }
}
