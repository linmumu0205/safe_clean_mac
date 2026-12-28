import SwiftUI

struct ActionFailure: Identifiable, Sendable {
    let path: String
    let reason: String
    var id: String { path }
}

struct ActionReport: Identifiable, Sendable {
    let id = UUID()
    let moved: [String]
    let failures: [ActionFailure]
}

struct ActionReportView: View {
    let report: ActionReport
    var onDone: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: report.failures.isEmpty ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.title).foregroundStyle(report.failures.isEmpty ? DesktopStyle.accent : Color.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("处理结果").font(.title3.weight(.semibold))
                    Text("已移入废纸篓 \(report.moved.count) 项 · 未完成 \(report.failures.count) 项")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Divider()
            if report.failures.isEmpty {
                BlankState(title: "所选文件已移入废纸篓", symbol: "checkmark.shield")
            } else {
                List(report.failures) { failure in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(URL(fileURLWithPath: failure.path).lastPathComponent).font(.headline).lineLimit(1)
                        Text(failure.path).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                        Text(failure.reason).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                    }.padding(.vertical, 6)
                }
            }
            Divider()
            HStack {
                Text("移入废纸篓不会立即释放空间。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("完成") {
                    if let onDone { onDone() } else { dismiss() }
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 740, height: 480).tint(DesktopStyle.accent)
    }
}
