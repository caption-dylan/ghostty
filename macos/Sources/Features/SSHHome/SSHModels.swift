import Foundation

/// Persist connection metadata only. Saved passwords are encrypted separately.
struct SSHServer: Codable, Identifiable, Sendable {
    enum Authentication: String, Codable, CaseIterable, Identifiable, Sendable {
        case standard, password, identityFile, agent, configAlias

        var id: Self { self }

        var title: String {
            switch self {
            case .standard: return "OpenSSH default"
            case .password: return "Password"
            case .identityFile: return "Private key"
            case .agent: return "SSH agent"
            case .configAlias: return "SSH config alias"
            }
        }
    }

    var id = UUID()
    var name = ""
    var host = ""
    var port = 22
    var username = ""
    var authentication: Authentication = .standard
    var identityFile = ""
    var alias = ""
    var groupId: UUID?
    var remark = ""
    var favorite = false
    var connectCount = 0
    var lastConnectedAt: Date?

    /// Length-delimited authenticated data binds ciphertext to this exact target.
    var credentialContext: Data {
        let fields = [id.uuidString, authentication.rawValue, host, String(port), username, alias]
        return Data(fields.map { "\($0.utf8.count):\($0)" }.joined().utf8)
    }

    var address: String {
        if authentication == .configAlias { return alias }
        let target = host.contains(":") ? "[\(host)]" : host
        return "\(username.isEmpty ? "" : "\(username)@")\(target):\(port)"
    }

    /// Restrict values interpreted by OpenSSH as options or host/user expressions.
    private static func matches(_ value: String, _ pattern: String) -> Bool {
        guard let range = value.range(of: pattern, options: .regularExpression) else { return false }
        return range == value.startIndex..<value.endIndex
    }

    var validationError: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a server name." }
        if authentication == .configAlias {
            return Self.matches(alias, #"^[A-Za-z0-9_][A-Za-z0-9_.-]*$"#) ? nil : "Invalid SSH config alias."
        }
        guard Self.matches(host, #"^[A-Za-z0-9_:][A-Za-z0-9_.:-]*(%[A-Za-z0-9_.-]+)?$"#) else {
            return "Enter an IP address or hostname (IPv6 without brackets)."
        }
        guard (1...65535).contains(port) else { return "Port must be between 1 and 65535." }
        guard username.isEmpty || Self.matches(username, #"^[A-Za-z0-9_][A-Za-z0-9_.-]*$"#) else {
            return "Invalid username."
        }
        if authentication == .identityFile {
            let path = (identityFile as NSString).expandingTildeInPath
            guard path.hasPrefix("/"), !path.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            }) else { return "Choose an absolute private key path." }
        }
        return nil
    }

    var arguments: [String]? {
        guard validationError == nil else { return nil }
        var args = ["-o", "StrictHostKeyChecking=ask"]
        if authentication == .configAlias { return args + ["--", alias] }
        args += ["-p", String(port)]
        if !username.isEmpty { args += ["-l", username] }
        switch authentication {
        case .identityFile:
            args += ["-i", (identityFile as NSString).expandingTildeInPath, "-o", "IdentitiesOnly=yes"]
        case .password:
            args += ["-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=keyboard-interactive,password"]
        case .agent:
            args += ["-o", "PreferredAuthentications=publickey"]
        default: break
        }
        return args + ["--", host]
    }

    /// Automated login intentionally bypasses local SSH config, aliases, proxies,
    /// multiplexing and keyboard-interactive. Only the explicit verified target
    /// receives a single password prompt.
    func savedPasswordArguments(settings: SSHPreferences) -> [String]? {
        guard validationError == nil, authentication == .password, !username.isEmpty else { return nil }
        return ["/usr/bin/ssh", "-F", "/dev/null",
                "-o", "StrictHostKeyChecking=yes",
                "-o", "PreferredAuthentications=password",
                "-o", "PubkeyAuthentication=no",
                "-o", "KbdInteractiveAuthentication=no",
                "-o", "NumberOfPasswordPrompts=1",
                "-o", "ControlMaster=no",
                "-o", "ControlPath=none",
                "-o", "ForwardAgent=no",
                "-o", "ConnectTimeout=\(max(1, settings.timeout))",
                "-o", "ServerAliveInterval=\(max(0, settings.keepAliveInterval))",
                "-o", "ServerAliveCountMax=\(max(1, settings.keepAliveCount))",
                "-p", String(port), "-l", username, "--", host]
    }

    static func shellCommand(_ args: [String]) -> String {
        args.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
    }

    /// SurfaceConfiguration accepts a shell command string, not argv.
    /// Single-quote each validated argument, including paths containing spaces or quotes.
    var command: String? { command(settings: nil) }

    func command(settings: SSHPreferences?) -> String? {
        arguments.map { original in
            var args = original
            if let settings, authentication != .configAlias {
                args.insert(contentsOf: ["-o", "ConnectTimeout=\(max(1, settings.timeout))",
                                         "-o", "ServerAliveInterval=\(max(0, settings.keepAliveInterval))",
                                         "-o", "ServerAliveCountMax=\(max(1, settings.keepAliveCount))"], at: 0)
            }
            return (["/usr/bin/ssh"] + args).map {
                "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'"
            }.joined(separator: " ")
        }
    }
}

struct SSHGroup: Codable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var collapsed = false
}

struct SSHCatalog: Codable, Sendable {
    var groups = [SSHGroup(name: "Test"), SSHGroup(name: "Production")]
    var servers: [SSHServer] = []
    var sort: Sort = .frequency
    // Optional fields preserve decoding of catalogs created in phase one.
    var encryptedPasswords: [String: Data]?
    var vaultVersion: Int?
    var preferences: SSHPreferences?
    var settings: SSHPreferences {
        get { preferences ?? SSHPreferences() }
        set { preferences = newValue }
    }

    var credentials: [String: Data] {
        get { encryptedPasswords ?? [:] }
        set { encryptedPasswords = newValue; vaultVersion = 1 }
    }

    var publicCatalog: SSHCatalog {
        var copy = self
        copy.encryptedPasswords = nil
        copy.vaultVersion = nil
        return copy
    }

    enum Sort: String, Codable, CaseIterable, Identifiable, Sendable {
        case frequency, recent, name, manual
        var id: Self { self }
        var title: String {
            switch self {
            case .frequency: return "Connection count"
            case .recent: return "Recently started"
            case .name: return "Name"
            case .manual: return "Manual"
            }
        }
    }

    struct Section: Identifiable {
        let id: String
        let group: SSHGroup?
        let title: String
        let servers: [SSHServer]
    }

    func newServer(groupId: UUID? = nil) -> SSHServer {
        SSHServer(port: settings.port, username: settings.username, authentication: settings.authentication, groupId: groupId)
    }

    func sections(query: String) -> [Section] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let names = Dictionary(groups.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let matches = servers.filter { server in
            let fields = [server.name, server.host, String(server.port), server.username,
                          server.alias, server.remark, server.groupId.flatMap { names[$0] } ?? "Ungrouped"]
            return terms.allSatisfy { term in fields.contains { $0.localizedStandardContains(term) } }
        }
        let ordered = sort == .manual ? matches : matches.sorted { a, b in
            if a.favorite != b.favorite { return a.favorite }
            if sort == .frequency, a.connectCount != b.connectCount { return a.connectCount > b.connectCount }
            if sort == .recent || sort == .frequency {
                let lhs = a.lastConnectedAt ?? .distantPast
                let rhs = b.lastConnectedAt ?? .distantPast
                if lhs != rhs { return lhs > rhs }
            }
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id.uuidString < b.id.uuidString : order == .orderedAscending
        }
        var result: [Section] = []
        // Only explicit favorites belong in the top section. Connection history
        // affects ordering, never membership or the server's original group.
        let common = matches.filter { $0.favorite }.sorted {
            if $0.connectCount != $1.connectCount { return $0.connectCount > $1.connectCount }
            return $0.id.uuidString < $1.id.uuidString
        }
        if settings.showFrequent, !common.isEmpty {
            result.append(.init(id: "common", group: nil, title: "Favorites", servers: Array(common.prefix(10))))
        }
        let grouped = Dictionary(grouping: ordered, by: \.groupId)
        for group in groups {
            let items = grouped[group.id] ?? []
            if terms.isEmpty || !items.isEmpty {
                result.append(.init(id: group.id.uuidString, group: group, title: group.name, servers: items))
            }
        }
        let ungrouped = ordered.filter { $0.groupId.flatMap { names[$0] } == nil }
        if terms.isEmpty || !ungrouped.isEmpty {
            result.append(.init(id: "ungrouped", group: nil, title: "Ungrouped", servers: ungrouped))
        }
        return result
    }
}

enum SSHLaunchMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case tab, window, split
    var id: Self { self }
    var title: String {
        switch self {
        case .tab: return "New tab"
        case .window: return "New window"
        case .split: return "New split"
        }
    }
}

struct SSHPreferences: Codable, Sendable {
    var port = 22
    var username = ""
    var authentication = SSHServer.Authentication.standard
    var launchMode = SSHLaunchMode.tab
    var timeout = 15
    var keepAliveInterval = 30
    var keepAliveCount = 3
    var showFrequent = true
    var rememberCollapsed = true
    // Optional for backwards-compatible decoding of existing preferences.
    var automaticPasswordLogin: Bool?
    var useSavedPassword: Bool {
        get { automaticPasswordLogin ?? true }
        set { automaticPasswordLogin = newValue }
    }
}
