import SwiftUI
import AppKit

@MainActor
struct SelectedFilesView: View {
    @ObservedObject var model: ScanModel
    @State private var review: FrozenReview
    @State private var summary: ReviewSummary?
    @State private var notes: [String] = []
    @State private var stage = ""
    @State private var issue = ""
    @State private var acknowledged = false
    #if SAFE_CLEAN_UI_PREVIEW
    @State private var simulateBlock = false
    #endif
    @State private var token: ScanCancellation?
    @Environment(\.dismiss) private var dismiss

    init(model: ScanModel) {
        self.model = model
        _review = State(initialValue: model.freeze())
    }

    private var valid: Bool { model.currentReview(review) }
    private var ready: Bool {
        guard let summary, !notes.isEmpty, token == nil, valid else { return false }
        return summary.manual == 0 || acknowledged
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("完整已选清单 · \(review.files.count) 项", systemImage: "checklist").font(.title2.bold())
            Text("包含其他页和筛选外的选择。移入废纸篓不会立即释放空间。")
            List {
                if let summary {
                    Section("应用与用途 · 逻辑大小") {
                        ForEach(summary.groups.keys.sorted(), id: \.self) { key in
                            if let total = summary.groups[key] {
                                HStack {
                                    Text(key)
                                    Spacer()
                                    Text("\(total.count) 项 · \(DesktopStyle.bytes(total.bytes))").monospacedDigit()
                                }
                            }
                        }
                    }
                }
                Section("原始文件与影响") {
                    ForEach(review.files, id: \.path) { file in
                        let risk = model.candidateIndex.riskFor(file)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.path).textSelection(.enabled)
                            Text(risk.rawValue + " · " + risk.hint + " · " + DesktopStyle.bytes(file.size))
                                .font(.callout).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                }
            }
            if !valid {
                Label(ReviewError.stale.localizedDescription, systemImage: "exclamationmark.triangle")
            } else if token != nil {
                HStack { ProgressView().controlSize(.small); Text(stage) }
            } else if !issue.isEmpty {
                Label(issue, systemImage: "exclamationmark.octagon").lineLimit(3).help(issue).textSelection(.enabled)
            } else if let summary, !notes.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(notes, id: \.self) { Text($0).textSelection(.enabled) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 108)
                if summary.manual > 0 {
                    Toggle("我已逐项核对 \(summary.manual) 项用途不明或需关注的文件，并了解移除影响", isOn: $acknowledged)
                }
            }
            Divider()
            HStack {
                Button("返回检查") { cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                #if SAFE_CLEAN_UI_PREVIEW
                Toggle("模拟阻断", isOn: $simulateBlock).onChange(of: simulateBlock) { _ in cancel() }
                #endif
                if token != nil {
                    Button("取消预检") { cancel() }.keyboardShortcut(".", modifiers: [.command, .shift])
                } else {
                    Button(notes.isEmpty ? "开始预检" : "重新预检") { inspect() }.keyboardShortcut("p", modifiers: [.command, .shift]).disabled(!valid)
                    Button("继续确认（\(review.files.count) 项）") { confirmMove() }
                        .buttonStyle(.borderedProminent).disabled(!ready)
                }
            }
        }.padding(24).frame(width: 820, height: 600)
            .onChange(of: issue) { value in
                if !value.isEmpty { DesktopStyle.announce(value.hasPrefix("已取消") ? "预检已取消" : "预检未通过，请查看提示") }
            }
            .onChange(of: notes) { value in
                if !value.isEmpty { DesktopStyle.announce("预检完成，\(summary?.manual ?? 0) 项需逐项核对，请阅读检查报告") }
            }
            .onChange(of: stage) { DesktopStyle.announce($0) }
            .onDisappear { token?.cancel() }
    }

    private func cancel() {
        token?.cancel()
        token = nil
        notes = []
        issue = "已取消预检，未移动文件。"
    }

    private func inspect() {
        guard valid, token == nil else { return }
        let stop = ScanCancellation()
        token = stop
        stage = "汇总应用与风险"
        issue = ""
        acknowledged = false
        notes = []
        let apps = model.catalog, index = model.candidateIndex, frozen = review
        let preview = model.previewOnly
        let running = preview ? Set<String>() : Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        Task {
            defer { if token === stop { token = nil } }
            do {
                #if SAFE_CLEAN_UI_PREVIEW
                try await Task.sleep(nanoseconds: 800_000_000)
                if simulateBlock { throw ReviewError.conflict }
                #endif
                let (totals, messages) = try await Task.detached {
                    let totals = try ReviewSummary.build(frozen.files, index: index, stop: stop)
                    if preview { return (totals, ["仅演示预检结果，未访问真实数据，文件操作禁用。"]) }
                    let executor = ScanModel.executor(respectExclusions: true, catalog: apps)
                    let report = try Preflight(operations: .application, batches: .application)
                        .inspect(frozen, policy: ScanModel.livePolicy(apps), roots: Set(executor.allowedRoots.map(\.path)), stop: stop) { phase in
                            Task { @MainActor in if token === stop { stage = phase } }
                        }
                    return (totals, report + [totals.runningWarning(running)])
                }.value
                guard token === stop, valid else { return }
                summary = totals
                notes = messages
            } catch {
                guard token === stop else { return }
                issue = "预检阻断：" + error.localizedDescription
            }
        }
    }

    private func confirmMove() {
        guard ready else { return }
        let alert = NSAlert()
        alert.messageText = "确认移入废纸篓（\(review.files.count) 项）？"
        alert.informativeText = "移入废纸篓不会立即释放空间。执行时仍核验身份、范围和忽略规则。Return 或 Escape 返回检查。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "返回检查").keyEquivalent = "\r"
        let move = alert.addButton(withTitle: "移入废纸篓（\(review.files.count) 项）")
        move.hasDestructiveAction = true
        move.keyEquivalent = ""
        move.isEnabled = !model.previewOnly
        guard alert.runCancellableModal() == .alertSecondButtonReturn, ready else { return }
        model.clean(review)
        dismiss()
    }
}
