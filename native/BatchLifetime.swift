import AppKit
import SwiftUI

extension NSAlert {
    @MainActor func runCancellableModal() -> NSApplication.ModalResponse {
        // Return, keypad Enter and Escape always choose the non-mutating first
        // response, including when a different button has keyboard focus.
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if [36, 76, 53].contains(event.keyCode), NSApp.modalWindow === self.window,
               event.window === self.window,
               event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
                return nil
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        return runModal()
    }
}

@MainActor
final class BatchWindowRegistry {
    static let shared = BatchWindowRegistry()
    private final class Entry {
        weak var model: ScanModel?
        init(_ model: ScanModel) { self.model = model }
    }
    private var entries: [Entry] = []
    private(set) var terminationPending = false
    func beginTermination() { terminationPending = true }
    func endTermination() { terminationPending = false }
    func register(_ model: ScanModel) {
        entries.removeAll { $0.model == nil }
        if !entries.contains(where: { $0.model === model }) { entries.append(Entry(model)) }
    }
    var active: [ScanModel] { entries.compactMap(\.model).filter(\.batchActive) }

    func stopAndWait(_ models: [ScanModel], onStopped: () -> Void = {}) async {
        let tasks = models.compactMap(\.batchTask)
        models.forEach { $0.stopBatch() }
        onStopped()
        for task in tasks { await task.value }
    }

    func confirmStop(_ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "文件操作仍在进行，是否停止后\(action)？"
        alert.informativeText = "当前文件将先完成核验和日志提交，再停止后续处理。不会撤销已移动文件，也不会静默在后台继续操作。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "继续查看")
        alert.addButton(withTitle: "停止后\(action)")
        return alert.runCancellableModal() == .alertSecondButtonReturn
    }
}

@MainActor
final class SafeCleanAppDelegate: NSObject, NSApplicationDelegate {
    private var waiting = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if waiting { return .terminateLater }
        let models = BatchWindowRegistry.shared.active
        guard !models.isEmpty else { return .terminateNow }
        guard BatchWindowRegistry.shared.confirmStop("退出") else { return .terminateCancel }
        waiting = true
        BatchWindowRegistry.shared.beginTermination()
        models.forEach { $0.stopBatch() }
        Task { @MainActor in
            await BatchWindowRegistry.shared.stopAndWait(models)
            waiting = false
            sender.reply(toApplicationShouldTerminate: true)
            BatchWindowRegistry.shared.endTermination()
        }
        return .terminateLater
    }
}

struct BatchWindowGuard: NSViewRepresentable {
    @ObservedObject var model: ScanModel
    let workspace: WorkspaceWindow

    final class GuardView: NSView {
        var attach: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { attach?(window) }
        }
    }

    @MainActor final class Coordinator: NSObject, NSWindowDelegate {
        weak var model: ScanModel?
        var workspace: WorkspaceWindow?
        weak var owner: NSWindow?
        weak var previous: NSWindowDelegate?
        var waiting = false
        var allowClose = false

        func install(_ window: NSWindow) {
            owner = window
            workspace?.attach(to: window)
            if window.delegate !== self { previous = window.delegate; window.delegate = self }
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (previous?.responds(to: selector) ?? false)
        }
        override func forwardingTarget(for selector: Selector!) -> Any? {
            previous?.responds(to: selector) == true ? previous : super.forwardingTarget(for: selector)
        }

        func windowWillClose(_ notification: Notification) {
            workspace?.ownerClosed()
            previous?.windowWillClose?(notification)
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard let model, model.batchActive, !allowClose else {
                if workspace?.reviewing == true || workspace?.window?.attachedSheet != nil {
                    workspace?.reveal()
                    return false
                }
                return previous?.windowShouldClose?(sender) ?? true
            }
            guard !waiting, BatchWindowRegistry.shared.confirmStop("关闭窗口") else { return false }
            waiting = true
            model.stopBatch()
            Task { @MainActor in
                await BatchWindowRegistry.shared.stopAndWait([model])
                waiting = false
                allowClose = true
                sender.performClose(nil)
                allowClose = false
            }
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> GuardView {
        let view = GuardView()
        let coordinator = context.coordinator
        coordinator.model = model
        coordinator.workspace = workspace
        BatchWindowRegistry.shared.register(model)
        view.attach = { window in coordinator.install(window) }
        return view
    }
    func updateNSView(_ view: GuardView, context: Context) {
        context.coordinator.model = model
        context.coordinator.workspace = workspace
        if let window = view.window { context.coordinator.install(window) }
    }
    static func dismantleNSView(_ view: GuardView, coordinator: Coordinator) {
        view.attach = nil
        if let owner = coordinator.owner, owner.delegate === coordinator {
            owner.delegate = coordinator.previous
        }
        coordinator.workspace?.ownerClosed()
        coordinator.workspace = nil
    }
}
