import SwiftUI

struct SavedPlansView: View {
    @ObservedObject var model: ScanModel
    @Environment(\.dismiss) private var dismiss
    @State private var selection: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "tray.full").font(.title2).foregroundStyle(DesktopStyle.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("已存扫描计划").font(.title3.weight(.semibold))
                    Text("\(model.savedPlans.count) 个计划").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.planBusy { ProgressView().controlSize(.small) }
                Button(action: model.refreshPlans) { Image(systemName: "arrow.clockwise") }
                    .help("刷新计划").disabled(model.planBusy)
            }
            Divider()
            if model.savedPlans.isEmpty {
                BlankState(title: model.planBusy ? "正在读取计划…" : "暂无保存的计划", symbol: "tray")
            } else {
                List(model.savedPlans, selection: $selection) { plan in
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
                            .foregroundStyle(.secondary)
                    }.padding(.vertical, 8).tag(plan.id)
                }.listStyle(.inset).disabled(model.planBusy)
            }
            Divider()
            if !model.planStatus.isEmpty {
                Text(model.planStatus).font(.footnote).textSelection(.enabled).lineLimit(3)
            }
            HStack {
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.planBusy)
                Spacer()
                Button {
                    if let selection {
                        Task { if await model.reviewSavedPlan(selection) { dismiss() } }
                    }
                } label: {
                    Label("核验并载入", systemImage: "checkmark.shield")
                }.buttonStyle(.borderedProminent).disabled(selection == nil || model.planBusy || model.previewOnly)
            }
        }.padding(24).frame(width: 760, height: 540).tint(DesktopStyle.accent)
        .interactiveDismissDisabled(model.planBusy)
    }
}
