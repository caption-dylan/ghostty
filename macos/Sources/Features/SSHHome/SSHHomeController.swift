import AppKit
import SwiftUI

/// Native launcher tab, independent of the optional Projects directory.
@MainActor
final class SSHHomeController: NSWindowController, NSWindowDelegate {
    private static var openControllers: [SSHHomeController] = []
    private let store = SSHStore.shared

    static func show(from parent: NSWindow) {
        if let existing = parent.tabGroup?.windows.first(where: { $0.windowController is SSHHomeController }) {
            parent.tabGroup?.selectedWindow = existing
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let controller = SSHHomeController(parent: parent)
        openControllers.append(controller)
        guard let window = controller.window else { return }
        if parent.tabbingMode != .disallowed {
            _ = parent.addTabbedWindowSafely(window, ordered: .below)
            parent.tabGroup?.selectedWindow = window
        }
        _ = controller.showWindowSafely(nil)
    }

    private init(parent: NSWindow) {
        let window = NSWindow(contentRect: parent.frame,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "SSH"
        window.tabbingMode = .preferred
        window.isRestorable = false
        super.init(window: window)
        window.delegate = self
        let accessory = NSTitlebarAccessoryViewController()
        let projectsAvailable = ProjectHome.configuration() != nil
        let container = NSView(frame: NSRect(x: 0, y: 0, width: projectsAvailable ? 64 : 32, height: 28))
        if projectsAvailable {
            let projects = titleButton("house", "Projects", #selector(showProjects(_:)), x: 0)
            container.addSubview(projects)
        }
        container.addSubview(titleButton("plus", "New Tab", #selector(newTab(_:)), x: projectsAvailable ? 32 : 0))
        accessory.layoutAttribute = .left
        accessory.view = container
        window.addTitlebarAccessoryViewController(accessory)
        window.contentView = NSHostingView(rootView: SSHHomeView(store: store) { [weak self] server, newWindow in
            self?.connect(server, newWindow: newWindow)
        })
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        Self.openControllers.removeAll { $0 === self }
    }

    override func newWindowForTab(_ sender: Any?) { newTab(sender) }

    @IBAction func newTab(_ sender: Any?) {
        guard let app = NSApp.delegate as? AppDelegate, let window else { return }
        _ = TerminalController.newTab(app.ghostty, from: window)
    }

    @objc private func showProjects(_ sender: Any?) {
        guard let window else { return }
        ProjectHomeController.show(from: window)
    }

    private func titleButton(_ symbol: String, _ title: String, _ action: Selector, x: CGFloat) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage(),
                              target: self, action: action)
        button.isBordered = false
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.frame = NSRect(x: x, y: 0, width: 32, height: 28)
        return button
    }

    private func connect(_ server: SSHServer, newWindow: Bool) {
        guard let app = NSApp.delegate as? AppDelegate, let window, !store.busy,
              let command = server.command else { return }
        var config = Ghostty.SurfaceConfiguration()
        config.command = command
        config.workingDirectory = NSHomeDirectory()
        let controller: TerminalController?
        if newWindow {
            controller = TerminalController.newWindow(app.ghostty, withBaseConfig: config,
                                                      withParent: window, projectName: server.name)
        } else {
            controller = TerminalController.newTab(app.ghostty, from: window, withBaseConfig: config,
                                                   projectName: server.name)
        }
        // This is a terminal session launch, not evidence of successful authentication.
        guard controller?.window != nil else { return }
        Task { await store.launched(server.id) }
    }
}
