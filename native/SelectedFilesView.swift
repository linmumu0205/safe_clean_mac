import SwiftUI
import AppKit

@MainActor
final class ReviewSession: ObservableObject {
    let source: FrozenReview
    @Published private(set) var plan: ReviewPlan?
    @Published private(set) var scope: ReviewScope?
    @Published private(set) var grants: Set<ReviewGroup.ID> = []
    @Published private(set) var stage = ""
    @Published private(set) var issue = ""
    @Published private(set) var notes: [String] = []
    @Published private(set) var checked: CheckedReview?
    private var token: ScanCancellation?
    private(set) var task: Task<Void, Never>?
    var busy: Bool { !stage.isEmpty }

    #if SAFE_CLEAN_UI_PREVIEW
    var simulateBlock = false
    #endif

    init(_ source: FrozenReview) { self.source = source }

    func cancel() {
        token?.cancel()
        token = nil
        stage = ""
        notes = []
        checked = nil
        issue = "已取消预检，未移动文件。"
    }

    func setGrant(_ id: ReviewGroup.ID, included: Bool, model: ScanModel) {
        guard id.risk == .personal, model.currentReview(source),
              plan?.summary.groups.contains(where: { $0.id == id }) == true else { return }
        if included { grants.insert(id) } else { grants.remove(id) }
        inspect(model)
    }

    func inspect(_ model: ScanModel) {
        cancel()
        guard model.currentReview(source) else { issue = ReviewError.stale.localizedDescription; return }
        let stop = ScanCancellation()
        token = stop
        scope = nil
        issue = ""
        stage = "正在汇总本次选择"
        let index = model.candidateIndex, apps = model.catalog
        let previous = task, source = self.source, grants = self.grants, cached = plan
        let preview = model.previewOnly
        #if SAFE_CLEAN_UI_PREVIEW
        let blocked = simulateBlock
        #endif
        task = Task {
            // Wait for a cancelled probe to release its journal lease, not for user input.
            await previous?.value
            guard token === stop else { return }
            defer { if token === stop { token = nil; stage = "" } }
            do {
                let (plan, scope) = try await Task.detached(priority: .userInitiated) {
                    let plan = try cached ?? ReviewPlan(source, index: index, stop: stop)
                    return (plan, try plan.scope(including: grants, stop: stop))
                }.value
                guard token === stop, model.currentReview(source) else { return }
                self.plan = plan
                self.scope = scope
                guard !scope.review.files.isEmpty else {
                    issue = "目前没有将移入的文件。可能含个人内容的分组默认保留。"
                    return
                }
                stage = "正在检查文件与操作记录"
                #if SAFE_CLEAN_UI_PREVIEW
                if preview {
                    try await Task.sleep(nanoseconds: 350_000_000)
                    if blocked { throw ReviewError.conflict }
                    guard token === stop, model.currentReview(source) else { return }
                    notes = ["模拟预检通过 · 未访问本机文件，实际移动已禁用。"]
                    return
                }
                #endif
                guard !preview else { return }
                let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
                let result = try await Task.detached(priority: .userInitiated) { [weak self] in
                    let executor = ScanModel.executor(respectExclusions: true, catalog: apps)
                    return try CheckedReview(scope, gate: Preflight(operations: .application, batches: .application),
                        policy: ScanModel.livePolicy(apps), roots: Set(executor.allowedRoots.map(\.path)),
                        running: running, stop: stop) { [weak self] phase in
                            Task { @MainActor in
                                if let self, self.token === stop { self.stage = phase }
                            }
                        }
                }.value
                guard token === stop, model.currentReview(source) else { return }
                notes = result.notes
                checked = result
            } catch {
                guard token === stop else { return }
                issue = "预检阻断：" + error.localizedDescription
            }
        }
    }
}

@MainActor
struct SelectedFilesView: View {
    @ObservedObject var model: ScanModel
    @StateObject private var session: ReviewSession
    @State private var details: ReviewGroup?
    @Environment(\.dismiss) private var dismiss
    #if SAFE_CLEAN_UI_PREVIEW
    @State private var simulateBlock = false
    #endif

    init(model: ScanModel) {
        self.model = model
        _session = StateObject(wrappedValue: ReviewSession(model.freeze()))
    }

    private var valid: Bool { model.currentReview(session.source) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("审查已选", systemImage: "checklist").font(.title2.bold())
                Spacer()
                Text("全部应用与页面 · 已选 \(session.source.files.count.formatted()) 项")
                    .foregroundStyle(.secondary)
            }
            if let summary = session.plan?.summary {
                if summary.personalCount > 0 {
                    Label("\(summary.personalCount) 项可能含个人内容，默认保留。仅为本次操作勾选需要纳入的分组。", systemImage: "hand.raised")
                        .font(.callout).foregroundStyle(.primary)
                }
                if summary.unknownCount > 0 {
                    Label("\(summary.unknownCount) 项用途待核对，已纳入本次清单。无法确认能否重建，请核对备份。", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(summary.groups) { group in
                            groupRow(group)
                            Divider()
                        }
                    }.padding(.horizontal, 12)
                }.background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            } else { Spacer() }
            status
            Divider()
            HStack(spacing: 12) {
                Button("返回修改") { session.cancel(); dismiss() }.keyboardShortcut(.defaultAction)
                #if SAFE_CLEAN_UI_PREVIEW
                Toggle("模拟阻断", isOn: $simulateBlock).onChange(of: simulateBlock) { value in
                    session.simulateBlock = value
                    session.inspect(model)
                }
                #endif
                if session.busy {
                    Button("取消预检") { session.cancel() }.keyboardShortcut(".", modifiers: [.command, .shift])
                } else {
                    Button("重新预检") { session.inspect(model) }.disabled(!valid)
                }
                Spacer(minLength: 4)
                if let scope = session.scope {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("将移入 \(scope.review.files.count.formatted()) 项 · \(DesktopStyle.bytes(scope.bytes))").fontWeight(.semibold)
                        Text("本次保留 \(session.source.files.count - scope.review.files.count) 项").font(.caption).foregroundStyle(.secondary)
                    }.monospacedDigit()
                }
                Button(role: .destructive) {
                    guard valid, let checked = session.checked, !session.busy, !model.previewOnly else { return }
                    model.clean(checked)
                    if model.batchActive { dismiss() }
                } label: {
                    Label("确认移入废纸篓", systemImage: "trash")
                }.buttonStyle(.borderedProminent).tint(.red)
                 .disabled(!valid || session.busy || session.checked == nil || model.previewOnly)
            }.controlSize(.large)
            Text("包括跨页和筛选外的选择。移入废纸篓不会立即释放空间。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(23).frame(width: 850, height: 600)
            .onExitCommand { session.cancel(); dismiss() }
            .sheet(item: $details) { group in
                VStack(alignment: .leading, spacing: 14) {
                    Text(group.name + " · " + group.id.risk.rawValue).font(.headline)
                    Text(group.id.risk.hint).foregroundStyle(.secondary)
                    Text(group.id.directory).textSelection(.enabled)
                    List(group.files, id: \.path) { file in
                        HStack {
                            Text(file.path).textSelection(.enabled)
                            Spacer()
                            Text(DesktopStyle.bytes(file.size)).fixedSize().monospacedDigit()
                        }.padding(.vertical, 4)
                    }
                    HStack {
                        Text("\(group.files.count.formatted()) 项 · \(DesktopStyle.bytes(group.bytes))")
                        Spacer()
                        Button("返回审查") { details = nil }.keyboardShortcut(.cancelAction)
                    }
                }.frame(width: 670, height: 430).padding(22)
            }
            .onAppear { session.inspect(model) }
            .onDisappear { session.cancel() }
            .onChange(of: valid) { if !$0 { session.cancel() } }
            .onChange(of: session.issue) { if !$0.isEmpty { DesktopStyle.announce($0) } }
            .onChange(of: session.notes) { if !$0.isEmpty { DesktopStyle.announce("预检完成，请核对本次移入范围") } }
            .onChange(of: session.stage) { DesktopStyle.announce($0) }
    }

    private func groupRow(_ group: ReviewGroup) -> some View {
        let id = group.id
        return HStack(spacing: 14) {
            Image(systemName: id.risk == .personal ? "hand.raised" : "folder")
                .font(.title3).foregroundStyle(DesktopStyle.accent)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(group.name).fontWeight(.medium).lineLimit(1)
                    Text(id.risk.rawValue).foregroundStyle(.secondary).fixedSize()
                }
                Text(id.directory).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle).help(id.directory).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(group.files.count.formatted()) 项 · \(DesktopStyle.bytes(group.bytes))").monospacedDigit()
                if id.risk == .personal {
                    Toggle("本次纳入", isOn: Binding(get: { session.grants.contains(id) },
                        set: { session.setGrant(id, included: $0, model: model) }))
                        .toggleStyle(.checkbox).disabled(!valid)
                        .accessibilityLabel("本次纳入可能含个人内容的 \(id.directory)，共 \(group.files.count) 项")
                }
            }.fixedSize()
            Button("查看明细") { details = group }
                .accessibilityLabel("查看明细：" + id.directory + "，" + id.risk.rawValue)
        }.padding(.vertical, 10)
    }

    @ViewBuilder private var status: some View {
        if !valid {
            Label(ReviewError.stale.localizedDescription, systemImage: "exclamationmark.triangle")
        } else if session.busy {
            HStack { ProgressView().controlSize(.small); Text(session.stage) }
        } else if !session.issue.isEmpty {
            Label(session.issue, systemImage: "exclamationmark.octagon").lineLimit(3).help(session.issue).textSelection(.enabled)
        } else if !session.notes.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(session.notes, id: \.self) { note in
                        Text(note).textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 96).font(.callout)
        }
    }
}
