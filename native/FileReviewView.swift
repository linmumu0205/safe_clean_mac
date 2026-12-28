import SwiftUI
import AppKit

private struct ScopeCheckbox: NSViewRepresentable {
    let label: String
    let count: Int
    let total: Int
    let action: (Bool) -> Void
    @Environment(\.isEnabled) private var enabled

    final class Coordinator: NSObject {
        var onPress: (() -> Void)?
        @objc func press() { onPress?() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(checkboxWithTitle: "", target: context.coordinator, action: #selector(Coordinator.press))
        button.allowsMixedState = true
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        let all = count == total && total > 0
        button.state = count == 0 ? .off : all ? .on : .mixed
        button.setAccessibilityLabel(label + "，已选 \(count) / \(total)")
        button.isEnabled = enabled && total > 0
        context.coordinator.onPress = { action(!all) }
    }
}

struct FileReviewView: View {
    let area: AreaResult
    @ObservedObject var model: ScanModel
    @StateObject private var list = FileQueryModel()
    @Environment(\.closeWorkspace) private var close
    @AppStorage("review.sort") private var savedSort = "size"
    @AppStorage("review.pageSize") private var savedSize = 50
    @AppStorage("review.grouped") private var grouped = true
    @State private var query = ""
    @State private var pageDraft = "1"
    @State private var expanded = Set<String>()
    @State private var confirm = false
    @State private var clearAll = false
    @State private var inspected: FileSnapshot?
    @FocusState private var editingPage: Bool

    private var sort: FileQuerySort { FileQuerySort(rawValue: savedSort) ?? .size }
    private var selected: Set<String> { model.selectedPaths }
    private var current: Bool {
        list.isCurrent(query, sort: sort, policy: model.policyRevision) && !model.planBusy &&
        !model.running && !model.storageBlocked && model.policyError.isEmpty
    }
    private var allPage: Bool { !list.visible.isEmpty && list.pageSelectedCount == list.visible.count }

    private func resetDirectories() {
        // A page containing just one directory shouldn't require another click to see any files.
        expanded = grouped && list.directories.count == 1 ? Set(list.directories.map(\.id)) : []
        inspected = nil
    }

    var body: some View {
        GeometryReader { bounds in
            let narrow = bounds.size.width < 890
            let covered = narrow && inspected != nil
            VStack(alignment: .leading, spacing: 10) {
                header
                selectionBar.disabled(covered)
                HStack(spacing: 12) {
                    fileList
                        .disabled(covered)
                        .accessibilityHidden(covered)
                        .opacity(covered ? 0 : 1)
                        .overlay {
                            if narrow, let inspected { inspector(inspected) }
                        }
                    if !narrow, let inspected {
                        inspector(inspected).frame(width: min(360, bounds.size.width * 0.32))
                    }
                }
                pagination.disabled(covered)
                Divider()
                footer
            }
            .windowCommands(escape: {
                if inspected != nil { inspected = nil } else { close() }
            }, selectAll: covered ? nil : { apply(list.selectingMatches(selected)) },
               undo: covered ? nil : { apply(list.undo(selected)) })
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .onAppear { list.setPageSize([50, 100, 200].contains(savedSize) ? savedSize : 50) }
        .onChange(of: savedSize) { list.setPageSize($0) }
        .onChange(of: grouped) { _ in list.clearAnchor(); resetDirectories() }
        .onChange(of: model.selectedPaths) { list.updateSelection($0) }
        .onChange(of: list.loading) { loading in
            if !loading {
                list.updateSelection(selected)
                if list.pageSize != savedSize { list.setPageSize(savedSize) }
                resetDirectories()
            }
        }
        .onChange(of: list.page) { pageDraft = String($0); resetDirectories() }
        .onChange(of: list.pageSize) { _ in resetDirectories() }
        .task(id: query + "|" + savedSort + "|" + model.policyRevision.uuidString) {
            guard !Task.isCancelled else { return }
            reload()
        }
        .onDisappear { list.cancel() }
        .sheet(isPresented: $confirm) { SelectedFilesView(model: model) }
        .alert("清除所有应用、所有页和筛选外的选择？", isPresented: $clearAll) {
            Button("取消", role: .cancel) {}
            Button("清除全部选择", role: .destructive) { apply(list.clear(selected)) }
        }
    }

    private func inspector(_ file: FileSnapshot) -> some View {
        CandidateInspector(file: file, model: model, canChangePolicy: current) { inspected = nil }
            .id(file.path)
    }

    private func reload() {
        expanded = []
        inspected = nil
        list.submit(files: area.candidates, allowed: model.activePaths, revision: model.policyRevision,
                    text: query, sort: sort)
    }

    private func apply(_ next: @autoclosure () -> Set<String>) {
        guard current, !confirm else { return }
        editingPage = false
        let updated = next()
        guard updated != selected else { return }
        model.selectedPaths = updated
        list.updateSelection(updated)
        DesktopStyle.announce("本页已选 \(list.pageSelectedCount) 项，全局已选 \(updated.count) 项")
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                WorkspaceHeading(symbol: area.path.isEmpty ? "app" : DesktopStyle.symbol(area.id),
                                 title: model.title(for: area),
                                 detail: area.path.isEmpty ? "按应用汇总 · 来自 \(area.sourceRootCount) 个区域" : area.id)
                AppearancePicker()
            }
            HStack(spacing: 12) {
                WorkspaceSearch(prompt: "搜索文件名或路径", text: $query)
                Picker("列表方式", selection: $grouped) {
                    Text("按目录").tag(true)
                    Text("按文件").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 150)
                Picker("排序", selection: $savedSort) {
                    Text("大小优先").tag("size")
                    Text("名称顺序").tag("name")
                }.labelsHidden().frame(width: 125)
            }.controlSize(.large)
        }
    }

    private func selectPage(_ included: Bool) { apply(list.selectingPage(selected, included: included)) }

    private var selectionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ScopeCheckbox(label: "选择本页", count: list.pageSelectedCount, total: list.visible.count, action: selectPage)
                    .frame(width: 17, height: 24)
                Button(allPage ? "取消本页" : "全选本页") { selectPage(!allPage) }
                    .buttonStyle(.plain).fontWeight(.medium).disabled(list.visible.isEmpty)
                Text("\(list.pageSelectedCount) / \(list.visible.count)").monospacedDigit().foregroundStyle(.secondary)
                Divider().frame(height: 16)
                let all = !list.rows.isEmpty && list.selectedCount == list.rows.count
                Button((all ? "取消全部匹配" : "选择全部匹配") + "（\(list.rows.count.formatted())）") {
                    apply(list.selectingMatches(selected, included: !all))
                }.buttonStyle(.link).disabled(list.rows.isEmpty).help("选择当前搜索的全部页面：Command+A")
                Spacer()
                Button { apply(list.undo(selected)) } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                    .disabled(!list.canUndo(selected)).help("撤销上一次选择：Command+Z")
                Menu("更多") {
                    Button("取消本页选择") { selectPage(false) }.disabled(list.pageSelectedCount == 0)
                    Button("取消当前匹配") { apply(list.selectingMatches(selected, included: false)) }.disabled(list.selectedCount == 0)
                    Divider()
                    Button("清除全局选择（\(selected.count)）") { clearAll = true }.disabled(selected.isEmpty)
                }.fixedSize()
            }.disabled(!current)
            if list.loading {
                HStack { ProgressView().controlSize(.small); Text("查询更新中，旧结果只读") }
            } else if !list.error.isEmpty {
                HStack { Text("查询失败，旧结果只读：" + list.error).lineLimit(1); Button("重试") { reload() } }
            } else if !model.policyError.isEmpty || model.storageBlocked {
                Label("策略或数据兼容检查异常，请返回主窗口处理。", systemImage: "exclamationmark.triangle")
            } else {
                let personal = list.visible.filter { model.candidateIndex.riskFor($0) == .personal }.count
                let unknown = list.visible.filter { model.candidateIndex.riskFor($0) == .unknown }.count
                let note = [unknown > 0 ? "\(unknown) 项用途待核对" : "", personal > 0 ? "\(personal) 项可能含个人内容，默认保留" : ""]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                Label((note.isEmpty ? "" : "本页 " + note + "。") + "选择不会移动文件，审查时统一确认。",
                      systemImage: note.isEmpty ? "info.circle" : "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var ordered: [FileSnapshot] {
        grouped ? list.directories.filter { expanded.contains($0.id) }.flatMap(\.files) : list.visible
    }

    private var fileList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if grouped {
                    let allOpen = expanded.count == list.directories.count && !expanded.isEmpty
                    Button {
                        list.clearAnchor()
                        if allOpen { inspected = nil }
                        expanded = allOpen ? [] : Set(list.directories.map(\.id))
                    } label: {
                        Label(allOpen ? "折叠本页目录" : "展开本页目录",
                              systemImage: allOpen ? "chevron.up" : "chevron.down")
                    }.buttonStyle(.plain).disabled(list.directories.isEmpty || !current)
                } else { Text("名称与路径") }
                Spacer()
                if grouped { Text("本页已选") }
                Text("大小").frame(width: 84, alignment: .trailing)
                Text("操作").frame(width: 38)
            }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 15).frame(height: 31)
                .background(Color(nsColor: .controlBackgroundColor))
            Divider()
            rows
        }.workspaceList()
    }

    private var rows: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    Color.clear.frame(height: 1).id("top")
                    if grouped {
                        ForEach(list.directories) { directory in
                            directoryRow(directory)
                            if expanded.contains(directory.id) {
                                ForEach(directory.files, id: \.path) { fileRow($0).padding(.leading, 26) }
                            }
                        }
                    } else {
                        ForEach(list.visible, id: \.path) { fileRow($0) }
                    }
                }.padding(.horizontal, 6)
            }
            .overlay {
                if list.rows.isEmpty && !list.loading && list.error.isEmpty {
                    VStack(spacing: 8) {
                        Text(query.isEmpty ? "当前没有候选文件，请检查忽略规则。" : "没有匹配的文件")
                            .foregroundStyle(.secondary)
                        if !query.isEmpty { Button("清空搜索条件") { query = "" } }
                    }
                }
            }.disabled(!current)
            .onChange(of: list.page) { _ in scroll.scrollTo("top") }
            .onChange(of: list.pageSize) { _ in scroll.scrollTo("top") }
            .onChange(of: grouped) { _ in scroll.scrollTo("top") }
            .onChange(of: list.loading) { if !$0 { scroll.scrollTo("top") } }
        }
    }

    private func directoryRow(_ directory: PageDirectory) -> some View {
        let path = directory.id
        let count = directory.files.filter { selected.contains($0.path) }.count
        let total = list.directoryPaths[path]?.count ?? 0
        let isOpen = expanded.contains(path)
        let personal = directory.files.filter { model.candidateIndex.riskFor($0) == .personal }.count
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                ScopeCheckbox(label: "选择本页目录 " + path, count: count, total: directory.files.count) {
                    apply(list.selecting(directory.files, in: selected, included: $0))
                }.frame(width: 17, height: 24)
                Button {
                    editingPage = false
                    list.clearAnchor()
                    if isOpen {
                        if inspected?.parentPath == path { inspected = nil }
                        expanded.remove(path)
                    } else { expanded.insert(path) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.caption).frame(width: 12)
                        Image(systemName: "folder.fill").font(.title2).foregroundStyle(.cyan)
                        VStack(alignment: .leading, spacing: 3) {
                            Text((path as NSString).lastPathComponent).fontWeight(.medium).lineLimit(1)
                            Text(path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }.help(path)
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(isOpen ? "已展开" : "已折叠")
                if personal > 0 {
                    Label("关注 \(personal)", systemImage: "hand.raised").font(.caption).help(ReviewRisk.personal.hint)
                }
                Text("\(count) / \(directory.files.count)").font(.callout).foregroundStyle(.secondary).fixedSize()
                Text(DesktopStyle.bytes(directory.bytes)).frame(width: 84, alignment: .trailing)
                Menu {
                    Button("选择该目录的全部匹配（\(total) 项，跨页）") {
                        apply(list.selectingMatches(selected, directory: path))
                    }
                    Button("取消该目录的全部匹配（跨页）") {
                        apply(list.selectingMatches(selected, included: false, directory: path))
                    }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).frame(width: 38)
                    .accessibilityLabel("目录的跨页选择：" + path)
            }.monospacedDigit().padding(.horizontal, 9).padding(.vertical, 9)
                .background(DesktopStyle.accent.opacity(count > 0 ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 7))
            Divider()
        }
    }

    private func fileRow(_ file: FileSnapshot) -> some View {
        let risk = model.candidateIndex.riskFor(file)
        let picked = selected.contains(file.path)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle(isOn: Binding(get: { selected.contains(file.path) }, set: { include in
                    apply(list.toggle(file, in: selected, included: include,
                                      extend: (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.shift),
                                      ordered: ordered))
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text((file.path as NSString).lastPathComponent).fontWeight(.medium).lineLimit(1)
                        if !grouped {
                            Text(file.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).help(file.path)
                }.toggleStyle(.checkbox).accessibilityHint(risk.rawValue + "。" + risk.hint)
                if risk == .personal { Label("可能含个人内容", systemImage: "hand.raised").font(.caption).fixedSize() }
                Text(DesktopStyle.bytes(file.size)).monospacedDigit().frame(width: 84, alignment: .trailing)
                Button {
                    // A mouse click on an info button need not resign the search field on macOS.
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    inspected = inspected?.path == file.path ? nil : file
                } label: {
                    Image(systemName: inspected?.path == file.path ? "info.circle.fill" : "info.circle")
                        .font(.system(size: 15)).foregroundStyle(DesktopStyle.accent)
                        .frame(width: 38, height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).help("文件详情、风险说明与忽略选项")
                    .accessibilityLabel("文件详情：" + (file.path as NSString).lastPathComponent)
                    .accessibilityValue(inspected?.path == file.path ? "已展开" : "已收起")
            }.padding(.horizontal, 9).padding(.vertical, 6)
                .background(DesktopStyle.accent.opacity(picked ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 7))
            Divider()
        }
    }

    private var pagination: some View {
        HStack(spacing: 10) {
            Text("第 \(list.firstRow.formatted())–\(list.lastRow.formatted()) 项 / 共 \(list.rows.count.formatted()) 项")
            Text("· 匹配 " + DesktopStyle.bytes(list.matchingBytes)).foregroundStyle(.secondary)
                .help("本组逻辑大小：" + DesktopStyle.bytes(list.totalBytes))
            Spacer()
            Picker("每页", selection: $savedSize) {
                ForEach([50, 100, 200], id: \.self) { Text("\($0) 项").tag($0) }
            }.frame(width: 130)
            Button { list.setPage(list.page - 1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("上一页").disabled(list.page == 1)
            TextField("页码", text: $pageDraft).textFieldStyle(.roundedBorder)
                .focused($editingPage).multilineTextAlignment(.center).frame(width: 50)
                .onExitCommand { pageDraft = String(list.page); editingPage = false }
                .accessibilityLabel("跳转页码").onSubmit {
                    list.setPage(Int(pageDraft) ?? list.page)
                    pageDraft = String(list.page)
                    editingPage = false
                }
            Text("/ \(list.pageCount) 页")
            Button { list.setPage(list.page + 1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("下一页").disabled(list.page >= list.pageCount)
        }.font(.callout).monospacedDigit().disabled(!current)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if !area.path.isEmpty {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: area.path)) } label: {
                    Label("Finder", systemImage: "folder")
                }.disabled(model.previewOnly)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("全局已选 \(selected.count.formatted()) 项 · \(DesktopStyle.bytes(model.selectedBytes))").fontWeight(.semibold)
                if current {
                    Text("其他页 \(list.selectedCount - list.pageSelectedCount) 项 · 筛选外 \(max(0, selected.count - list.selectedCount)) 项")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.monospacedDigit()
            Spacer()
            Button { confirm = true } label: { Label("审查已选", systemImage: "checklist") }
                .buttonStyle(.borderedProminent).disabled(!current || selected.isEmpty)
        }.controlSize(.large)
    }
}
