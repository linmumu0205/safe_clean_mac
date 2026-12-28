import AppKit
import SwiftUI

// Only the frontmost, unobstructed app window may handle a browsing command.
// Ordinary editing, IME composition, sheets and modal alerts keep their own keys.
enum WindowCommand: Equatable {
    case close, minimize, fullScreen, escape, refresh, selectAll, undo

    static func resolve(_ event: NSEvent, editing: Bool, composing: Bool) -> WindowCommand? {
        guard !composing else { return nil }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isEmpty, event.keyCode == 53 { return editing ? nil : .escape }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags == [.command, .control], key == "f" { return .fullScreen }
        guard flags == .command else { return nil }
        switch key {
        case "w": return .close
        case "m": return .minimize
        case "r": return .refresh
        case "a" where !editing: return .selectAll
        case "z" where !editing: return .undo
        default: return nil
        }
    }
}

@MainActor
final class BrowsingWindow: NSWindow {
    var changingScreen = false

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(NSWindow.performClose(_:)):
            return acceptsWindowCommands && styleMask.contains(.closable)
        case #selector(NSWindow.performMiniaturize(_:)):
            return acceptsWindowCommands && styleMask.contains(.miniaturizable) && !styleMask.contains(.fullScreen)
        default:
            return super.validateMenuItem(item)
        }
    }
}

extension NSWindow {
    var acceptsWindowCommands: Bool {
        isKeyWindow && isVisible && !isMiniaturized && !isSheet && attachedSheet == nil &&
        NSApp.modalWindow == nil && (self as? BrowsingWindow)?.changingScreen != true
    }
}

struct WindowCommands: NSViewRepresentable {
    var escape: (() -> Void)?
    var refresh: (() -> Void)?
    var selectAll: (() -> Void)?
    var undo: (() -> Void)?

    @MainActor
    func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard event.window === window, window.acceptsWindowCommands else { return false }
        let editor = window.firstResponder as? NSTextView
        guard let command = WindowCommand.resolve(event, editing: editor != nil,
                                                   composing: editor?.hasMarkedText() == true) else { return false }
        let action: (() -> Void)?
        switch command {
        case .close:
            guard window.styleMask.contains(.closable) else { return false }
            // Do not call close(): performClose consults the batch and sheet guards.
            action = { window.performClose(nil) }
        case .minimize:
            guard window.styleMask.contains(.miniaturizable), !window.styleMask.contains(.fullScreen) else { return false }
            action = { window.performMiniaturize(nil) }
        case .fullScreen:
            guard window.styleMask.contains(.resizable) else { return false }
            action = { window.toggleFullScreen(nil) }
        case .escape: action = escape
        case .refresh: action = refresh
        case .selectAll: action = selectAll
        case .undo: action = undo
        }
        guard let action else { return false }
        if !event.isARepeat { action() }
        return true
    }

    final class Host: NSView {
        var commands: WindowCommands?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window,
                      self.commands?.handle(event, in: window) == true else { return event }
                return nil
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) { view.commands = self }
    static func dismantleNSView(_ view: Host, coordinator: ()) {
        view.detach()
        view.commands = nil
    }
}

extension View {
    func windowCommands(escape: (() -> Void)? = nil, refresh: (() -> Void)? = nil,
                        selectAll: (() -> Void)? = nil, undo: (() -> Void)? = nil) -> some View {
        background(WindowCommands(escape: escape, refresh: refresh, selectAll: selectAll, undo: undo)
            .frame(width: 0, height: 0))
    }
}
