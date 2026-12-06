import CryptoKit
import Foundation
import Security

/// The only SSH Keychain item is the random 256-bit key. The actor serializes all
/// unlocks and crypto operations; it never retains a server's cleartext password.
actor SSHCredentialVault {
    static let shared = SSHCredentialVault()

    enum VaultError: LocalizedError {
        case keychain(OSStatus), missingKey, invalidKey, invalidPassword, noPassword

        var errorDescription: String? {
            switch self {
            case .keychain(let status): return SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
            case .missingKey: return "The SSH master key is missing. Existing encrypted passwords were preserved."
            case .invalidKey: return "The SSH master key is invalid."
            case .invalidPassword: return "The password is empty or contains unsupported characters."
            case .noPassword: return "No password is saved for this server."
            }
        }
    }

    private var key: SymmetricKey?
    private let service = (Bundle.main.bundleIdentifier ?? "com.mitchellh.ghostty") + ".ssh"
    private let account = "ssh-master-key"

    var isUnlocked: Bool { key != nil }

    func lock() { key = nil }

    func unlock(hasCredentials: Bool) throws {
        if key != nil { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
        var read = query
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        if status == errSecSuccess {
            guard let bytes = item as? Data, bytes.count == 32 else { throw VaultError.invalidKey }
            key = SymmetricKey(data: bytes)
            return
        }
        guard status == errSecItemNotFound else { throw VaultError.keychain(status) }
        guard !hasCredentials else { throw VaultError.missingKey }
        let generated = SymmetricKey(size: .bits256)
        var add = query
        add[kSecValueData as String] = generated.withUnsafeBytes { Data($0) }
        let result = SecItemAdd(add as CFDictionary, nil)
        if result == errSecDuplicateItem {
            // Another process may have initialized the item. Never replace it.
            try unlock(hasCredentials: true)
            return
        }
        guard result == errSecSuccess else { throw VaultError.keychain(result) }
        key = generated
    }

    func seal(_ password: String, for server: SSHServer, hasCredentials: Bool) throws -> Data {
        guard !password.isEmpty, !password.contains("\0"), !password.contains("\n"),
              !password.contains("\r") else { throw VaultError.invalidPassword }
        try unlock(hasCredentials: hasCredentials)
        guard let key else { throw VaultError.missingKey }
        return try Self.encrypt(password, server: server, key: key)
    }

    func open(_ ciphertext: Data, for server: SSHServer) throws -> String {
        try unlock(hasCredentials: true)
        guard let key else { throw VaultError.missingKey }
        return try Self.decrypt(ciphertext, server: server, key: key)
    }

    static func encrypt(_ password: String, server: SSHServer, key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.seal(Data(password.utf8), using: key, authenticating: server.credentialContext)
        guard let combined = box.combined else { throw VaultError.invalidKey }
        return combined
    }

    static func decrypt(_ ciphertext: Data, server: SSHServer, key: SymmetricKey) throws -> String {
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        let plain = try AES.GCM.open(box, using: key, authenticating: server.credentialContext)
        guard let result = String(data: plain, encoding: .utf8) else { throw VaultError.invalidPassword }
        return result
    }
}
