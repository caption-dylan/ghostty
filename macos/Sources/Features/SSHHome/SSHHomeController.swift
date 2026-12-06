import AppKit
import SwiftUI

/// Native launcher tab, independent of the optional Projects directory.
@MainActor
final class SSHHomeController: NSWindowController, NSWindowDelegate {
    private static var openControllers: [SSHHomeController] = []
    private let store = SSHStore.shared
    private var preparingConnection = false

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
        window.contentView = NSHostingView(rootView: SSHHomeView(store: store) { [weak self] server, mode in
            self?.connect(server, mode: mode)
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

    private func connect(_ server: SSHServer, mode: SSHLaunchMode?) {
        guard !store.busy, !preparingConnection else { return }
        let settings = store.catalog.settings
        guard let manual = server.command(settings: settings) else { return }
        guard settings.useSavedPassword, server.authentication == .password, store.hasPassword(server) else {
            launch(server, mode: mode, command: manual)
            return
        }
        preparingConnection = true
        Task {
            defer { preparingConnection = false }
            // Untrusted/new hosts must go through OpenSSH's interactive trust check.
            let known = await Task.detached { SSHAskPass.hasKnownHost(server) }.value
            guard known else {
                launch(server, mode: mode, command: manual)
                return
            }
            guard let password = await store.revealPassword(server) else {
                launch(server, mode: mode, command: manual)
                return
            }
            let automatic = await Task.detached {
                SSHAskPass.prepare(server: server, password: password, settings: settings)
            }.value
            launch(server, mode: mode, command: automatic ?? manual)
        }
    }

    private func launch(_ server: SSHServer, mode: SSHLaunchMode?, command: String) {
        guard let app = NSApp.delegate as? AppDelegate, let window else { return }
        var config = Ghostty.SurfaceConfiguration()
        config.command = command
        config.workingDirectory = NSHomeDirectory()
        let selected = mode ?? store.catalog.settings.launchMode
        var surface: Ghostty.SurfaceView?
        if selected == .split {
            let parent = window.tabGroup?.windows.compactMap { $0.windowController as? TerminalController }
                .first(where: { $0.focusedSurface != nil })
            if let parent, let focused = parent.focusedSurface {
                surface = parent.newSplit(at: focused, direction: .right, baseConfig: config)
                if let surface { parent.focusSurface(surface) }
            }
        }
        if surface == nil {
            let controller: TerminalController?
            if selected == .window {
                controller = TerminalController.newWindow(app.ghostty, withBaseConfig: config,
                                                          withParent: window, projectName: server.name)
            } else {
                controller = TerminalController.newTab(app.ghostty, from: window, withBaseConfig: config,
                                                       projectName: server.name)
            }
            surface = controller?.focusedSurface
            if surface == nil, let controller, case .leaf(let initial) = controller.surfaceTree.root {
                surface = initial
            }
        }
        guard let surface, surface.surface != nil else {
            store.error = "Could not launch SSH terminal."
            return
        }
        surface.sshServerId = server.id
        surface.sshServerName = server.name
        if let owner = BaseTerminalController.controller(owning: surface) {
            owner.refreshSSHSessionTitle()
        }
        SSHSessions.shared.changed()
        Task { await store.launched(server.id) }
    }
}
