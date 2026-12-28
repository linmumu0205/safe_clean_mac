import AppKit
import SwiftUI

enum WorkspacePage: Equatable {
    case files(String, ScanCategory)
    case scope, ignores, history, plans, coverage
    case batch(UUID)

    var title: String {
        switch self {
        case .files: return "候选文件"
        case .scope: return "扫描范围"
        case .ignores: return "忽略列表"
        case .history: return "历史与恢复"
        case .plans: return "已存扫描计划"
        case .coverage: return "扫描覆盖详情"
        case .batch: return "批次明细"
        }
    }

    var minimum: NSSize {
        switch self {
        case .files: return NSSize(width: 750, height: 480)
        case .history: return NSSize(width: 720, height: 450)
        default: return NSSize(width: 620, height: 400)
        }
    }

    var initial: NSSize {
        switch self {
        case .files: return NSSize(width: 980, height: 670)
        case .history, .batch: return NSSize(width: 920, height: 610)
        default: return NSSize(width: 800, height: 560)
        }
    }
}

// Each scan owns one browsing window. Switching pages must never dismiss a
// confirmation sheet or leave an old candidate snapshot behind a new scan.
@MainActor
final class WorkspaceWindow: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var page: WorkspacePage?
    @Published private(set) var reviewing = false
    private var controller: NSWindowController?
    var window: BrowsingWindow? { controller?.window as? BrowsingWindow }
    private weak var owner: NSWindow?
    private var closingAfterSheet = false
    private var restoringFromSidebar = false
    private var frames: [String: NSRect] = [:]

    func attach(to parent: NSWindow) {
        guard owner !== parent else { return }
        owner = parent
    }

    func reveal() {
        guard let window, NSApp.modalWindow == nil else { return }
        // Ask for normal activation within the user's command, not later in
        // a Dock animation callback when the user may have switched apps.
        if !NSApp.isActive {
            if #available(macOS 14.0, *) { NSApp.activate() }
            else { NSApp.activate(ignoringOtherApps: false) }
        }
        // Do not show/make key while the Dock still owns the window.
        if window.isMiniaturized {
            guard !restoringFromSidebar else { return }
            restoringFromSidebar = true
            window.deminiaturize(nil)
            return
        }
        controller?.showWindow(nil)
        focus(window)
    }

    private func focus(_ window: NSWindow) {
        guard NSApp.modalWindow == nil else { return }
        (window.attachedSheet ?? window).makeKeyAndOrderFront(nil)
        refreshMenus()
    }

    // AppKit finishes changing first responder after the delegate callback.
    // Revalidate only if this is still the user's active window.
    private func refreshMenus() {
        DispatchQueue.main.async { [weak panel = window] in
            guard let panel, panel.isKeyWindow else { return }
            NSApp.mainMenu?.update()
        }
    }

    func show<Content: View>(_ next: WorkspacePage, @ViewBuilder content: () -> Content) {
        if next == page { reveal(); return }
        guard closeForNavigation() else { return }
        let panel = BrowsingWindow(contentRect: NSRect(origin: .zero, size: next.initial),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
        panel.title = next.title
        panel.isReleasedWhenClosed = false
        panel.tabbingMode = .disallowed
        panel.collectionBehavior = [.fullScreenPrimary]
        panel.delegate = self
        let root = content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .tint(DesktopStyle.accent)
            .environment(\.closeWorkspace, { [weak panel] in panel?.performClose(nil) })
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        panel.contentViewController = host
        panel.contentMinSize = next.minimum
        panel.setContentSize(next.initial)
        if let screen = owner?.screen ?? NSScreen.main {
            let available = screen.visibleFrame
            let center = owner?.frame ?? available
            var rect = frames[next.title] ?? panel.frame
            rect.size.width = min(rect.width, available.width)
            rect.size.height = min(rect.height, available.height)
            if frames[next.title] == nil {
                rect.origin = NSPoint(x: center.midX - rect.width / 2, y: center.midY - rect.height / 2)
            }
            rect.origin.x = max(available.minX, min(rect.minX, available.maxX - rect.width))
            rect.origin.y = max(available.minY, min(rect.minY, available.maxY - rect.height))
            panel.setFrame(rect.integral, display: false)
        }
        controller = NSWindowController(window: panel)
        page = next
        reveal()
    }

    @discardableResult
    func closeForNavigation() -> Bool {
        guard let window else { return true }
        guard !reviewing, window.attachedSheet == nil, !window.changingScreen else { reveal(); return false }
        window.close()
        return self.window == nil
    }

    func showBatch() {
        if reviewing || window?.attachedSheet != nil {
            closingAfterSheet = true
        } else {
            closeForNavigation()
        }
        if owner?.isMiniaturized == true { owner?.deminiaturize(nil) }
        owner?.makeKeyAndOrderFront(nil)
    }

    func windowWillBeginSheet(_ notification: Notification) {
        reviewing = true
    }

    func windowDidEndSheet(_ notification: Notification) {
        reviewing = false
        if closingAfterSheet { window?.close() } else { refreshMenus() }
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshMenus() }
    func windowDidMiniaturize(_ notification: Notification) { restoreOwnerFocus() }
    func windowDidDeminiaturize(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow, panel === window else { return }
        defer { restoringFromSidebar = false }
        if restoringFromSidebar, NSApp.keyWindow == nil || NSApp.keyWindow === owner || panel.isKeyWindow {
            focus(panel)
        } else {
            refreshMenus()
        }
    }
    func windowWillEnterFullScreen(_ notification: Notification) { window?.changingScreen = true }
    func windowWillExitFullScreen(_ notification: Notification) { window?.changingScreen = true }
    func windowDidEnterFullScreen(_ notification: Notification) { screenChanged(notification.object) }
    func windowDidExitFullScreen(_ notification: Notification) { screenChanged(notification.object) }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { screenChanged(window) }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { screenChanged(window) }

    private func screenChanged(_ sender: Any?) {
        guard let panel = sender as? BrowsingWindow, panel === window else { return }
        panel.changingScreen = false
        refreshMenus()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        !reviewing && sender.attachedSheet == nil && window?.changingScreen != true
    }

    // Let AppKit choose its next key window first. Never displace another
    // document, a new browsing page or an in-progress confirmation.
    private func restoreOwnerFocus() {
        DispatchQueue.main.async { [weak self, weak owner] in
            guard let self, let owner, self.owner === owner, NSApp.isActive,
                  NSApp.keyWindow == nil, NSApp.modalWindow == nil,
                  self.window?.isVisible != true || self.window?.isMiniaturized == true,
                  owner.isVisible, !owner.isMiniaturized, owner.attachedSheet == nil else { return }
            owner.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow, window === panel else { return }
        if !panel.styleMask.contains(.fullScreen), !panel.isZoomed {
            frames[panel.title] = panel.frame
        }
        closingAfterSheet = false
        restoringFromSidebar = false
        reviewing = false
        panel.delegate = nil
        controller = nil
        page = nil
        restoreOwnerFocus()
    }

    func ownerClosed() {
        window?.close()
        owner = nil
    }
}

private struct WorkspaceCloseKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var closeWorkspace: () -> Void {
        get { self[WorkspaceCloseKey.self] }
        set { self[WorkspaceCloseKey.self] = newValue }
    }
}

struct WorkspaceHeading: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                .foregroundStyle(DesktopStyle.accent)
                .frame(width: 36, height: 36)
                .background(DesktopStyle.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.semibold)).lineLimit(1).help(title).accessibilityAddTraits(.isHeader)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(detail)
            }
            Spacer(minLength: 0)
        }
    }
}

struct WorkspaceSearch: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Button { focused = true } label: {
                Image(systemName: "magnifyingglass").frame(width: 19, height: 22)
            }.buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut("f")
                .help("聚焦搜索 (Command+F)").accessibilityLabel("聚焦搜索")
            TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused)
                .accessibilityLabel(prompt)
                .onExitCommand {
                    if text.isEmpty { focused = false } else { text = "" }
                }
            if !text.isEmpty {
                Button { text = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 20, height: 22)
                }.buttonStyle(.plain).foregroundStyle(.secondary).help("清空搜索")
                    .accessibilityLabel("清空搜索")
            }
        }.padding(.horizontal, 8).frame(height: 30)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(
                focused ? Color(nsColor: .keyboardFocusIndicatorColor) : Color(nsColor: .separatorColor),
                lineWidth: focused ? 2 : 1))
    }
}

extension View {
    func workspaceList() -> some View {
        self.listStyle(.inset)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(nsColor: .separatorColor)))
    }
}
