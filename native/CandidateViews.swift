import SwiftUI
import AppKit

struct ApplicationResultsView: View {
    @ObservedObject var model: ScanModel
    let category: ScanCategory
    let query: String
    let open: (AreaResult) -> Void

    private var groups: [AreaResult] {
        let rows = category == .all ? model.candidateIndex.groups : model.candidateIndex.categoryGroups[category.rawValue] ?? []
        return rows.filter { query.isEmpty || model.title(for: $0).localizedCaseInsensitiveContains(query) ||
            $0.id.localizedCaseInsensitiveContains(query) || $0.sourceRoots.contains { $0.localizedCaseInsensitiveContains(query) } }
    }
    var body: some View {
        if groups.isEmpty {
            BlankState(title: model.planBusy ? "正在整理应用归属…" : "没有匹配的应用候选", symbol: "app.dashed")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(groups) { group in
                        HStack(spacing: 14) {
                            Image(systemName: group.id == "application:unknown" ? "questionmark.app" : "app")
                                .font(.title2).foregroundStyle(DesktopStyle.accent).frame(width: 38)
                            Button { open(group) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(model.title(for: group)).font(.headline).lineLimit(1)
                                    Text(group.id == "application:unknown" ? "信息不足，不代表可删除的残留" : String(group.id.dropFirst("application:".count)))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    Text("\(group.sourceRootCount) 个区域 · 归属识别不等于清理安全证明")
                                        .font(.caption2).foregroundStyle(.secondary)
                                    if group.incomplete { Text("部分结果").font(.caption2).foregroundStyle(.orange) }
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            VStack(alignment: .trailing, spacing: 5) {
                                Text(DesktopStyle.bytes(group.bytes)).font(.headline).monospacedDigit()
                                Text("\(group.eligible) 个候选文件").font(.caption).foregroundStyle(.secondary)
                            }
                            if let first = group.candidates.first, let owner = model.candidateIndex.contexts[first.path]?.owner {
                                Button("忽略应用") { model.ignoreApplication(owner) }.controlSize(.small).disabled(!model.policyError.isEmpty || model.storageBlocked)
                            }
                            Button { open(group) } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain)
                        }.padding(.vertical, 16).disabled(model.planBusy)
                        Divider()
                    }
                }.padding(.horizontal, 24)
            }
        }
    }
}

struct CandidateActionsView: View {
    let file: FileSnapshot
    @ObservedObject var model: ScanModel
    @State private var explanation = false
    var body: some View {
        Button("说明与操作") { explanation = true }.buttonStyle(.bordered).controlSize(.regular).disabled(model.planBusy)
            .accessibilityLabel("说明与操作：" + URL(fileURLWithPath: file.path).lastPathComponent)
            .sheet(isPresented: $explanation) {
                VStack(alignment: .leading, spacing: 18) {
                    CandidateExplanationView(file: file, model: model)
                    Text(file.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Divider()
                    HStack {
                        if let owner = model.candidateIndex.contexts[file.path]?.owner {
                            Button("以后忽略此应用") { explanation = false; model.ignoreApplication(owner) }
                                .disabled(!model.policyError.isEmpty || model.storageBlocked)
                        }
                        Button("忽略所在子目录") { explanation = false; model.ignoreParent(of: file) }
                            .disabled(!model.policyError.isEmpty || model.storageBlocked || URL(fileURLWithPath: file.path).deletingLastPathComponent().path == file.root)
                    }
                    HStack {
                        Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) }
                        Button("复制完整路径") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(file.path, forType: .string) }
                        Spacer()
                        Button("关闭") { explanation = false }.keyboardShortcut(.cancelAction)
                    }
                }.padding(24).frame(width: 610).fixedSize(horizontal: false, vertical: true).tint(DesktopStyle.accent)
            }
    }
}

struct CandidateExplanationView: View {
    let file: FileSnapshot
    @ObservedObject var model: ScanModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let risk = model.candidateIndex.riskFor(file)
            Label(risk.rawValue + " · 风险规则 v\(ReviewRisk.version)", systemImage: risk.needsAttention ? "exclamationmark.triangle" : "info.circle").font(.headline)
            Text(risk.hint + " 未读取内容，名称和目录不能证明可删除。")
            if let context = model.candidateIndex.contexts[file.path] {
                Text(context.owner?.name ?? "归属未确认").font(.title3)
                Text(context.confidence).font(.caption).foregroundStyle(DesktopStyle.accent)
                Text(context.evidence).font(.callout)
                Divider()
                Text(context.explanation.purpose).font(.subheadline.weight(.semibold))
                Text(context.explanation.eligibility(days: model.scanDays)).font(.callout)
                Text("处理影响：" + context.explanation.impact).font(.callout)
                Text(context.explanation.recommendation).font(.caption).foregroundStyle(.secondary)
                Text("规则 \(context.explanation.ruleID) · v\(context.explanation.version)").font(.caption2).foregroundStyle(.secondary)
            } else { Text("候选已不在当前可处理结果中，请重新核对。").foregroundStyle(.secondary) }
        }.textSelection(.enabled)
    }
}

struct IgnoreManagementView: View {
    @ObservedObject var model: ScanModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private var apps: [String] { model.ignorePolicy.applicationIDs.sorted().filter {
        query.isEmpty || $0.localizedCaseInsensitiveContains(query) || (model.catalog[$0]?.name.localizedCaseInsensitiveContains(query) ?? false)
    } }
    private var directories: [IgnoredDirectory] { model.ignorePolicy.directories.filter {
        query.isEmpty || $0.path.localizedCaseInsensitiveContains(query)
    } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("忽略列表", systemImage: "eye.slash").font(.title3.weight(.semibold))
            Text("立即保护当前结果、旧选择与已存计划；不阻止恢复既往文件。").font(.caption).foregroundStyle(.secondary)
            TextField("搜索应用标识或目录", text: $query).textFieldStyle(.roundedBorder)
            if !model.policyError.isEmpty {
                Label(model.policyError, systemImage: "exclamationmark.shield").foregroundStyle(.orange)
                Button("重新载入配置") { model.refreshCandidates() }
            }
            if apps.isEmpty && directories.isEmpty && model.excludedAreas.isEmpty {
                BlankState(title: query.isEmpty ? "暂无忽略规则" : "没有匹配规则", symbol: "eye.slash")
            } else {
                List {
                    Section("应用") {
                        ForEach(apps, id: \.self) { id in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(model.catalog[id]?.name ?? id)
                                    Text(id).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("移除忽略") { model.changeIgnore { $0.applicationIDs.remove(id) } }
                            }.padding(.vertical, 4)
                        }
                    }
                    Section("子目录") {
                        ForEach(directories) { item in
                            HStack {
                                Text(item.path).font(.caption).lineLimit(2).help(item.path)
                                Spacer()
                                Button("移除忽略") { model.changeIgnore { $0.directories.removeAll { $0 == item } } }
                            }.padding(.vertical, 4)
                        }
                    }
                    Section("既有区域排除 · 在扫描范围中管理") {
                        ForEach(model.excludedAreas.sorted().filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) {
                            Text($0).font(.caption)
                        }
                    }
                }.disabled(model.planBusy || !model.policyError.isEmpty)
            }
            Text("移除忽略不会自动选择或清理文件。尚未扫描的项目需要重新扫描。").font(.caption).foregroundStyle(.secondary)
            HStack {
                if model.planBusy { ProgressView().controlSize(.small) }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.planBusy)
            }
        }.padding(24).frame(width: 800, height: 570).tint(DesktopStyle.accent)
    }
}
