import Testing
@testable import Ghostty

@Suite struct SSHConfigParserTests {
    @Test func supportsCommandsAndRejectsUnknownOptions() {
        let value = SSHConfigParser.command("ssh root@localhost -p 2222")
        #expect(value?.username == "root")
        #expect(value?.port == 2222)
        #expect(SSHConfigParser.command("ssh -oProxyCommand=evil localhost") == nil)
        #expect(SSHConfigParser.command("ssh root@localhost;id") == nil)
        if let value, let command = value.command {
            #expect(SSHConfigParser.command(command)?.port == 2222)
        }
    }

    @Test func recognizesGroupedPasswordsAndConfigAliases() {
        let parsed = SSHConfigParser.recognize("# Test\nAPI\n127.0.0.1:22\nroot\nsample\n\nssh://root@localhost:2222")
        #expect(parsed.items.count == 2)
        #expect(parsed.items.first?.group == "Test")
        #expect(parsed.items.first?.password == "sample")
        let config = SSHConfigParser.config("Host test\n HostName localhost\n ProxyJump jump\nHost *\n", localAliases: true)
        #expect(config.items.count == 1)
        #expect(config.items.first?.server.alias == "test")
    }
}
