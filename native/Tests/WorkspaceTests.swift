#if SAFE_CLEAN_UI_PREVIEW
import AppKit
import SwiftUI

// Simulate focus for the event dispatch check even when the test process is
// in the background. The real browsing window still exercises AppKit below.
private final class CommandTestWindow: NSWindow {
    var active = false
    override var isKeyWindow: Bool { active }
    override var isVisible: Bool { true }
}

// Run separately on a Mac with a WindowServer. Only render our synthetic
// content views; never capture the desktop or inspect other applications.
@MainActor
func runWorkspaceTests() async throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    let model = ScanModel()
    precondition(model.previewOnly)
    let home = URL(fileURLWithPath: "/UI-Preview")
    let root = "/UI-Preview/Library/Caches"
    let files = (0..<125).map { i in
        FileSnapshot(path: root + "/com.fixture.editor/Cache/Emoticons/resource-\(i).data",
            root: root, device: 0, inode: UInt64(i), size: Int64(12000 + i),
            modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
    }
    let area = AreaResult(id: "Library/Caches", path: root, candidates: files)
    model.excludedAreas = []
    model.catalog = ["com.fixture.editor": AppIdentity(id: "com.fixture.editor", name: "示例编辑器", appPath: nil)]
    model.results = [area]
    model.candidateIndex = CandidateIndex.build(results: [area], home: home, catalog: model.catalog)
    model.selectedPaths = [files.last!.path]
    let workspace = WorkspaceWindow()
    let parent = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 960, height: 620),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    parent.isReleasedWhenClosed = false
    let guardDelegate = BatchWindowGuard.Coordinator()
    guardDelegate.workspace = workspace
    guardDelegate.model = model
    guardDelegate.install(parent)
    let route = WorkspacePage.files(area.id, .all)
    workspace.show(route) { FileReviewView(area: area, model: model) }
    let panel = workspace.window!
    testCommandResolution()
    precondition(panel.styleMask.isSuperset(of: [.titled, .resizable, .closable, .miniaturizable]))
    precondition(panel.collectionBehavior.contains(.fullScreenPrimary))
    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
        precondition(panel.standardWindowButton(button)?.isEnabled == true)
    }
    workspace.show(route) { Text("Must not replace the existing view") }
    precondition(workspace.window === panel && workspace.page == route)
    precondition(panel.contentMinSize == route.minimum)
    try await renderFixture(panel, name: "files", appearance: .aqua)
    panel.setContentSize(route.minimum)
    try await renderFixture(panel, name: "compact", appearance: .darkAqua)
    precondition(panel.contentView?.bounds.size == route.minimum)
    let normalFrame = panel.frame
    let target = CommandTestWindow(contentRect: normalFrame, styleMask: .titled, backing: .buffered, defer: false)
    target.isReleasedWhenClosed = false
    func refreshEvent(_ window: NSWindow, repeated: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "r",
            charactersIgnoringModifiers: "r", isARepeat: repeated, keyCode: 15)!
    }
    var count = 0
    let commands = WindowCommands(refresh: { count += 1 })
    precondition(!commands.handle(refreshEvent(target), in: target))
    target.active = true
    precondition(commands.handle(refreshEvent(target), in: target) && count == 1)
    precondition(commands.handle(refreshEvent(target, repeated: true), in: target) && count == 1)
    target.active = false
    target.close()
    print("PASS: inactive window ignored; active window consumes repeat without refreshing twice")
    let refresh = refreshEvent(panel)
    count = 0
    precondition(!commands.handle(refresh, in: parent) && count == 0)
    if panel.isKeyWindow {
        precondition(commands.handle(refresh, in: panel) && count == 1)
        let close = NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let minimize = NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        precondition(panel.validateMenuItem(close) && panel.validateMenuItem(minimize))
        panel.changingScreen = true
        precondition(!commands.handle(refresh, in: panel) && !panel.validateMenuItem(close))
        panel.changingScreen = false
    }
    print("PASS: native titlebar controls, full-screen support, reuse and resizable file window")

    for _ in 0..<2 {
        panel.performMiniaturize(nil)
        for _ in 0..<80 where !panel.isMiniaturized { try await Task.sleep(nanoseconds: 25_000_000) }
        precondition(panel.isMiniaturized && !panel.acceptsWindowCommands)
        workspace.reveal()
        for _ in 0..<80 where panel.isMiniaturized || !panel.isVisible {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        precondition(workspace.window === panel && panel.isVisible && !panel.isMiniaturized)
        precondition(model.selectedPaths == [files.last!.path])
        if panel.isKeyWindow {
            let close = NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            precondition(panel.validateMenuItem(close))
        } else {
            precondition(!panel.acceptsWindowCommands)
        }
    }
    print("PASS: two native minimize/reveal cycles preserve the same panel and selection")

    let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 160),
                         styleMask: .titled, backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    panel.beginSheet(sheet, completionHandler: nil)
    precondition(workspace.reviewing && !workspace.closeForNavigation())
    precondition(!commands.handle(refresh, in: panel))
    precondition(!guardDelegate.windowShouldClose(parent))
    workspace.show(.history) { OperationHistoryView(model: model) }
    precondition(workspace.window === panel && panel.attachedSheet === sheet)
    workspace.showBatch()
    panel.endSheet(sheet)
    for _ in 0..<50 where workspace.window != nil { try await Task.sleep(nanoseconds: 40_000_000) }
    precondition(workspace.window == nil && workspace.page == nil && !workspace.reviewing)
    workspace.show(route) { FileReviewView(area: area, model: model) }
    precondition(workspace.window !== panel && workspace.window?.frame.size == normalFrame.size)
    precondition(!commands.handle(refresh, in: workspace.window!))
    print("PASS: navigation cannot replace an attached review; batch handoff waits for sheet dismissal")

    model.operations = files.prefix(4).map {
        FileOperation(id: UUID(), createdAt: Date(), source: $0, state: .trashed, message: nil)
    }
    for op in model.operations { model.eligibility[op.id] = .ready }
    workspace.show(.history) { OperationHistoryView(model: model) }
    workspace.window?.setContentSize(WorkspacePage.history.minimum)
    try await renderFixture(workspace.window!, name: "history", appearance: .aqua)
    workspace.window?.performClose(nil)
    precondition(workspace.window == nil)
    workspace.show(.scope) { ScanScopeView(model: model) }
    workspace.show(.plans) { SavedPlansView(model: model) }
    workspace.show(.ignores) { IgnoreManagementView(model: model) }
    let batchID = UUID()
    let item = BatchFile(id: UUID(), source: files[0])
    let manifest = BatchManifest(formatVersion: 1, id: batchID, createdAt: Date(), files: [item])
    let report = BatchReport(manifest: manifest, header: BatchHeader(id: batchID, state: .stopped),
                             outcomes: [], counts: BatchCounts())
    workspace.show(.batch(batchID)) { BatchItemsView(report: report, readJournals: false) }
    precondition(workspace.page == .batch(batchID))
    workspace.show(.coverage) { CoverageDetailsView(model: model) }
    precondition(workspace.page == .coverage)
    parent.performClose(nil)
    precondition(workspace.window == nil && workspace.page == nil)
    precondition(model.selectedPaths == [files.last!.path] && !model.batchActive && model.batchTask == nil)
    print("PASS: close, page switch and owner teardown preserve selection without starting a batch")
}

private func testCommandResolution() {
    func resolve(_ key: String, _ flags: NSEvent.ModifierFlags = .command,
                 editing: Bool = false, composing: Bool = false, code: UInt16 = 0) -> WindowCommand? {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
            isARepeat: false, keyCode: code)!
        return WindowCommand.resolve(event, editing: editing, composing: composing)
    }
    precondition(resolve("w") == .close && resolve("m") == .minimize && resolve("r") == .refresh)
    precondition(resolve("r", editing: true) == .refresh)
    precondition(resolve("f", [.control, .command]) == .fullScreen && resolve("f") == nil)
    precondition(resolve("w", [.command, .shift]) == nil && resolve("m", [.command, .option]) == nil)
    precondition(resolve("a") == .selectAll && resolve("z") == .undo)
    precondition(resolve("a", editing: true) == nil && resolve("z", editing: true) == nil)
    precondition(resolve("", [], code: 53) == .escape && resolve("", [], editing: true, code: 53) == nil)
    precondition(resolve("", [], composing: true, code: 53) == nil && resolve("r", composing: true) == nil)
    precondition(resolve("\r", [], code: 36) == nil && resolve("q") == nil)
    print("PASS: exact window modifiers, editor and IME isolation, safe Return and termination delegation")
}

@MainActor
private func renderFixture(_ panel: NSWindow, name: String, appearance: NSAppearance.Name) async throws {
    panel.appearance = NSAppearance(named: appearance)
    try await Task.sleep(nanoseconds: 500_000_000)
    guard let content = panel.contentView else { preconditionFailure("Missing hosting view") }
    let view = content.superview ?? content
    view.layoutSubtreeIfNeeded()
    guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        preconditionFailure("No bitmap for layout inspection")
    }
    view.cacheDisplay(in: view.bounds, to: image)
    let png = image.representation(using: .png, properties: [:])!
    try png.write(to: URL(fileURLWithPath: "dist/workspace-\(name).png"))
}
#endif
