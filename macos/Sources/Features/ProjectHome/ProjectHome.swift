import AppKit
import SwiftUI

/// An optional project launcher configured through Ghostty's config.ghostty.
enum ProjectHome {
    struct Configuration {
        let rootDirectory: String
        let suffixes: [String]

        var directoryURL: URL {
            URL(fileURLWithPath: (rootDirectory as NSString).expandingTildeInPath)
        }

    }

    struct Group: Identifiable {
        let name: String
        let projects: [Project]
        var id: String { name }
    }

    struct Project: Identifiable {
        let name: String
        let url: URL
        let suffix: String
        var id: URL { url }

        var roleTitle: String {
            switch suffix {
            case "-api": return "Api"
            case "-admin-api": return "Admin-Api"
            case "-admin": return "Admin"
            default: return suffix.trimmingCharacters(in: CharacterSet(charactersIn: "-_")).capitalized
            }
        }

        var roleOrder: Int {
            switch suffix {
            case "-api": return 0
            case "-admin-api": return 1
            case "-admin": return 2
            default: return 3
            }
        }
    }

    enum OpenAction: String, CaseIterable, Identifiable, Hashable {
        case root
        case test
        case master
        case sourcetree
        case idea

        var id: Self { self }

        var title: String {
            switch self {
            case .root: return "Open terminal"
            case .test: return "Switch to test and pull"
            case .master: return "Switch to master and pull"
            case .sourcetree: return "Open Sourcetree"
            case .idea: return "Open IntelliJ IDEA"
            }
        }

        var symbol: String {
            switch self {
            case .root: return "terminal"
            case .test: return "t.circle"
            case .master: return "m.circle"
            case .sourcetree: return "arrow.triangle.branch"
            case .idea: return "chevron.left.forwardslash.chevron.right"
            }
        }

        var applicationBundleIdentifiers: [String] {
            switch self {
            case .sourcetree: return ["com.torusknot.SourceTreeNotMAS", "com.torusknot.SourceTree"]
            case .idea: return ["com.jetbrains.intellij", "com.jetbrains.intellij.ce"]
            default: return []
            }
        }

        var initialInput: String? {
            switch self {
            case .root: return nil
            case .test: return "git checkout test && git pull\n"
            case .master: return "git checkout master && git pull\n"
            case .sourcetree, .idea: return nil
            }
        }
    }

    static func availableActions(gitAvailable: Bool, applicationURLs: [OpenAction: URL]) -> [OpenAction] {
        OpenAction.allCases.filter { action in
            switch action {
            case .root: return true
            case .test, .master: return gitAvailable
            case .sourcetree, .idea: return applicationURLs[action] != nil
            }
        }
    }

    static func installedApplications() -> [OpenAction: URL] {
        var result: [OpenAction: URL] = [:]
        for action in OpenAction.allCases {
            for identifier in action.applicationBundleIdentifiers {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
                    result[action] = url
                    break
                }
            }
        }
        return result
    }

    static func gitAvailable() -> Bool {
        // Finder-launched GUI apps may not inherit the user's shell PATH.
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let directories = path.split(separator: ":").map(String.init)
            + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        for directory in directories {
            let executable = URL(fileURLWithPath: directory).appendingPathComponent("git").path
            guard FileManager.default.isExecutableFile(atPath: executable) else { continue }
            // /usr/bin/git is a shim even without Xcode Command Line Tools.
            // Check the developer directory without invoking the installation prompt.
            if executable == "/usr/bin/git" {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
                process.arguments = ["-p"]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 { return true }
                } catch { continue }
            } else {
                return true
            }
        }
        return false
    }

    static func matchingSuffix(for name: String, suffixes: [String]) -> String? {
        // "-admin-api" must win over the overlapping "-api".
        suffixes.filter { name.hasSuffix($0) }.max { $0.count < $1.count }
    }

    static func cardRowCount(for groups: [Group]) -> Int {
        max(2, groups.map { $0.projects.count }.max() ?? 0)
    }

    static func configuration() -> Configuration? {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return nil }
        return configuration(from: appDelegate.ghostty.config)
    }

    static func configuration(from config: Ghostty.Config) -> Configuration? {
        guard let rootDirectory = config.macosProjectHomeDirectory else { return nil }
        let path = (rootDirectory as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard path.hasPrefix("/"),
              FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        let suffixes = config.macosProjectHomeSuffixes.map { value in
            value.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } ?? ["-api", "-admin", "-admin-api"]
        return Configuration(rootDirectory: rootDirectory, suffixes: suffixes)
    }

    static func groups(for config: Configuration) -> [Group] {
        let manager = FileManager.default
        guard let directories = try? manager.contentsOfDirectory(
            at: config.directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return directories.filter(isDirectory).compactMap { groupURL in
            guard let children = try? manager.contentsOfDirectory(
                at: groupURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return nil }

            let projects = children.compactMap { child -> Project? in
                let name = child.lastPathComponent
                guard isDirectory(child),
                      let suffix = matchingSuffix(for: name, suffixes: config.suffixes) else { return nil }
                return Project(name: name, url: child, suffix: suffix)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

            return Group(name: groupURL.lastPathComponent, projects: projects)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
}

private final class ProjectHomeModel: ObservableObject {
    @Published var groups: [ProjectHome.Group] = []
    @Published var searchText = ""
    @Published var configurationUnavailable = false
    @Published private(set) var actions: [ProjectHome.OpenAction] = [.root]
    private(set) var applicationURLs: [ProjectHome.OpenAction: URL] = [:]

    var filteredGroups: [ProjectHome.Group] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return groups }
        return groups.compactMap { group in
            if group.name.localizedStandardContains(query) { return group }
            return group.projects.contains { $0.name.localizedStandardContains(query) } ? group : nil
        }
    }

    func reload() {
        guard let config = ProjectHome.configuration() else {
            configurationUnavailable = true
            groups = []
            return
        }
        configurationUnavailable = false
        applicationURLs = ProjectHome.installedApplications()
        actions = ProjectHome.availableActions(
            gitAvailable: ProjectHome.gitAvailable(), applicationURLs: applicationURLs)
        groups = ProjectHome.groups(for: config)
    }
}

private struct ProjectHomeView: View {
    @ObservedObject var model: ProjectHomeModel
    let openProject: (URL, ProjectHome.OpenAction) -> Void
    @FocusState private var searchFocused: Bool

    private let columns = [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)]

    var body: some View {
        let groups = model.filteredGroups

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search projects", text: $model.searchText)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .accessibilityLabel("Search projects")
                    if !model.searchText.isEmpty {
                        Button {
                            model.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .font(.body)
                .padding(12)
                .modifier(ProjectHomeGlassSurface(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(searchFocused ? Color.accentColor : Color.secondary.opacity(0.5),
                                      lineWidth: searchFocused ? 1.5 : 1)
                        .allowsHitTesting(false)
                }
            }
            .padding(24)

            if groups.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                        ForEach(groups) { group in
                            ProjectHomeCard(
                                group: group,
                                rowCount: ProjectHome.cardRowCount(for: model.groups),
                                actions: model.actions,
                                openProject: openProject)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 480, minHeight: 320)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: model.configurationUnavailable ? "folder.badge.questionmark" : "magnifyingglass")
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(.secondary)
            Text(model.configurationUnavailable ? "Project folder unavailable" : "No projects found")
                .font(.headline)
            Text(model.configurationUnavailable
                     ? "Set macos-project-home-directory to an existing directory and reload the configuration."
                     : (model.searchText.isEmpty ? "No matching project directories" : "No search results"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
    }
}

private struct ProjectHomeCard: View {
    let group: ProjectHome.Group
    let rowCount: Int
    let actions: [ProjectHome.OpenAction]
    let openProject: (URL, ProjectHome.OpenAction) -> Void

    private let rowHeight: CGFloat = 36
    private let rowSpacing: CGFloat = 8

    private var projects: [ProjectHome.Project] {
        group.projects.sorted {
            if $0.roleOrder != $1.roleOrder { return $0.roleOrder < $1.roleOrder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(group.name, systemImage: "folder.fill")
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(group.name)
                .frame(height: 24, alignment: .leading)

            Divider()

            VStack(alignment: .leading, spacing: rowSpacing) {
                if projects.isEmpty {
                    Text("No matching project directories")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(height: rowHeight, alignment: .leading)
                } else {
                    ForEach(projects) { project in
                        projectRow(project)
                    }
                }
            }
            .frame(height: CGFloat(rowCount) * rowHeight + CGFloat(rowCount - 1) * rowSpacing,
                   alignment: .topLeading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ProjectHomeGlassSurface(cornerRadius: 16))
    }

    private func projectRow(_ project: ProjectHome.Project) -> some View {
        HStack(spacing: 6) {
            Text(project.roleTitle)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .help(project.url.path)
                .accessibilityLabel(project.name)
            Spacer(minLength: 0)
            ForEach(actions) { action in
                Button {
                    openProject(project.url, action)
                } label: {
                    Image(systemName: action.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 18, height: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("\(action.title) — \(project.url.path)")
                .accessibilityLabel("\(project.name): \(action.title)")
            }
        }
        .frame(height: rowHeight)
    }
}

private struct ProjectHomeGlassSurface: ViewModifier {
    var cornerRadius: CGFloat
    var interactive = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.08)) }
        } else {
            glassBackground(content)
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius)
    }

    @ViewBuilder
    private func glassBackground(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.08)) }
        }
        #else
        content.background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08)) }
        #endif
    }
}

final class ProjectHomeController: NSWindowController, NSWindowDelegate {
    private static var openControllers: [ProjectHomeController] = []
    private let model = ProjectHomeModel()
    private let homeAccessory = NSTitlebarAccessoryViewController()

    static func refreshAll() {
        openControllers.forEach { $0.model.reload() }
    }

    static func show(from parent: TerminalWindow) {
        guard ProjectHome.configuration() != nil else { return }
        if let existing = parent.tabGroup?.windows.first(where: { $0.windowController is ProjectHomeController }),
           let controller = existing.windowController as? ProjectHomeController {
            controller.model.reload()
            parent.tabGroup?.selectedWindow = existing
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let controller = ProjectHomeController(parent: parent)
        openControllers.append(controller)
        guard let window = controller.window else { return }
        if parent.tabbingMode != .disallowed {
            _ = parent.addTabbedWindowSafely(window, ordered: .below)
            parent.tabGroup?.selectedWindow = window
        }
        _ = controller.showWindowSafely(nil)
    }

    private init(parent: TerminalWindow) {
        let window = NSWindow(
            contentRect: parent.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Projects"
        window.tabbingMode = .preferred
        window.isRestorable = false
        super.init(window: window)
        window.delegate = self
        let homeButton = NSButton(
            image: NSImage(systemSymbolName: "house", accessibilityDescription: "Projects") ?? NSImage(),
            target: self,
            action: #selector(refreshHome(_:))
        )
        homeButton.isBordered = false
        homeButton.toolTip = "Projects"
        homeButton.frame = NSRect(x: 0, y: 0, width: 32, height: 28)

        // The native tab bar disappears when Projects is the only remaining tab.
        // Keep an explicit new-tab button available in the title bar.
        let newTabButton = NSButton(
            image: NSImage(systemSymbolName: "plus", accessibilityDescription: "New Tab") ?? NSImage(),
            target: self,
            action: #selector(newWindowForTab(_:))
        )
        newTabButton.isBordered = false
        newTabButton.toolTip = "New Tab"
        newTabButton.setAccessibilityLabel("New Tab")
        newTabButton.frame = NSRect(x: 32, y: 0, width: 32, height: 28)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 64, height: 28))
        accessory.addSubview(homeButton)
        accessory.addSubview(newTabButton)
        homeAccessory.layoutAttribute = .left
        homeAccessory.view = accessory
        window.addTitlebarAccessoryViewController(homeAccessory)
        window.contentView = NSHostingView(rootView: ProjectHomeView(model: model) { [weak self] url, action in
            self?.openProject(url, action: action)
        })
        model.reload()
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        Self.openControllers.removeAll { $0 === self }
    }

    @objc private func refreshHome(_ sender: Any?) {
        model.reload()
    }

    override func newWindowForTab(_ sender: Any?) {
        newTab(sender)
    }

    @IBAction func newTab(_ sender: Any?) {
        guard let appDelegate = NSApp.delegate as? AppDelegate, let window else { return }
        _ = TerminalController.newTab(appDelegate.ghostty, from: window)
    }

    private func openProject(_ url: URL, action: ProjectHome.OpenAction) {
        if !action.applicationBundleIdentifiers.isEmpty {
            guard let applicationURL = model.applicationURLs[action] else { return }
            // Equivalent to open -a <application> <project path>, without shell quoting.
            NSWorkspace.shared.open([url], withApplicationAt: applicationURL, configuration: .init()) { _, error in
                guard let error else { return }
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = action.title + " failed"
                    alert.informativeText = error.localizedDescription
                    alert.alertStyle = .warning
                    alert.runModal()
                }
            }
            return
        }

        guard let appDelegate = NSApp.delegate as? AppDelegate, let window else { return }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = url.path
        config.initialInput = action.initialInput
        _ = TerminalController.newTab(appDelegate.ghostty, from: window, withBaseConfig: config)
    }
}
