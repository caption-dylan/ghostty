import AppKit
import SwiftUI

@MainActor
struct SSHImportView: View {
    @ObservedObject var store: SSHStore
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var candidates: [SSHImportCandidate] = []
    @State private var rejected = 0
    @State private var previewed = false
    @State private var conflict: SSHConfigParser.Conflict = .skip
    @State private var localAliases = false
    @State private var isConfig = false
    @State private var readError: String?
    @State private var parsing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import SSH servers").font(.headline)
            HStack {
                Button("Open file…") { openFile() }.disabled(store.busy || parsing)
                Button("Read ~/.ssh/config") { readConfig() }.disabled(store.busy || parsing)
                Spacer()
                Toggle("SSH Config format", isOn: $isConfig)
            }
            if !previewed {
                Text("Paste SSH commands, SSH URLs, grouped server blocks or SSH Config. Review before saving.")
                    .font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $source)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 220)
                    .border(Color.secondary.opacity(0.25))
            } else {
                Text("\(candidates.count) recognized · \(rejected) skipped or unsupported blocks")
                List {
                    ForEach($candidates) { $candidate in
                        HStack {
                            VStack(alignment: .leading) {
                                TextField("Name", text: $candidate.server.name)
                                Text(candidate.server.address).font(.caption).foregroundStyle(.secondary)
                                if candidate.password != nil { Text("Saved password: ••••••••").font(.caption) }
                            }
                            TextField("Group", text: $candidate.group).frame(width: 110)
                            Button {
                                let id = candidate.id
                                candidates.removeAll { $0.id == id }
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain)
                            .help("Exclude this server")
                        }
                    }
                }
                .frame(height: 220)
                Picker("Duplicates", selection: $conflict) {
                    Text("Skip").tag(SSHConfigParser.Conflict.skip)
                    Text("Update (may replace saved password)").tag(SSHConfigParser.Conflict.update)
                    Text("Add new").tag(SSHConfigParser.Conflict.add)
                }
            }
            if let message = readError ?? store.error {
                Text(message).foregroundStyle(.secondary).font(.caption)
            }
            HStack {
                Spacer()
                Button("Cancel") { clear(); dismiss() }.keyboardShortcut(.cancelAction).disabled(parsing || store.busy)
                if previewed {
                    Button("Start over") { clear() }
                    Button("Import") {
                        Task {
                            if await store.importCandidates(candidates, conflict: conflict) { clear(); dismiss() }
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(candidates.isEmpty || store.busy || candidates.contains { $0.server.validationError != nil })
                } else {
                    Button("Preview") {
                        let text = source
                        let config = isConfig
                        let aliases = localAliases
                        parsing = true
                        Task {
                            let result = await Task.detached {
                                config ? SSHConfigParser.config(text, localAliases: aliases)
                                    : SSHConfigParser.recognize(text)
                            }.value
                            candidates = result.items
                            rejected = result.rejected
                            source = ""
                            previewed = true
                            parsing = false
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(source.isEmpty || parsing)
                }
            }
        }
        .padding(20)
        .frame(width: 570)
        .interactiveDismissDisabled(parsing || store.busy)
        .onDisappear { clear() }
    }

    private func clear() {
        source = ""
        candidates = []
        previewed = false
        localAliases = false
        isConfig = false
        rejected = 0
        readError = nil
        store.error = nil
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url, aliases: false)
    }

    private func readConfig() {
        load(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh/config"), aliases: true)
    }

    private func load(_ url: URL, aliases: Bool) {
        clear()
        parsing = true
        Task {
            defer { parsing = false }
            do {
                if aliases {
                    let result = try await Task.detached {
                        let text = try SSHConfigParser.localConfigSource(root: url)
                        return SSHConfigParser.config(text, localAliases: true)
                    }.value
                    candidates = result.items
                    rejected = result.rejected
                    previewed = true
                    return
                }
                let text = try await Task.detached {
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 2_000_000 else { throw CocoaError(.fileReadTooLarge) }
                    return try String(contentsOf: url, encoding: .utf8)
                }.value
                if let catalog = try? JSONDecoder().decode(SSHCatalog.self, from: Data(text.utf8)) {
                    let names = Dictionary(catalog.groups.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
                    candidates = catalog.servers.filter { $0.validationError == nil }.map {
                        SSHImportCandidate(server: $0, group: $0.groupId.flatMap { names[$0] } ?? "")
                    }
                    rejected = catalog.servers.count - candidates.count
                    previewed = true
                } else {
                    source = text
                    localAliases = aliases
                    isConfig = aliases || text.components(separatedBy: .newlines).contains {
                        $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("host ")
                    }
                }
            } catch { readError = error.localizedDescription }
        }
    }
}

@MainActor
struct SSHExportView: View {
    @ObservedObject var store: SSHStore
    @Environment(\.dismiss) private var dismiss
    @State private var scope = "all"
    @State private var format = "json"
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export SSH configuration").font(.headline)
            Picker("Scope", selection: $scope) {
                Text("All servers").tag("all")
                ForEach(store.catalog.groups) { Text($0.name).tag("group:" + $0.id.uuidString) }
                ForEach(store.catalog.servers) { Text($0.name + " — " + $0.address).tag("server:" + $0.id.uuidString) }
            }
            Picker("Format", selection: $format) {
                Text("JSON").tag("json")
                Text("SSH Config").tag("config")
            }
            Text("No passwords, encryption key or private key contents are exported. SSH Config exports direct hosts only; existing aliases are preserved in JSON.")
                .font(.caption).foregroundStyle(.secondary)
            if let result { Text(result).font(.caption) }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") { export() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func export() {
        var catalog = store.catalog.publicCatalog
        if scope.hasPrefix("group:") {
            let id = String(scope.dropFirst(6))
            catalog.servers.removeAll { $0.groupId?.uuidString != id }
            catalog.groups.removeAll { $0.id.uuidString != id }
        } else if scope.hasPrefix("server:") {
            catalog.servers.removeAll { $0.id.uuidString != String(scope.dropFirst(7)) }
            let ids = Set(catalog.servers.compactMap(\.groupId))
            catalog.groups.removeAll { !ids.contains($0.id) }
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = format == "json" ? "ghostty-ssh.json" : "ghostty-ssh-config"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let actualConfig = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh/config")
        guard url.resolvingSymlinksInPath().standardizedFileURL != actualConfig.resolvingSymlinksInPath().standardizedFileURL else {
            result = "Export to a separate file; ~/.ssh/config is never overwritten."
            return
        }
        do {
            let data = format == "json" ? try JSONEncoder().encode(catalog)
                : Data(SSHConfigParser.configText(catalog.servers).utf8)
            try data.write(to: url, options: .atomic)
            result = "Exported to \(url.lastPathComponent)"
        } catch { result = error.localizedDescription }
    }
}
