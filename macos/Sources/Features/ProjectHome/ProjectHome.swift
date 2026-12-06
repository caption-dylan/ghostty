import AppKit
import SwiftUI

/// An optional project launcher configured through Ghostty's config.ghostty.
enum ProjectHome {
    /// Keep the launch project first, independent of shell-provided titles.
    static func tabTitle(projectName: String?, title: String) -> String {
        guard let projectName, !projectName.isEmpty else { return title }
        if title.isEmpty || title == projectName { return projectName }
        let prefix = projectName + " | "
        if title.hasPrefix(prefix) { return title }
        return prefix + title
    }

    /// Infer the same first-level project name used by the Projects launcher.
    /// This is lexical path matching only: no filesystem scans during title changes.
    static func projectName(forDirectory directory: String?, rootDirectory: String?) -> String? {
        guard let directory, directory.hasPrefix("/"), let rootDirectory else { return nil }
        let root = (rootDirectory as NSString).expandingTildeInPath
        guard root.hasPrefix("/") else { return nil }
        let rootParts = URL(fileURLWithPath: root).standardizedFileURL.pathComponents
        let parts = URL(fileURLWithPath: directory).standardizedFileURL.pathComponents
        guard parts.count > rootParts.count,
              parts.starts(with: rootParts) else { return nil }
        return parts[rootParts.count]
    }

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

    struct CardRow: Identifiable {
        let groups: [Group]
        var id: String { groups.first?.id ?? "" }
    }

    static func cardRows(for groups: [Group], columnCount: Int) -> [CardRow] {
        let count = max(1, columnCount)
        return stride(from: 0, to: groups.count, by: count).map { start in
            CardRow(groups: Array(groups[start..<min(start + count, groups.count)]))
        }
    }

    static func cardColumnCount(availableWidth: CGFloat, minimumWidth: CGFloat, spacing: CGFloat) -> Int {
        guard availableWidth.isFinite, availableWidth > 0, minimumWidth > 0, spacing >= 0 else {
            return 1
        }
        return max(1, Int((availableWidth + spacing) / (minimumWidth + spacing)))
    }

    static func reservedRepositoryRows(for group: Group) -> Int {
        max(0, 2 - max(1, group.projects.count))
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

    init(
        groups: [ProjectHome.Group] = [],
        actions: [ProjectHome.OpenAction] = [.root],
        configurationUnavailable: Bool = false,
        searchText: String = ""
    ) {
        self.groups = groups
        self.actions = actions
        self.configurationUnavailable = configurationUnavailable
        self.searchText = searchText
    }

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

private enum ProjectHomeDesign {
    static let pageInset: CGFloat = 16
    static let cardInset: CGFloat = 12
    static let cardRadius: CGFloat = 12
    static let cardSpacing: CGFloat = 12
    static let sectionSpacing: CGFloat = 8
    static let rowSpacing: CGFloat = 0
    static let actionSpacing: CGFloat = 4
    static let actionTarget: CGFloat = 44
    static let actionFace: CGFloat = 34
    static let actionRadius: CGFloat = 7
    static let minimumCardWidth: CGFloat = 356
    static let searchRadius: CGFloat = 10
    static let searchInset: CGFloat = 10
    static let minimumWindowWidth: CGFloat = 480
    static let minimumWindowHeight: CGFloat = 320
    static let emptyStateWidth: CGFloat = 360
    static let restingBorder: CGFloat = 0.18
    static let hoverBorder: CGFloat = 0.65
    static let hoverLift: CGFloat = 1
    static let cardAnimation = Animation.easeOut(duration: 0.16)
    static let buttonAnimation = Animation.easeOut(duration: 0.12)
}

private struct ProjectHomeView: View {
    @ObservedObject var model: ProjectHomeModel
    let openProject: (URL, ProjectHome.OpenAction) -> Void

    var body: some View {
        let groups = model.filteredGroups
        VStack(alignment: .leading, spacing: ProjectHomeDesign.sectionSpacing) {
            ProjectHomeSearchField(text: $model.searchText)
                .padding(.horizontal, ProjectHomeDesign.pageInset)
                .padding(.top, ProjectHomeDesign.pageInset)

            if groups.isEmpty {
                ProjectHomeEmptyState(
                    configurationUnavailable: model.configurationUnavailable,
                    searching: !model.searchText.isEmpty
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(ProjectHomeDesign.pageInset)
            } else {
                GeometryReader { geometry in
                    let width = max(0, geometry.size.width - 2 * ProjectHomeDesign.pageInset)
                    let count = ProjectHome.cardColumnCount(
                        availableWidth: width,
                        minimumWidth: ProjectHomeDesign.minimumCardWidth,
                        spacing: ProjectHomeDesign.cardSpacing
                    )
                    let rows = ProjectHome.cardRows(for: groups, columnCount: count)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: ProjectHomeDesign.cardSpacing) {
                            ForEach(rows) { row in
                                ProjectHomeCardRowLayout(columns: count, availableWidth: width) {
                                    ForEach(row.groups) { group in
                                        ProjectHomeCard(group: group, actions: model.actions, openProject: openProject)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, ProjectHomeDesign.pageInset)
                        .padding(.top, ProjectHomeDesign.sectionSpacing)
                        .padding(.bottom, ProjectHomeDesign.pageInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: ProjectHomeDesign.minimumWindowWidth, minHeight: ProjectHomeDesign.minimumWindowHeight)
    }
}

/// Equalize only cards on the same visual row. Measuring intrinsic content
/// avoids clipping larger text or reserving a third row for unrelated cards.
private struct ProjectHomeCardRowLayout: Layout {
    let columns: Int
    let availableWidth: CGFloat

    private var cellWidth: CGFloat {
        max(0, (availableWidth - CGFloat(columns - 1) * ProjectHomeDesign.cardSpacing) / CGFloat(columns))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = subviews.map {
            $0.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height
        }.max() ?? 0
        return CGSize(width: availableWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(x: bounds.minX + CGFloat(index) * (cellWidth + ProjectHomeDesign.cardSpacing),
                            y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: cellWidth, height: bounds.height)
            )
        }
    }
}

/// Shared launcher search field. Keep the focus and resting borders consistent.
struct ProjectHomeSearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    init(text: Binding<String>, prompt: String = "Search projects") {
        self._text = text
        self.prompt = prompt
    }

    var body: some View {
        HStack(spacing: ProjectHomeDesign.sectionSpacing) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .help("Clear search")
            }
        }
        .font(.body)
        .padding(ProjectHomeDesign.searchInset)
        .modifier(ProjectHomeGlassSurface(cornerRadius: ProjectHomeDesign.searchRadius))
        .overlay {
            RoundedRectangle(cornerRadius: ProjectHomeDesign.searchRadius)
                .strokeBorder(focused ? Color.accentColor : Color.secondary.opacity(0.5),
                              lineWidth: focused ? 1.5 : 1)
                .allowsHitTesting(false)
        }
    }
}

private struct ProjectHomeEmptyState: View {
    let configurationUnavailable: Bool
    let searching: Bool

    var body: some View {
        VStack(spacing: ProjectHomeDesign.cardSpacing) {
            Image(systemName: configurationUnavailable ? "folder.badge.questionmark" : "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(configurationUnavailable ? "Project folder unavailable" : "No projects found")
                .font(.headline)
            Text(configurationUnavailable
                 ? "Set macos-project-home-directory to an existing directory and reload the configuration."
                 : (searching ? "No search results" : "No matching project directories"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: ProjectHomeDesign.emptyStateWidth)
        }
    }
}

private struct ProjectHomeCard: View {
    let group: ProjectHome.Group
    let actions: [ProjectHome.OpenAction]
    let openProject: (URL, ProjectHome.OpenAction) -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var projects: [ProjectHome.Project] {
        group.projects.sorted {
            if $0.roleOrder != $1.roleOrder { return $0.roleOrder < $1.roleOrder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: ProjectHomeDesign.cardRadius)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ProjectHomeDesign.sectionSpacing) {
            Label {
                Text(group.name)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .layoutPriority(1)
            } icon: {
                Image(systemName: "folder.fill")
                    .foregroundStyle(hovered ? Color.accentColor : Color.secondary)
            }
            .font(.headline)
            .help(group.name)
            .accessibilityAddTraits(.isHeader)

            Divider()

            VStack(alignment: .leading, spacing: ProjectHomeDesign.rowSpacing) {
                if projects.isEmpty {
                    Text("No matching project directories")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(minHeight: ProjectHomeDesign.actionTarget, alignment: .leading)
                } else {
                    ForEach(projects) { project in
                        ProjectHomeRepositoryRow(project: project, actions: actions, openProject: openProject)
                    }
                }

                // Reserve only the usual two repository rows. Extra directories
                // can grow their own visual row, not every card on the page.
                ForEach(0..<ProjectHome.reservedRepositoryRows(for: group), id: \.self) { _ in
                    Color.clear
                        .frame(height: ProjectHomeDesign.actionTarget)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(ProjectHomeDesign.cardInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(ProjectHomeGlassSurface(cornerRadius: ProjectHomeDesign.cardRadius))
        .overlay {
            shape.fill(Color.primary.opacity(hovered ? 0.055 : 0))
                .allowsHitTesting(false)
        }
        .overlay {
            shape.strokeBorder(
                hovered ? Color.accentColor.opacity(ProjectHomeDesign.hoverBorder)
                    : Color.primary.opacity(contrast == .increased ? 0.5 : ProjectHomeDesign.restingBorder),
                lineWidth: hovered || contrast == .increased ? 1.5 : 1
            )
            .allowsHitTesting(false)
        }
        .shadow(color: Color.black.opacity(hovered ? 0.12 : 0),
                radius: hovered ? 4 : 0, x: 0, y: hovered ? 2 : 0)
        .offset(y: hovered && !reduceMotion ? -ProjectHomeDesign.hoverLift : 0)
        .contentShape(shape)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : ProjectHomeDesign.cardAnimation, value: hovered)
    }
}

private struct ProjectHomeRepositoryRow: View {
    let project: ProjectHome.Project
    let actions: [ProjectHome.OpenAction]
    let openProject: (URL, ProjectHome.OpenAction) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: ProjectHomeDesign.sectionSpacing) {
                roleLabel.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                actionButtons
            }
            VStack(alignment: .leading, spacing: ProjectHomeDesign.actionSpacing) {
                roleLabel
                actionButtons
            }
        }
        .frame(minHeight: ProjectHomeDesign.actionTarget, alignment: .leading)
    }

    private var roleLabel: some View {
        Text(project.roleTitle)
            .font(.callout.weight(.medium))
            .foregroundStyle(.primary)
            .help(project.url.path)
            .accessibilityLabel(project.name)
    }

    private var actionButtons: some View {
        HStack(spacing: ProjectHomeDesign.actionSpacing) {
            ForEach(actions) { action in
                ProjectHomeActionButton(project: project, action: action) {
                    openProject(project.url, action)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct ProjectHomeActionButton: View {
    let project: ProjectHome.Project
    let action: ProjectHome.OpenAction
    let perform: () -> Void
    @State private var hovered = false
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: perform) {
            Image(systemName: action.symbol)
                .font(.body.weight(.medium))
        }
        .buttonStyle(ProjectHomeActionButtonStyle(hovered: hovered, focused: focused))
        .focused($focused)
        .onHover { hovered = $0 }
        .help("\(action.title) — \(project.url.path)")
        .accessibilityLabel("\(project.name): \(action.title)")
    }
}

private struct ProjectHomeActionButtonStyle: ButtonStyle {
    let hovered: Bool
    let focused: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let highlighted = enabled && (hovered || focused || configuration.isPressed)
        let shape = RoundedRectangle(cornerRadius: ProjectHomeDesign.actionRadius)
        configuration.label
            .foregroundStyle(enabled ? Color.primary : Color.secondary)
            .frame(minWidth: ProjectHomeDesign.actionFace, minHeight: ProjectHomeDesign.actionFace)
            .background(
                highlighted ? Color.accentColor.opacity(configuration.isPressed ? 0.38 : 0.22)
                    : Color.primary.opacity(0.075),
                in: shape
            )
            .overlay {
                shape.strokeBorder(highlighted ? Color.accentColor : Color.clear,
                                   lineWidth: focused ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .frame(minWidth: ProjectHomeDesign.actionTarget, minHeight: ProjectHomeDesign.actionTarget)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : ProjectHomeDesign.buttonAnimation, value: highlighted)
            .animation(reduceMotion ? nil : ProjectHomeDesign.buttonAnimation, value: configuration.isPressed)
    }
}

#if DEBUG && compiler(>=5.9)
private enum ProjectHomePreviewData {
    static func project(_ name: String, _ suffix: String) -> ProjectHome.Project {
        .init(name: name + suffix, url: URL(fileURLWithPath: "/Projects/\(name)/\(name)\(suffix)"), suffix: suffix)
    }

    static let groups: [ProjectHome.Group] = [
        .init(name: "Axicore", projects: [project("Axicore", "-api"), project("Axicore", "-admin-api")]),
        .init(name: "Payments", projects: [project("Payments", "-api")]),
        .init(name: "International Customer Operations and Reporting", projects: [
            project("Operations", "-api"), project("Operations", "-admin-api"), project("Operations", "-web")
        ]),
        .init(name: "Analytics", projects: [project("Analytics", "-api")]),
    ]

    static func page(groups: [ProjectHome.Group] = ProjectHomePreviewData.groups, unavailable: Bool = false,
                     search: String = "") -> some View {
        ProjectHomeView(
            model: ProjectHomeModel(groups: groups, actions: ProjectHome.OpenAction.allCases,
                                    configurationUnavailable: unavailable, searchText: search),
            openProject: { _, _ in }
        )
    }
}

#Preview("Projects — Light") {
    ProjectHomePreviewData.page()
        .frame(width: 820, height: 520)
        .preferredColorScheme(.light)
}

#Preview("Projects — Dark") {
    ProjectHomePreviewData.page()
        .frame(width: 820, height: 520)
        .preferredColorScheme(.dark)
}

#Preview("Projects — Narrow / Large Text") {
    ProjectHomePreviewData.page()
        .environment(\.sizeCategory, .accessibilityExtraExtraExtraLarge)
        .frame(width: 480, height: 600)
}

#Preview("Projects — Empty") {
    ProjectHomePreviewData.page(groups: [], unavailable: false, search: "missing")
        .frame(width: 480, height: 320)
}

#Preview("Projects — Folder Unavailable") {
    ProjectHomePreviewData.page(groups: [], unavailable: true)
        .frame(width: 480, height: 320)
}
#endif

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

    static func show(from parent: NSWindow) {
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

    private init(parent: NSWindow) {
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
        newTabButton.frame = NSRect(x: 64, y: 0, width: 32, height: 28)
        let sshButton = NSButton(
            image: NSImage(systemSymbolName: "server.rack", accessibilityDescription: "SSH") ?? NSImage(),
            target: self, action: #selector(showSSHHome(_:)))
        sshButton.isBordered = false
        sshButton.toolTip = "SSH"
        sshButton.frame = NSRect(x: 32, y: 0, width: 32, height: 28)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 96, height: 28))
        accessory.addSubview(sshButton)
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

    @objc private func showSSHHome(_ sender: Any?) {
        guard let window else { return }
        SSHHomeController.show(from: window)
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
        _ = TerminalController.newTab(
            appDelegate.ghostty,
            from: window,
            withBaseConfig: config,
            projectName: url.deletingLastPathComponent().lastPathComponent)
    }
}
