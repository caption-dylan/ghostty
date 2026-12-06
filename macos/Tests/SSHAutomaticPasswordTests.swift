import Testing
@testable import Ghostty

@Suite struct SSHAutomaticPasswordTests {
    @Test func explicitPasswordTargetUsesStrictDirectAuthentication() throws {
        let server = SSHServer(name: "Example", host: "example.test", port: 2222,
                               username: "user", authentication: .password)
        let arguments = try #require(server.savedPasswordArguments(settings: SSHPreferences()))
        #expect(arguments.contains("StrictHostKeyChecking=yes"))
        #expect(arguments.contains("PreferredAuthentications=password"))
        #expect(arguments.contains("KbdInteractiveAuthentication=no"))
        #expect(arguments.contains("NumberOfPasswordPrompts=1"))
        #expect(arguments.contains("/dev/null"))
        #expect(arguments.suffix(2) == ["--", "example.test"])
    }

    @Test func aliasAndMissingUsernameCannotUseAutomaticPassword() {
        let alias = SSHServer(name: "Example", authentication: .configAlias, alias: "example")
        let missingUser = SSHServer(name: "Example", host: "example.test", authentication: .password)
        #expect(alias.savedPasswordArguments(settings: SSHPreferences()) == nil)
        #expect(missingUser.savedPasswordArguments(settings: SSHPreferences()) == nil)
    }
}
