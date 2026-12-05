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
    let entries: [CoverageEntry]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("扫描覆盖详情").font(.title2)
            Text("无法访问、未完成或发现失败的区域大小未知；不作为零字节统计。Containers 发现失败时，未发现的区域数量也未知。")
                .font(.callout).foregroundStyle(.secondary)
            List(entries) { entry in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(entry.discovery ? "Containers 区域发现" : DesktopStyle.name(entry.id))
                        Spacer()
                        Text(entry.status.title).foregroundStyle(entry.status == .completed ? Color.secondary : Color.orange)
                    }
                    Text(entry.path).font(.caption).textSelection(.enabled)
                    if !entry.reason.isEmpty { Text(entry.reason).font(.caption).foregroundStyle(.secondary) }
                }.padding(.vertical, 4)
            }
            HStack { Spacer(); Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 760, height: 520)
    }
}
