import Darwin
import Foundation

struct SSHImportCandidate: Identifiable, Sendable {
    var server: SSHServer
    var group = ""
    var password: String?
    var id: UUID { server.id }
}

enum SSHConfigParser {
    enum Conflict: String, CaseIterable, Identifiable {
        case skip, update, add
        var id: Self { self }
    }

    /// A deliberately restricted tokenizer: no command execution, substitutions or shell expansion.
    static func tokens(_ line: String) -> [String]? {
        var result: [String] = []
        var token = ""
        var quote: Character?
        var escaped = false
        for char in line {
            if escaped {
                token.append(char)
                escaped = false
            } else if char == "\\", quote != "'" {
                escaped = true
            } else if let current = quote {
                if char == current { quote = nil } else { token.append(char) }
            } else if char == "'" || char == "\"" {
                quote = char
            } else if char.isWhitespace {
                if !token.isEmpty { result.append(token); token = "" }
            } else {
                token.append(char)
            }
        }
        guard quote == nil, !escaped else { return nil }
        if !token.isEmpty { result.append(token) }
        return result
    }

    static func target(_ raw: String) -> SSHServer? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let isURL = text.hasPrefix("ssh://")
        let value = isURL ? text : "ssh://" + text
        guard let url = URLComponents(string: value), let host = url.host, !host.isEmpty,
              url.path.isEmpty || url.path == "/", url.query == nil, url.fragment == nil,
              url.password == nil else { return nil }
        var server = SSHServer()
        server.host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        server.name = server.host
        server.username = url.user ?? ""
        server.port = url.port ?? 22
        return server.validationError == nil ? server : nil
    }

    static func command(_ line: String) -> SSHServer? {
        guard let parts = tokens(line), let first = parts.first,
              first == "ssh" || first == "/usr/bin/ssh" else { return nil }
        var index = 1
        var targetText: String?
        var port: Int?
        var username: String?
        var identity: String?
        var authentication: SSHServer.Authentication = .standard
        while index < parts.count {
            let part = parts[index]
            if ["-p", "-l", "-i", "-o"].contains(part) {
                index += 1
                guard index < parts.count else { return nil }
                switch part {
                case "-p":
                    guard let value = Int(parts[index]) else { return nil }
                    port = value
                case "-l": username = parts[index]
                case "-i": identity = parts[index]
                default:
                    // Accept only options produced by our own command builder.
                    let option = parts[index]
                    switch option {
                    case "StrictHostKeyChecking=ask", "IdentitiesOnly=yes": break
                    case "PubkeyAuthentication=no", "PreferredAuthentications=keyboard-interactive,password":
                        authentication = .password
                    case "PreferredAuthentications=publickey":
                        authentication = .agent
                    default:
                        let pair = option.split(separator: "=", maxSplits: 1)
                        guard pair.count == 2,
                              ["ConnectTimeout", "ServerAliveInterval", "ServerAliveCountMax"].contains(String(pair[0])),
                              let number = Int(pair[1]), number >= 0 else { return nil }
                    }
                }
            } else if part == "--" {
                guard index + 2 == parts.count else { return nil }
            } else {
                guard !part.hasPrefix("-"), targetText == nil else { return nil }
                targetText = part
            }
            index += 1
        }
        guard let targetText, var server = target(targetText) else { return nil }
        if let port { server.port = port }
        if let username { server.username = username }
        server.authentication = authentication
        if let identity {
            server.identityFile = identity
            server.authentication = .identityFile
        }
        return server.validationError == nil ? server : nil
    }

    /// Pasted blocks separated by empty lines or # group headings.
    /// Invalid/ambiguous blocks are reported, not guessed or silently committed.
    static func recognize(_ source: String) -> (items: [SSHImportCandidate], rejected: Int) {
        var result: [SSHImportCandidate] = []
        var rejected = 0
        var group = ""
        var block: [String] = []
        func flush() {
            defer { block.removeAll() }
            guard !block.isEmpty else { return }
            if block.count == 1 {
                let line = block[0]
                let executable = tokens(line)?.first
                if let server = executable == "ssh" || executable == "/usr/bin/ssh"
                    ? command(line) : (line.hasPrefix("ssh://") || line.contains("@") ? target(line) : nil) {
                    result.append(.init(server: server, group: group))
                } else { rejected += 1 }
                return
            }
            guard var server = target(block[1]) else { rejected += 1; return }
            server.name = block[0]
            var index = 2
            if index < block.count, let port = Int(block[index]) {
                server.port = port
                index += 1
            }
            if index < block.count {
                server.username = block[index]
                index += 1
            }
            var password: String?
            if index < block.count {
                password = block[index]
                server.authentication = .password
                index += 1
            }
            guard index == block.count, server.validationError == nil else { rejected += 1; return }
            result.append(.init(server: server, group: group, password: password))
        }
        for raw in source.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("#") {
                flush()
                group = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if block.isEmpty, (tokens(line)?.first == "ssh" || tokens(line)?.first == "/usr/bin/ssh" || line.hasPrefix("ssh://")) {
                flush()
                block.append(line)
                flush()
            } else {
                // Preserve leading and trailing spaces in the optional password line.
                block.append(block.count >= 3 ? raw : line)
            }
        }
        flush()
        return (result, rejected)
    }

    /// Only literal Host entries are materialized. Local config aliases let OpenSSH
    /// resolve Include, Match and ProxyJump later, never during import.
    static func config(_ source: String, localAliases: Bool) -> (items: [SSHImportCandidate], rejected: Int) {
        var result: [SSHImportCandidate] = []
        var rejected = 0
        var aliases: [String] = []
        var fields: [String: String] = [:]
        func flush() {
            defer { aliases.removeAll(); fields.removeAll() }
            for alias in aliases {
                var server = SSHServer(name: alias)
                if localAliases {
                    server.authentication = .configAlias
                    server.alias = alias
                } else {
                    guard fields["proxyjump"] == nil, fields["proxycommand"] == nil else {
                        rejected += 1
                        continue
                    }
                    server.host = fields["hostname"] ?? alias
                    server.username = fields["user"] ?? ""
                    if let port = fields["port"] {
                        guard let value = Int(port) else { rejected += 1; continue }
                        server.port = value
                    }
                    if let identity = fields["identityfile"] {
                        server.identityFile = identity
                        server.authentication = .identityFile
                    }
                }
                if server.validationError == nil { result.append(.init(server: server)) } else { rejected += 1 }
            }
        }
        for raw in source.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let parsed = tokens(line), let keyword = parsed.first else { rejected += 1; continue }
            let values = Array(parsed.dropFirst())
            switch keyword.lowercased() {
            case "host":
                flush()
                aliases = values.filter { !$0.contains(where: { "*?!".contains($0) }) }
            case "match":
                flush()
            case "include":
                // External files are never opened or executed by this parser.
                rejected += 1
            default:
                if let value = values.first, fields[keyword.lowercased()] == nil {
                    fields[keyword.lowercased()] = value
                }
            }
        }
        flush()
        return (result, rejected)
    }

    /// Enumerate literal local Include files without executing configuration.
    /// Limit reads to regular files inside ~/.ssh, a small depth and total size.
    static func localConfigSource(root: URL) throws -> String {
        let directory = root.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        var visited = Set<String>()
        var totalBytes = 0

        func read(_ file: URL, depth: Int) throws -> String {
            let canonical = file.resolvingSymlinksInPath().standardizedFileURL
            guard depth <= 8, visited.count < 64,
                  canonical.path.hasPrefix(directory.path + "/"),
                  visited.insert(canonical.path).inserted else { return "" }
            let info = try canonical.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard info.isRegularFile == true, let size = info.fileSize,
                  size <= 2_000_000 - totalBytes else { return "" }
            totalBytes += size
            let contents = try String(contentsOf: canonical, encoding: .utf8)
            var expanded: [String] = []
            for raw in contents.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard let parts = tokens(line), parts.first?.lowercased() == "include" else {
                    expanded.append(raw)
                    continue
                }
                var included = false
                for pattern in parts.dropFirst() where !pattern.hasPrefix("#") && !pattern.contains("%") {
                    let path = (pattern as NSString).expandingTildeInPath
                    let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : directory.appendingPathComponent(path)
                    let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
                    guard parent == directory || parent.path.hasPrefix(directory.path + "/") else { continue }
                    let name = url.lastPathComponent
                    let targets: [URL]
                    if name.contains(where: { "*?[".contains($0) }) {
                        targets = ((try? FileManager.default.contentsOfDirectory(at: parent,
                            includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? [])
                            .filter { fnmatch(name, $0.lastPathComponent, 0) == 0 }
                            .sorted { $0.path < $1.path }
                    } else {
                        targets = [url]
                    }
                    for target in targets {
                        if let text = try? read(target, depth: depth + 1), !text.isEmpty {
                            expanded.append(text)
                            included = true
                        }
                    }
                }
                if !included { expanded.append(raw) }
            }
            return expanded.joined(separator: "\n")
        }
        return try read(root, depth: 0)
    }

    static func configText(_ servers: [SSHServer]) -> String {
        var used = Set<String>()
        return servers.compactMap { server in
            guard server.validationError == nil, server.authentication != .configAlias else { return nil }
            // UUID aliases avoid collisions and keep arbitrary display names out of the config syntax.
            let alias = "ghostty-" + server.id.uuidString.lowercased()
            guard used.insert(alias).inserted else { return nil }
            var lines = ["Host \(alias)", "    HostName \(server.host)", "    Port \(server.port)"]
            if !server.username.isEmpty { lines.append("    User \(server.username)") }
            if server.authentication == .identityFile {
                let path = (server.identityFile as NSString).expandingTildeInPath
                let escaped = path.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                lines.append("    IdentityFile \"\(escaped)\"")
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }
}

extension SSHServer {
    var matchingIdentity: String {
        if authentication == .configAlias { return "alias:" + alias.lowercased() }
        return "\(username)@\(host.lowercased()):\(port)"
    }
}
