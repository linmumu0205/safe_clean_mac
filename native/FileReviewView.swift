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

// Only intercept list shortcuts in this sheet. Field editors and nested sheets
// must retain their own select-all and undo behavior.
private struct ListShortcuts: NSViewRepresentable {
    let selectAll: () -> Void
    let undo: () -> Void
    final class Host: NSView {
        var shortcuts: ListShortcuts?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                      !(window.firstResponder is NSTextView), let actions = self.shortcuts,
                      event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
                else { return event }
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "a": if !event.isARepeat { actions.selectAll() }
                case "z": if !event.isARepeat { actions.undo() }
                default: return event
                }
                return nil
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) { view.shortcuts = self }
}

struct FileReviewView: View {
    let area: AreaResult
    @ObservedObject var model: ScanModel
    @StateObject private var list = FileQueryModel()
    @Environment(\.dismiss) private var dismiss
    @AppStorage("review.sort") private var savedSort = "size"
    @AppStorage("review.pageSize") private var savedSize = 50
    @AppStorage("review.grouped") private var grouped = true
    @State private var query = ""
    @State private var pageDraft = "1"
    @State private var expanded = Set<String>()
    @State private var confirm = false
    @State private var clearAll = false
    @FocusState private var editing: Field?
    private enum Field { case query, page }

    private var sort: FileQuerySort { FileQuerySort(rawValue: savedSort) ?? .size }
    private var selected: Set<String> { model.selectedPaths }
    private var current: Bool {
        list.isCurrent(query, sort: sort, policy: model.policyRevision) && !model.planBusy &&
        !model.running && !model.storageBlocked && model.policyError.isEmpty
    }
    private var allPage: Bool { !list.visible.isEmpty && list.pageSelectedCount == list.visible.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            selectionBar
            fileList
            pagination
            Divider()
            footer
        }
        .padding(22).frame(width: 900, height: 640).tint(DesktopStyle.accent)
        .background(ListShortcuts(selectAll: { apply(list.selectingMatches(selected)) },
                                  undo: { apply(list.undo(selected)) }).frame(width: 0, height: 0))
        .onAppear { list.setPageSize([50, 100, 200].contains(savedSize) ? savedSize : 50) }
        .onChange(of: savedSize) { list.setPageSize($0) }
        .onChange(of: grouped) { _ in list.clearAnchor(); expanded = [] }
        .onChange(of: model.selectedPaths) { list.updateSelection($0) }
        .onChange(of: list.loading) { loading in
            if !loading {
                list.updateSelection(selected)
                if list.pageSize != savedSize { list.setPageSize(savedSize) }
            }
        }
        .onChange(of: list.page) { pageDraft = String($0); expanded = [] }
        .onChange(of: list.pageSize) { _ in expanded = [] }
        .task(id: query + "|" + savedSort + "|" + model.policyRevision.uuidString) {
            guard !Task.isCancelled else { return }
            reload()
        }
        .onDisappear { list.cancel() }
        .onChange(of: model.batchActive) { active in if active { dismiss() } }
        .interactiveDismissDisabled(model.planBusy)
        .sheet(isPresented: $confirm) { SelectedFilesView(model: model) }
        .alert("清除所有应用、所有页和筛选外的选择？", isPresented: $clearAll) {
            Button("取消", role: .cancel) {}
            Button("清除全部选择", role: .destructive) { apply(list.clear(selected)) }
        }
    }

    private func reload() {
        expanded = []
        list.submit(files: area.candidates, allowed: model.activePaths, revision: model.policyRevision,
                    text: query, sort: sort)
    }

    private func apply(_ next: @autoclosure () -> Set<String>) {
        guard current, !confirm else { return }
        editing = nil
        let updated = next()
        guard updated != selected else { return }
        model.selectedPaths = updated
        list.updateSelection(updated)
        DesktopStyle.announce("本页已选 \(list.pageSelectedCount) 项，全局已选 \(updated.count) 项")
    }

    private var header: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: DesktopStyle.symbol(area.id)).font(.title2).foregroundStyle(DesktopStyle.accent)
                    .frame(width: 36, height: 36).background(DesktopStyle.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title(for: area)).font(.title3.weight(.semibold)).lineLimit(1)
                    Text(area.path.isEmpty ? "按应用汇总 · 保留原始路径" : area.id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                AppearancePicker()
            }
            HStack(spacing: 12) {
                TextField("搜索文件路径", text: $query).textFieldStyle(.roundedBorder).focused($editing, equals: .query)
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
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.secondary.opacity(0.18)))
            .overlay {
                if list.rows.isEmpty && !list.loading && list.error.isEmpty {
                    Text("没有匹配文件，请检查搜索条件或忽略规则。").foregroundStyle(.secondary)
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
                    editing = nil
                    list.clearAnchor()
                    if isOpen { expanded.remove(path) } else { expanded.insert(path) }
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
                Text("本页 \(count) / \(directory.files.count)").font(.callout).foregroundStyle(.secondary)
                Text(DesktopStyle.bytes(directory.bytes)).frame(width: 82, alignment: .trailing)
                Menu {
                    Button("选择该目录的全部匹配（\(total) 项，跨页）") {
                        apply(list.selectingMatches(selected, directory: path))
                    }
                    Button("取消该目录的全部匹配（跨页）") {
                        apply(list.selectingMatches(selected, included: false, directory: path))
                    }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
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
                CandidateActionsView(file: file, model: model)
            }.padding(9).background(DesktopStyle.accent.opacity(picked ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 7))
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
                .focused($editing, equals: .page).multilineTextAlignment(.center).frame(width: 50)
                .accessibilityLabel("跳转页码").onSubmit {
                    list.setPage(Int(pageDraft) ?? list.page)
                    pageDraft = String(list.page)
                    editing = nil
                }
            Text("/ \(list.pageCount) 页")
            Button { list.setPage(list.page + 1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("下一页").disabled(list.page >= list.pageCount)
        }.font(.callout).monospacedDigit().disabled(!current)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.planBusy)
            if !area.path.isEmpty {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: area.path)) } label: {
                    Label("Finder", systemImage: "folder")
                }.disabled(model.previewOnly)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("全局已选 \(selected.count.formatted()) 项 · \(DesktopStyle.bytes(model.selectedBytes))").fontWeight(.semibold)
                if current {
                    Text("其他页 \(list.selectedCount - list.pageSelectedCount) 项 · 筛选外 \(max(0, selected.count - list.selectedCount)) 项")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.monospacedDigit()
            Button { confirm = true } label: { Label("审查已选", systemImage: "checklist") }
                .buttonStyle(.borderedProminent).disabled(!current || selected.isEmpty)
        }.controlSize(.large)
    }
}
