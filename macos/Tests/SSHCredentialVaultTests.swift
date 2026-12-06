import CryptoKit
import Foundation
import Testing
@testable import Ghostty

@Suite struct SSHCredentialVaultTests {
    @Test func encryptionBindsTargetAndUsesRandomNonce() throws {
        let key = SymmetricKey(size: .bits256)
        var server = SSHServer(name: "Test", host: "localhost", username: "test", authentication: .password)
        let first = try SSHCredentialVault.encrypt("sample-password", server: server, key: key)
        let second = try SSHCredentialVault.encrypt("sample-password", server: server, key: key)
        #expect(first != second)
        #expect(try SSHCredentialVault.decrypt(first, server: server, key: key) == "sample-password")
        server.host = "different-host"
        #expect(throws: (any Error).self) {
            try SSHCredentialVault.decrypt(first, server: server, key: key)
        }
    }

    @Test func exportedCatalogNeverIncludesCredentials() throws {
        var catalog = SSHCatalog()
        catalog.credentials["sample"] = Data([1, 2, 3])
        let output = try JSONEncoder().encode(catalog.publicCatalog)
        let decoded = try JSONDecoder().decode(SSHCatalog.self, from: output)
        #expect(decoded.credentials.isEmpty)
        #expect(decoded.vaultVersion == nil)
    }
}
