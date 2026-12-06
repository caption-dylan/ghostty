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
        let snapshot = next
        let url = self.url
        do {
            try await Task.detached {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: .atomic)
            }.value
            catalog = next
            refresh()
            return true
        } catch {
            self.error = "Unable to save SSH catalog: \(error.localizedDescription)"
            return false
        }
    }

    func save(_ server: SSHServer) async -> Bool {
        guard server.validationError == nil else { return false }
        return await change { data in
            if let i = data.servers.firstIndex(where: { $0.id == server.id }) {
                data.servers[i] = server
            } else {
                data.servers.append(server)
            }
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

    private func refresh() {
        sections = catalog.sections(query: query)
    }
}
