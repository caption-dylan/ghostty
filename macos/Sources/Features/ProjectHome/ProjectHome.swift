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
        var id: URL { url }
    }

    enum OpenAction: String, CaseIterable, Identifiable {
        case root
        case test
        case master

        var id: Self { self }

        var title: String {
            switch self {
            case .root: return "Root"
            case .test: return "test"
            case .master: return "master"
            }
        }

        var initialInput: String? {
            switch self {
            case .root: return nil
            case .test: return "git checkout test && git pull\n"
            case .master: return "git checkout master && git pull\n"
            }
        }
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

            let projects = children.filter { child in
                isDirectory(child) && config.suffixes.contains { child.lastPathComponent.hasSuffix($0) }
            }.map { Project(name: $0.lastPathComponent, url: $0) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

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
        groups = ProjectHome.groups(for: config)
    }
}

private struct ProjectHomeView: View {
    @ObservedObject var model: ProjectHomeModel
    let openProject: (URL, ProjectHome.OpenAction) -> Void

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
                            ProjectHomeCard(group: group, openProject: openProject)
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
    let openProject: (URL, ProjectHome.OpenAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if group.projects.isEmpty {
                Text("No matching project directories")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(group.projects) { project in
                    VStack(alignment: .leading, spacing: 10) {
                        Label(project.name, systemImage: "folder")
                            .font(.system(size: 14, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(project.url.path)
                        HStack(spacing: 8) {
                            ForEach(ProjectHome.OpenAction.allCases) { action in
                                Button {
                                    openProject(project.url, action)
                                } label: {
                                    Text(action.title)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .help(action.initialInput.map {
                                    "Open terminal in \(project.url.path) and run \($0.trimmingCharacters(in: .newlines))"
                                } ?? "Open terminal in \(project.url.path)")
                                .accessibilityLabel("\(project.name): \(action.title)")
                            }
                        }
                    }
                    if project.id != group.projects.last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ProjectHomeGlassSurface(cornerRadius: 16))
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
        homeAccessory.layoutAttribute = .left
        homeAccessory.view = homeButton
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

    private func openProject(_ url: URL, action: ProjectHome.OpenAction) {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        var config = Ghostty.SurfaceConfiguration()
        config.workingDirectory = url.path
        config.initialInput = action.initialInput

        if let terminal = window?.tabGroup?.windows.compactMap({ $0 as? TerminalWindow }).first {
            _ = TerminalController.newTab(appDelegate.ghostty, from: terminal, withBaseConfig: config)
        } else {
            let controller = TerminalController.newWindow(appDelegate.ghostty, withBaseConfig: config)
            if let newWindow = controller.window, let window {
                _ = window.addTabbedWindowSafely(newWindow, ordered: .above)
                window.tabGroup?.selectedWindow = newWindow
            }
        }
    }
}
