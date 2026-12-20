import SwiftUI

struct BatchExecutionView: View {
    @ObservedObject var model: ScanModel
    @State private var details = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(model.batchActive ? (model.batchStopping ? "正在停止，等待当前文件安全收尾" : "正在处理本批次") :
                    (model.batchReport?.header.state.title ?? "批次准备失败"),
                  systemImage: model.batchReport?.header.state == .completed ? "checkmark.circle" : "info.circle")
                .font(.title3.weight(.semibold))
            if let event = model.batchProgress {
                let counts = event.counts
                Text("批次 \(event.id.uuidString)").font(.caption).textSelection(.enabled)
                Text("当前阶段：" + (model.restoringBatch && event.stage == .moving ? "原位恢复" : event.stage.title))
                ProgressView(value: Double(counts.processed), total: Double(max(1, counts.total)))
                    .progressViewStyle(BatchProgressStyle())
                    .accessibilityLabel("本批次处理进度")
                    .accessibilityValue("\(counts.processed) / \(counts.total)")
                Text("已处理 \(counts.processed) / \(counts.total) 项").monospacedDigit()
                Text("成功 \(counts.moved) · 跳过 \(counts.skipped) · 失败 \(counts.failed) · 未处理 \(counts.pending) · 执行中 \(counts.inFlight) · 需核对 \(counts.attention)")
                    .font(.callout).monospacedDigit()
                Text(event.path).font(.caption).lineLimit(2).truncationMode(.middle).help(event.path)
                if !model.batchActive, counts.moved == 0, model.batchReport?.header.state == .partial {
                    Text("没有已确认成功移动的文件。请查看逐项原因；需核对项不代表移动失败。").foregroundStyle(.orange)
                }
            } else if model.batchActive { ProgressView("正在准备批次，尚未开始文件移动") }
            if !model.batchError.isEmpty { Text(model.batchError).foregroundStyle(.orange).textSelection(.enabled) }
            if let report = model.batchReport, !report.header.message.isEmpty {
                Text(report.header.message).foregroundStyle(.orange).textSelection(.enabled)
            }
            Text(model.restoringBatch ? "停止只阻止后续恢复，不会撤销已恢复项。请在历史与恢复中核对。" : "停止只阻止后续文件，当前文件完成核验和日志提交后收尾。停止不是撤销，不会自动恢复已移动文件。")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            HStack {
                if model.batchReport != nil { Button("逐项结果与关联日志") { details = true } }
                Spacer()
                if !model.batchActive {
                    Button("返回扫描结果") { model.batchReport = nil; model.batchProgress = nil; model.batchError = "" }
                }
            }
        }.padding(24)
        .sheet(isPresented: $details) {
            if let report = model.batchReport { BatchItemsView(report: report, readJournals: !model.previewOnly) }
        }
    }
}

private struct BatchProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { geometry in
            let fraction = min(1, max(0, configuration.fractionCompleted ?? 0))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.16))
                Capsule().fill(DesktopStyle.accent).frame(width: geometry.size.width * fraction)
            }
        }.frame(height: 6)
    }
}

struct BatchItemsView: View {
    let report: BatchReport
    private let outcomes: [UUID: BatchOutcome]
    private let readJournals: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var operations: [UUID: FileOperation] = [:]
    @State private var error = ""
    init(report: BatchReport, readJournals: Bool = true) {
        self.report = report
        self.readJournals = readJournals
        outcomes = Dictionary(uniqueKeysWithValues: report.outcomes.map { ($0.id, $0) })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(report.manifest.restoring ? "本批次恢复结果" : "本批次清理结果").font(.title2)
            Text("文件操作 ID 与逐项 ID 相同，可在操作历史中核对或恢复；不会自动重试。").font(.caption)
            List(report.manifest.files) { file in
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.source.path).font(.caption).textSelection(.enabled)
                    Text("\(report.manifest.restoring && outcomes[file.id]?.state == .moved ? "已恢复" : outcomes[file.id]?.state.title ?? "未处理") · \(file.id.uuidString)").font(.caption2).textSelection(.enabled)
                    if let reason = outcomes[file.id]?.reason, !reason.isEmpty { Text(reason).font(.caption).foregroundStyle(.orange) }
                    if let operation = operations[file.id] {
                        Text("关联操作日志：\(operation.state.rawValue)").font(.caption)
                        if let destination = operation.trashPath { Text("记录的废纸篓路径：" + destination).font(.caption2).textSelection(.enabled) }
                        if let message = operation.message { Text(DesktopStyle.operationReason(message)).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            Text(error.isEmpty ? "已载入本批次关联的 \(operations.count) 条文件操作日志。" : error).font(.caption)
            HStack { Spacer(); Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 820, height: 560)
        .task {
            guard readJournals else { error = "只读合成夹具，未访问本机操作记录。"; return }
            let ids = Set(report.manifest.files.map(\.id))
            do {
                operations = try await Task.detached {
                    let records = try OperationStore.application.recent().filter { ids.contains($0.id) }
                    return Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
                }.value
            } catch { self.error = "关联日志读取失败：" + error.localizedDescription }
        }
    }
}
