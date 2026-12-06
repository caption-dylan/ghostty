import Darwin
import Foundation
import SwiftUI

/// One catalog shared by all launcher windows. No file reads during search or scrolling.
@MainActor
final class SSHStore: ObservableObject {
    static let shared = SSHStore()

    @Published private(set) var catalog = SSHCatalog()
    @Published private(set) var sections: [SSHCatalog.Section] = []
    @Published var query = "" { didSet { refresh() } }
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    @Published var error: String?
    @Published private(set) var vaultUnlocked = false
    private let vault = SSHCredentialVault.shared

    private let url: URL

    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.mitchellh.ghostty", isDirectory: true)
        .appendingPathComponent("ssh-catalog.json")) {
        self.url = url
    }

    func load() async {
        guard !ready, !busy else { return }
        busy = true
        defer { busy = false }
        let url = self.url
        do {
            catalog = try await Task.detached {
                do {
                    return try JSONDecoder().decode(SSHCatalog.self, from: Data(contentsOf: url))
                } catch let error as NSError where error.domain == NSCocoaErrorDomain
                    && error.code == NSFileReadNoSuchFileError {
                    return SSHCatalog()
                }
            }.value
            guard catalog.vaultVersion == nil || catalog.vaultVersion == 1 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if !catalog.settings.rememberCollapsed {
                for index in catalog.groups.indices { catalog.groups[index].collapsed = false }
            }
            ready = true
            refresh()
        } catch {
            self.error = "Unable to read SSH catalog. Existing file was not changed: \(error.localizedDescription)"
        }
    }

    /// Commit a snapshot atomically before publishing it. A failed save leaves the old state intact.
    @discardableResult
    func change(_ edit: (inout SSHCatalog) -> Void) async -> Bool {
        guard ready, !busy else { return false }
        busy = true
        defer { busy = false }
        var next = catalog
        edit(&next)
        return await persist(next)
    }

    private func persist(_ next: SSHCatalog) async -> Bool {
        let snapshot = next
        let url = self.url
        do {
            try await Task.detached {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: temporary) }
                guard FileManager.default.createFile(atPath: temporary.path, contents: data,
                                                     attributes: [.posixPermissions: 0o600]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                guard rename(temporary.path, url.path) == 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
            }.value
            catalog = next
            refresh()
            return true
        } catch {
            self.error = "Unable to save SSH catalog: \(error.localizedDescription)"
            return false
        }
    }

    func save(_ server: SSHServer, password: String? = nil, removePassword: Bool = false) async -> Bool {
        guard ready, !busy, server.validationError == nil else { return false }
        busy = true
        defer { busy = false }
        var next = catalog
        let id = server.id.uuidString
        let previous = next.servers.first { $0.id == server.id }
        do {
            if let password, !password.isEmpty, server.authentication == .password {
                next.credentials[id] = try await vault.seal(password, for: server,
                                                            hasCredentials: !next.credentials.isEmpty)
            } else if removePassword {
                next.credentials.removeValue(forKey: id)
            } else if let previous, previous.credentialContext != server.credentialContext,
                      next.credentials[id] != nil {
                error = "The SSH target changed. Enter a new password or explicitly remove the saved password."
                return false
            }
            vaultUnlocked = await vault.isUnlocked
            if let i = next.servers.firstIndex(where: { $0.id == server.id }) {
                next.servers[i] = server
            } else {
                next.servers.append(server)
            }
            return await persist(next)
        } catch {
            vaultUnlocked = await vault.isUnlocked
            self.error = error.localizedDescription
            return false
        }
    }

    func hasPassword(_ server: SSHServer) -> Bool {
        catalog.credentials[server.id.uuidString] != nil
    }

    func toggleVault() async {
        guard ready, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if await vault.isUnlocked {
                await vault.lock()
            } else {
                try await vault.unlock(hasCredentials: !catalog.credentials.isEmpty)
            }
        } catch { self.error = error.localizedDescription }
        vaultUnlocked = await vault.isUnlocked
    }

    func revealPassword(_ server: SSHServer) async -> String? {
        guard ready, !busy, let ciphertext = catalog.credentials[server.id.uuidString],
              let stored = catalog.servers.first(where: { $0.id == server.id }),
              stored.credentialContext == server.credentialContext else {
            error = "No saved password for this target."
            return nil
        }
        busy = true
        defer { busy = false }
        do {
            let password = try await vault.open(ciphertext, for: stored)
            vaultUnlocked = await vault.isUnlocked
            return password
        } catch {
            vaultUnlocked = await vault.isUnlocked
            self.error = error.localizedDescription
            return nil
        }
    }

    func remove(_ server: SSHServer) async {
        await change {
            $0.servers.removeAll { $0.id == server.id }
            $0.credentials.removeValue(forKey: server.id.uuidString)
        }
    }

    func save(_ group: SSHGroup) async -> Bool {
        guard !group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return await change { data in
            if let i = data.groups.firstIndex(where: { $0.id == group.id }) {
                data.groups[i] = group
            } else {
                data.groups.append(group)
            }
        }
    }

    func remove(_ group: SSHGroup) async {
        await change { data in
            data.groups.removeAll { $0.id == group.id }
            for i in data.servers.indices where data.servers[i].groupId == group.id {
                data.servers[i].groupId = nil
            }
        }
    }

    func launched(_ id: UUID) async {
        await change { data in
            guard let i = data.servers.firstIndex(where: { $0.id == id }) else { return }
            data.servers[i].connectCount += 1
            data.servers[i].lastConnectedAt = Date()
        }
    }

    func importCandidates(_ candidates: [SSHImportCandidate], conflict: SSHConfigParser.Conflict) async -> Bool {
        guard ready, !busy, !candidates.isEmpty else { return false }
        busy = true
        defer { busy = false }
        var next = catalog
        do {
            for candidate in candidates {
                var server = candidate.server
                guard server.validationError == nil else { throw CocoaError(.fileReadCorruptFile) }
                let matching = next.servers.firstIndex { $0.matchingIdentity == server.matchingIdentity }
                if matching != nil, conflict == .skip { continue }
                if !candidate.group.isEmpty {
                    if let group = next.groups.first(where: { $0.name == candidate.group }) {
                        server.groupId = group.id
                    } else {
                        let group = SSHGroup(name: candidate.group)
                        next.groups.append(group)
                        server.groupId = group.id
                    }
                } else if let groupId = server.groupId, !next.groups.contains(where: { $0.id == groupId }) {
                    server.groupId = nil
                }
                if let matching, conflict == .update {
                    let existing = next.servers[matching]
                    server.id = existing.id
                    server.favorite = existing.favorite
                    server.connectCount = existing.connectCount
                    server.lastConnectedAt = existing.lastConnectedAt
                    if existing.credentialContext != server.credentialContext {
                        next.credentials.removeValue(forKey: existing.id.uuidString)
                    }
                } else {
                    server.id = UUID()
                }
                if let password = candidate.password, !password.isEmpty {
                    server.authentication = .password
                    next.credentials[server.id.uuidString] = try await vault.seal(
                        password, for: server, hasCredentials: !catalog.credentials.isEmpty || !next.credentials.isEmpty)
                }
                if let matching, conflict == .update { next.servers[matching] = server }
                else { next.servers.append(server) }
            }
            vaultUnlocked = await vault.isUnlocked
            return await persist(next)
        } catch {
            vaultUnlocked = await vault.isUnlocked
            self.error = error.localizedDescription
            return false
        }
    }

    func reorderServer(from: UUID, to: UUID) async {
        guard catalog.sort == .manual, from != to else { return }
        await change { catalog in
            guard let source = catalog.servers.firstIndex(where: { $0.id == from }),
                  let target = catalog.servers.firstIndex(where: { $0.id == to }),
                  catalog.servers[source].groupId == catalog.servers[target].groupId else { return }
            let moved = catalog.servers.remove(at: source)
            catalog.servers.insert(moved, at: target)
        }
    }

    func reorderGroup(from: UUID, to: UUID) async {
        guard catalog.sort == .manual, from != to else { return }
        await change { catalog in
            guard let source = catalog.groups.firstIndex(where: { $0.id == from }),
                  let target = catalog.groups.firstIndex(where: { $0.id == to }) else { return }
            let moved = catalog.groups.remove(at: source)
            catalog.groups.insert(moved, at: target)
        }
    }

    func moveServer(_ server: SSHServer, by offset: Int) async {
        await change { catalog in
            let indices = catalog.servers.indices.filter { catalog.servers[$0].groupId == server.groupId }
            guard let position = indices.firstIndex(where: { catalog.servers[$0].id == server.id }),
                  indices.indices.contains(position + offset) else { return }
            catalog.servers.swapAt(indices[position], indices[position + offset])
        }
    }

    func moveGroup(_ group: SSHGroup, by offset: Int) async {
        await change { catalog in
            guard let index = catalog.groups.firstIndex(where: { $0.id == group.id }),
                  catalog.groups.indices.contains(index + offset) else { return }
            catalog.groups.swapAt(index, index + offset)
        }
    }

    private func refresh() {
        sections = catalog.sections(query: query)
    }
}
