import Foundation
import Testing
@testable import Ghostty

@Suite struct ProjectHomeTests {
    @Test func projectNameStaysAheadOfChangingTerminalTitles() {
        #expect(ProjectHome.tabTitle(projectName: "PCUU", title: "zsh") == "PCUU | zsh")
        #expect(ProjectHome.tabTitle(projectName: "PCUU", title: "/tmp") == "PCUU | /tmp")
        #expect(ProjectHome.tabTitle(projectName: "PCUU", title: "🔔 vim") == "PCUU | 🔔 vim")
        #expect(ProjectHome.tabTitle(projectName: "PCUU", title: "Custom") == "PCUU | Custom")
        #expect(ProjectHome.tabTitle(projectName: "PCUU", title: "") == "PCUU")
        #expect(ProjectHome.tabTitle(projectName: "PCUU", title: "PCUU") == "PCUU")
        #expect(ProjectHome.tabTitle(projectName: nil, title: "zsh") == "zsh")
    }

    @Test func titleFormattingDoesNotRepeatProjectPrefix() {
        #expect(ProjectHome.tabTitle(projectName: "PCUU", title: "PCUU | zsh") == "PCUU | zsh")
        #expect(ProjectHome.tabTitle(projectName: "PCUU", title: "PCUU API") == "PCUU | PCUU API")
    }

    @Test func ordinaryTerminalTabsInferProjectFromWorkingDirectory() {
        let root = "/Projects"
        #expect(ProjectHome.projectName(forDirectory: "/Projects/PCUU/api/src", rootDirectory: root) == "PCUU")
        #expect(ProjectHome.projectName(forDirectory: "/Projects/PCUU", rootDirectory: root) == "PCUU")
        #expect(ProjectHome.projectName(forDirectory: "/Projects/PCUU/../Baf/api", rootDirectory: root) == "Baf")
        #expect(ProjectHome.projectName(forDirectory: "/ProjectsOther/PCUU", rootDirectory: root) == nil)
        #expect(ProjectHome.projectName(forDirectory: root, rootDirectory: root) == nil)
        #expect(ProjectHome.projectName(forDirectory: "/tmp", rootDirectory: root) == nil)
        #expect(ProjectHome.projectName(forDirectory: "relative/path", rootDirectory: root) == nil)
        #expect(ProjectHome.projectName(forDirectory: "/Projects/PCUU", rootDirectory: nil) == nil)
    }

    @Test func missingDirectoryConfigurationHidesHome() throws {
        let config = try TemporaryConfig("")
        #expect(ProjectHome.configuration(from: config) == nil)
    }

    @Test func unavailableDirectoryHidesHome() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = try TemporaryConfig("macos-project-home-directory = \(missing.path)")
        #expect(ProjectHome.configuration(from: config) == nil)
    }

    @Test func removingDirectoryOnReloadDisablesHome() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let config = try TemporaryConfig("macos-project-home-directory = \(root.path)")
        #expect(ProjectHome.configuration(from: config) != nil)

        try config.reload("")
        #expect(config.loaded)
        #expect(ProjectHome.configuration(from: config) == nil)
    }

    @Test func scansOnlyMatchingSecondLevelDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let group = root.appendingPathComponent("Team One")
        let manager = FileManager.default
        try manager.createDirectory(at: group.appendingPathComponent("foo-api"), withIntermediateDirectories: true)
        try manager.createDirectory(at: group.appendingPathComponent("foo-admin"), withIntermediateDirectories: true)
        try manager.createDirectory(
            at: group.appendingPathComponent("foo-admin-api"),
            withIntermediateDirectories: true
        )
        try manager.createDirectory(at: group.appendingPathComponent("foo-other"), withIntermediateDirectories: true)
        try Data().write(to: group.appendingPathComponent("fake-api"))

        let ghosttyConfig = try TemporaryConfig("macos-project-home-directory = \(root.path)")
        let config = try #require(ProjectHome.configuration(from: ghosttyConfig))
        #expect(ProjectHome.groups(for: config).map(\.name) == ["Team One"])
        #expect(ProjectHome.groups(for: config).first?.projects.map(\.name) == [
            "foo-admin", "foo-admin-api", "foo-api"
        ])
    }

    @Test func roleTitlesUseLongestMatchingSuffix() throws {
        let suffixes = ["-api", "-admin", "-admin-api"]
        let suffix = try #require(ProjectHome.matchingSuffix(for: "foo-admin-api", suffixes: suffixes))
        let project = ProjectHome.Project(name: "foo-admin-api",
                                         url: URL(fileURLWithPath: "/foo-admin-api"), suffix: suffix)
        #expect(project.roleTitle == "Admin-Api")
        #expect(ProjectHome.matchingSuffix(for: "foo-api", suffixes: suffixes) == "-api")
        #expect(ProjectHome.matchingSuffix(for: "foo-other", suffixes: suffixes) == nil)
    }

    @Test func unavailableToolsHideTheirActions() {
        #expect(ProjectHome.availableActions(gitAvailable: false, applicationURLs: [:]) == [.root])
        #expect(ProjectHome.availableActions(gitAvailable: true, applicationURLs: [:]) == [.root, .test, .master])
        let sourceTree = URL(fileURLWithPath: "/Applications/Sourcetree.app")
        let idea = URL(fileURLWithPath: "/Applications/IntelliJ IDEA.app")
        #expect(ProjectHome.availableActions(gitAvailable: false, applicationURLs: [.sourcetree: sourceTree]) == [.root, .sourcetree])
        #expect(ProjectHome.availableActions(gitAvailable: true, applicationURLs: [.sourcetree: sourceTree, .idea: idea])
                == [.root, .test, .master, .sourcetree, .idea])
    }

    @Test func cardsReserveOnlyMissingStandardRows() {
        let api = ProjectHome.Project(name: "foo-api", url: URL(fileURLWithPath: "/foo-api"), suffix: "-api")
        let admin = ProjectHome.Project(name: "foo-admin-api", url: URL(fileURLWithPath: "/foo-admin-api"), suffix: "-admin-api")
        let legacy = ProjectHome.Project(name: "foo-admin", url: URL(fileURLWithPath: "/foo-admin"), suffix: "-admin")
        #expect(ProjectHome.reservedRepositoryRows(for: .init(name: "empty", projects: [])) == 1)
        #expect(ProjectHome.reservedRepositoryRows(for: .init(name: "single", projects: [api])) == 1)
        #expect(ProjectHome.reservedRepositoryRows(for: .init(name: "pair", projects: [api, admin])) == 0)
        #expect(ProjectHome.reservedRepositoryRows(for: .init(name: "extra", projects: [api, admin, legacy])) == 0)
    }

    @Test func cardsAreGroupedByVisualRow() {
        let groups = ["A", "B", "C", "D", "E"].map { ProjectHome.Group(name: $0, projects: []) }
        #expect(ProjectHome.cardRows(for: groups, columnCount: 2).map { $0.groups.map(\.name) }
                == [["A", "B"], ["C", "D"], ["E"]])
        #expect(ProjectHome.cardRows(for: Array(groups.dropFirst()), columnCount: 3).map { $0.groups.map(\.name) }
                == [["B", "C", "D"], ["E"]])
        #expect(ProjectHome.cardRows(for: [], columnCount: 2).isEmpty)
        #expect(ProjectHome.cardRows(for: groups, columnCount: 0).count == groups.count)
    }

    @Test func cardColumnsAdaptToAvailableWidth() {
        #expect(ProjectHome.cardColumnCount(availableWidth: 355, minimumWidth: 356, spacing: 12) == 1)
        #expect(ProjectHome.cardColumnCount(availableWidth: 723, minimumWidth: 356, spacing: 12) == 1)
        #expect(ProjectHome.cardColumnCount(availableWidth: 724, minimumWidth: 356, spacing: 12) == 2)
        #expect(ProjectHome.cardColumnCount(availableWidth: 1092, minimumWidth: 356, spacing: 12) == 3)
        #expect(ProjectHome.cardColumnCount(availableWidth: 0, minimumWidth: 356, spacing: 12) == 1)
    }

    @Test func customSuffixesReplaceDefaults() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let group = root.appendingPathComponent("Group")
        try FileManager.default.createDirectory(
            at: group.appendingPathComponent("service-api"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: group.appendingPathComponent("service-web"),
            withIntermediateDirectories: true
        )

        let ghosttyConfig = try TemporaryConfig("""
        macos-project-home-directory = \(root.path)
        macos-project-home-suffixes = -web
        """)
        let config = try #require(ProjectHome.configuration(from: ghosttyConfig))
        #expect(ProjectHome.groups(for: config).first?.projects.map(\.name) == ["service-web"])
    }
}
