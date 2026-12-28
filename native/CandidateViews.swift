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

struct CandidateInspector: View {
    let file: FileSnapshot
    @ObservedObject var model: ScanModel
    let canChangePolicy: Bool
    let close: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("文件详情", systemImage: "info.circle").font(.headline)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 22, height: 22)
                }.buttonStyle(.plain).help("收起文件详情 (Esc)").accessibilityLabel("收起文件详情")
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text((file.path as NSString).lastPathComponent).font(.headline).textSelection(.enabled)
                    Text(file.path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Text("逻辑大小：" + DesktopStyle.bytes(file.size)).monospacedDigit()
                    HStack {
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) } label: {
                            Label("Finder", systemImage: "folder")
                        }.disabled(model.previewOnly).help("在 Finder 中显示")
                        Button(copied ? "已复制" : "复制完整路径") {
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(file.path, forType: .string)
                        }
                    }
                    Divider()
                    CandidateExplanationView(file: file, model: model)
                    Divider()
                    Text("忽略后将从当前候选和已选中移除，不会移动文件。")
                        .font(.caption).foregroundStyle(.secondary)
                    Group {
                        if let owner = model.candidateIndex.contexts[file.path]?.owner {
                            Button("以后忽略此应用") { close(); model.ignoreApplication(owner) }
                        }
                        Button("忽略所在子目录") { close(); model.ignoreParent(of: file) }
                            .disabled(file.parentPath == file.root)
                    }.disabled(!canChangePolicy)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 6)
            }
        }.padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(nsColor: .separatorColor)))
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
    @Environment(\.closeWorkspace) private var close
    @State private var query = ""
    private var apps: [String] { model.ignorePolicy.applicationIDs.sorted().filter {
        query.isEmpty || $0.localizedCaseInsensitiveContains(query) || (model.catalog[$0]?.name.localizedCaseInsensitiveContains(query) ?? false)
    } }
    private var directories: [IgnoredDirectory] { model.ignorePolicy.directories.filter {
        query.isEmpty || $0.path.localizedCaseInsensitiveContains(query)
    } }
    var body: some View {
        let excluded = model.excludedAreas.sorted().filter {
            query.isEmpty || $0.localizedCaseInsensitiveContains(query) ||
                DesktopStyle.name($0).localizedCaseInsensitiveContains(query)
        }
        let matchedApps = apps, matchedDirectories = directories
        let count = matchedApps.count + matchedDirectories.count + excluded.count
        VStack(alignment: .leading, spacing: 14) {
            WorkspaceHeading(symbol: "eye.slash",
                title: "\(model.ignorePolicy.applicationIDs.count) 个应用 · \(model.ignorePolicy.directories.count) 个子目录 · \(model.excludedAreas.count) 个区域",
                detail: "对当前结果、已有选择与已存计划即时生效，不影响历史文件恢复。")
            WorkspaceSearch(prompt: "搜索应用、子目录或排除的区域", text: $query)
            if !model.policyError.isEmpty {
                Label(model.policyError, systemImage: "exclamationmark.shield").foregroundStyle(.orange)
                Button("重新载入配置") { model.refreshCandidates() }
            }
            if count == 0 {
                BlankState(title: query.isEmpty ? "暂无忽略规则" : "没有匹配规则", symbol: "eye.slash")
            } else {
                List {
                    if !matchedApps.isEmpty {
                        Section("应用") {
                            ForEach(matchedApps, id: \.self) { id in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(model.catalog[id]?.name ?? id)
                                        Text(id).font(.caption).foregroundStyle(.secondary)
                                    }.lineLimit(1).truncationMode(.middle).help(id)
                                    Spacer()
                                    Button("移除忽略") { model.changeIgnore { $0.applicationIDs.remove(id) } }
                                        .accessibilityLabel("移除应用忽略：" + id)
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                    if !matchedDirectories.isEmpty {
                        Section("子目录") {
                            ForEach(matchedDirectories) { item in
                                HStack {
                                    Text(item.path).font(.callout).lineLimit(2).truncationMode(.middle).help(item.path)
                                    Spacer()
                                    Button("移除忽略") { model.changeIgnore { $0.directories.removeAll { $0 == item } } }
                                        .accessibilityLabel("移除目录忽略：" + item.path)
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                    if !excluded.isEmpty {
                        Section("已排除的区域 · 在扫描范围中管理") {
                            ForEach(excluded, id: \.self) {
                                Text($0).font(.callout).textSelection(.enabled)
                            }
                        }
                    }
                }.workspaceList().disabled(model.planBusy || !model.policyError.isEmpty)
            }
            HStack {
                Text("匹配 \(count) 项").monospacedDigit()
                if model.planBusy { ProgressView().controlSize(.small) }
                Spacer()
                Text("移除忽略不会自动选择或清理文件。").font(.callout).foregroundStyle(.secondary)
            }
        }.padding(20).windowCommands(escape: close)
    }
}
