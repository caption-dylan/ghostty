import Foundation
import Testing
@testable import Ghostty

@Suite struct SSHHomeTests {
    private func server(_ name: String = "Test") -> SSHServer {
        SSHServer(name: name, host: "192.168.1.10", username: "root")
    }

    @Test func validatedConnectionArguments() throws {
        let value = server()
        #expect(value.arguments == ["-o", "StrictHostKeyChecking=ask", "-p", "22", "-l", "root",
                                    "--", "192.168.1.10"])
        #expect(value.command?.contains("/usr/bin/ssh") == true)
        var ipv6 = value
        ipv6.host = "::1"
        #expect(ipv6.arguments?.last == "::1")
        #expect(ipv6.address == "root@[::1]:22")
    }

    @Test func rejectsHostAndOptionInjection() {
        for host in ["-oProxyCommand=evil", "host;id", "host\nid", "host\n", "$(id)", "a b"] {
            var value = server()
            value.host = host
            #expect(value.command == nil)
        }
        var value = server()
        value.username = "-oProxyCommand=evil"
        #expect(value.command == nil)
        value.username = "root"
        value.port = 65536
        #expect(value.command == nil)
        value.port = 22
        value.authentication = .configAlias
        value.alias = "-F"
        #expect(value.command == nil)
        value.alias = "test-api"
        #expect(value.arguments?.last == "test-api")
    }

    @Test func quotesPrivateKeyPaths() {
        var value = server()
        value.authentication = .identityFile
        value.identityFile = "/tmp/key 'with spaces'"
        #expect(value.arguments?.contains(value.identityFile) == true)
        #expect(value.command?.contains("'\\''") == true)
        value.identityFile = "/tmp/key\ninvalid"
        #expect(value.command == nil)
    }

    @Test func searchAndFrequentSections() {
        var catalog = SSHCatalog()
        var first = server("Test API")
        first.groupId = catalog.groups[0].id
        first.connectCount = 4
        var second = server("Production DB")
        second.groupId = catalog.groups[1].id
        second.favorite = true
        catalog.servers = [first, second]
        #expect(catalog.sections(query: "test ROOT").flatMap(\.servers).allSatisfy { $0.id == first.id })
        #expect(catalog.sections(query: "missing").isEmpty)
        #expect(catalog.sections(query: "").first?.servers.first?.id == second.id)
    }

    @Test func onlyExplicitFavoritesAppearInTopSection() {
        var catalog = SSHCatalog()
        var ungrouped = server("Ungrouped")
        ungrouped.connectCount = 10
        var grouped = server("Grouped")
        grouped.groupId = catalog.groups[0].id
        grouped.connectCount = 5
        catalog.servers = [ungrouped, grouped]

        var sections = catalog.sections(query: "")
        #expect(!sections.contains { $0.id == "common" })
        #expect(sections.first { $0.id == "ungrouped" }?.servers.map(\.id) == [ungrouped.id])
        #expect(sections.first { $0.id == catalog.groups[0].id.uuidString }?.servers.map(\.id) == [grouped.id])

        catalog.servers[0].favorite = true
        sections = catalog.sections(query: "")
        #expect(sections.first?.id == "common")
        #expect(sections.first?.servers.map(\.id) == [ungrouped.id])
        #expect(sections.first { $0.id == "ungrouped" }?.servers.map(\.id) == [ungrouped.id])

        catalog.servers[0].favorite = false
        #expect(!catalog.sections(query: "").contains { $0.id == "common" })
        #expect(catalog.servers[0].connectCount == 10)
        #expect(catalog.servers[0].groupId == nil)

        catalog.servers[0].favorite = true
        catalog.settings.showFrequent = false
        #expect(!catalog.sections(query: "").contains { $0.id == "common" })
    }

    @Test func emptyGroupsAreHiddenWithoutChangingCatalog() {
        var catalog = SSHCatalog()
        let originalGroupIDs = catalog.groups.map(\.id)
        #expect(catalog.sections(query: "").isEmpty)

        var grouped = server("Database")
        grouped.groupId = catalog.groups[0].id
        catalog.servers = [grouped]
        #expect(catalog.sections(query: "").map(\.id) == [originalGroupIDs[0].uuidString])
        #expect(catalog.sections(query: "Production").isEmpty)

        catalog.groups[0].collapsed = true
        #expect(catalog.sections(query: "").first?.group?.collapsed == true)
        #expect(catalog.sections(query: "").first?.servers.count == 1)

        let ungrouped = server("Standalone")
        catalog.servers.append(ungrouped)
        #expect(catalog.sections(query: "Standalone").map(\.id) == ["ungrouped"])
        #expect(catalog.sections(query: "").map(\.id) == [originalGroupIDs[0].uuidString, "ungrouped"])

        catalog.servers.removeAll()
        #expect(catalog.sections(query: "").isEmpty)
        #expect(catalog.groups.map(\.id) == originalGroupIDs)
    }

    @Test func roundTripConfiguration() throws {
        var catalog = SSHCatalog()
        catalog.servers = [server()]
        let data = try JSONEncoder().encode(catalog)
        let decoded = try JSONDecoder().decode(SSHCatalog.self, from: data)
        #expect(decoded.servers.first?.id == catalog.servers.first?.id)
        #expect(decoded.groups.map(\.id) == catalog.groups.map(\.id))
        #expect(ProjectHome.tabTitle(projectName: "Test", title: "root@server") == "Test | root@server")
    }
}
