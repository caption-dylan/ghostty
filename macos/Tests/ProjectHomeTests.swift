import Foundation
import Testing
@testable import Ghostty

@Suite struct ProjectHomeTests {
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

    @Test func cardsReserveTheSameNumberOfRows() {
        let api = ProjectHome.Project(name: "foo-api", url: URL(fileURLWithPath: "/foo-api"), suffix: "-api")
        let admin = ProjectHome.Project(name: "foo-admin-api", url: URL(fileURLWithPath: "/foo-admin-api"), suffix: "-admin-api")
        let legacy = ProjectHome.Project(name: "foo-admin", url: URL(fileURLWithPath: "/foo-admin"), suffix: "-admin")
        #expect(ProjectHome.cardRowCount(for: []) == 2)
        #expect(ProjectHome.cardRowCount(for: [.init(name: "foo", projects: [api])]) == 2)
        #expect(ProjectHome.cardRowCount(for: [
            .init(name: "foo", projects: [api, admin, legacy]),
            .init(name: "bar", projects: [api]),
        ]) == 3)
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
