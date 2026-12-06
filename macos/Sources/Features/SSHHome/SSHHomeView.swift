import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum SSHHomeDesign {
    static let cardWidth: CGFloat = 356
    static let cardSpacing: CGFloat = 12
    static let cardInset: CGFloat = 12
    static let cardRadius: CGFloat = 12
    static let columns = [GridItem(.adaptive(minimum: cardWidth), spacing: cardSpacing, alignment: .topLeading)]
}

@MainActor
struct SSHHomeView: View {
    @ObservedObject var store: SSHStore
    let connect: (SSHServer, SSHLaunchMode?) -> Void
    @State private var editingServer: SSHServer?
    @State private var editingGroup: SSHGroup?
    @State private var deletingServer: SSHServer?
    @State private var deletingGroup: SSHGroup?
    @State private var confirmingDelete = false
    @State private var showImport = false
    @State private var showExport = false
    @State private var showSettings = false
    @State private var selectedSessions: SSHServer?
    @State private var selectedServerId: UUID?
    @State private var selectedSectionId: String?
    @ObservedObject private var sessions = SSHSessions.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("SSH Servers").font(.headline)
                Spacer()
                Menu {
                    ForEach(SSHCatalog.Sort.allCases) { sort in
                        Button {
                            Task { await store.change { $0.sort = sort } }
                        } label: {
                            if store.catalog.sort == sort {
                                Label(sort.title, systemImage: "checkmark")
                            } else {
                                Text(sort.title)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort")
                .accessibilityLabel("Sort")
                SSHIcon(store.vaultUnlocked ? "lock.open" : "lock.fill",
                        store.vaultUnlocked ? "Lock password vault" : "Unlock password vault") {
                    Task { await store.toggleVault() }
                }
                SSHIcon("text.viewfinder", "Quick recognition") { showImport = true }
                SSHIcon("square.and.arrow.down", "Import configuration") { showImport = true }
                SSHIcon("square.and.arrow.up", "Export configuration") { showExport = true }
                groupMenu
                SSHIcon("gearshape", "SSH settings") { showSettings = true }
                SSHIcon("plus", "Add server") { editingServer = store.catalog.newServer() }
            }
            .disabled(!store.ready || store.busy)

            ProjectHomeSearchField(text: $store.query, prompt: "Search servers")

            if !store.ready {
                VStack(spacing: 10) {
                    if store.busy {
                        ProgressView()
                    } else {
                        Text("SSH catalog unavailable").foregroundStyle(.secondary)
                        Button("Retry") { Task { await store.load() } }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.sections.isEmpty {
                Text(store.catalog.servers.isEmpty ? "No SSH servers" : "No matching servers")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: SSHHomeDesign.columns, alignment: .leading, spacing: SSHHomeDesign.cardSpacing) {
                        ForEach(store.sections) { section in
                            Section {
                                if section.group?.collapsed != true || !store.query.isEmpty {
                                    ForEach(section.servers) { server in
                                        serverCard(server, in: section)
                                    }
                                }
                            } header: {
                                sectionHeader(section)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .disabled(store.busy)
                }
            }
            Divider()
            Text("\(store.catalog.servers.count) servers · \(store.vaultUnlocked ? "Vault unlocked" : "Vault locked")")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 480, minHeight: 320)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            SSHTextEditing.install()
            await store.load()
        }
        .sheet(isPresented: $showSettings) {
            VStack(spacing: 12) {
                SSHDialogHeader("SSH Settings", disabled: store.busy) { showSettings = false }
                SSHSettingsView(store: store)
            }
            .padding(20)
            .frame(width: 460)
        }
        .sheet(item: $selectedSessions) { server in
            SSHSessionsView(server: server, connect: connect)
        }
        .sheet(isPresented: $showImport) { SSHImportView(store: store) }
        .sheet(isPresented: $showExport) { SSHExportView(store: store) }
        .sheet(item: $editingServer) { server in
            SSHServerEditor(server: server, store: store, connect: connect)
        }
        .sheet(item: $editingGroup) { group in
            SSHGroupEditor(group: group, store: store)
        }
        .alert("Delete SSH item?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                let server = deletingServer
                let group = deletingGroup
                deletingServer = nil
                deletingGroup = nil
                Task {
                    if let server {
                        await store.remove(server)
                    } else if let group {
                        await store.remove(group)
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                deletingServer = nil
                deletingGroup = nil
            }
        } message: {
            Text(deletingGroup != nil ? "Servers will be moved to Ungrouped." : "The saved connection will be removed.")
        }
        .alert("SSH management", isPresented: Binding(
            get: { store.error != nil && editingServer == nil && editingGroup == nil },
            set: { if !$0 { store.error = nil } }
        )) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }

    // Empty groups have no section header, so retain a management entry in the toolbar.
    private var groupMenu: some View {
        Menu {
            Button("Add group") { editingGroup = SSHGroup() }
            if !store.catalog.groups.isEmpty {
                Divider()
                ForEach(store.catalog.groups) { group in
                    Menu(group.name) {
                        Button("Add server") { editingServer = store.catalog.newServer(groupId: group.id) }
                        Button("Edit group") { editingGroup = group }
                        if store.catalog.sort == .manual {
                            Button("Move up") { Task { await store.moveGroup(group, by: -1) } }
                            Button("Move down") { Task { await store.moveGroup(group, by: 1) } }
                        }
                        Button("Delete group", role: .destructive) {
                            deletingGroup = group
                            confirmingDelete = true
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "folder.badge.plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Manage groups")
        .accessibilityLabel("Manage groups")
    }

    private func serverCard(_ server: SSHServer, in section: SSHCatalog.Section) -> some View {
        let manual = store.catalog.sort == .manual && section.id != "common"
        return SSHServerCard(
            server: server, connect: connect,
            sessionCount: sessions.activeCounts[server.id, default: 0],
            selected: selectedServerId == server.id && selectedSectionId == section.id,
            select: { selectedServerId = server.id; selectedSectionId = section.id },
            showSessions: { selectedSessions = server },
            move: manual ? { offset in
                Task { await store.moveServer(server, by: offset) }
            } : nil,
            edit: { editingServer = server },
            favorite: { toggleFavorite(server) },
            delete: { deletingServer = server; confirmingDelete = true }
        )
        .dropDestination(for: String.self) { items, _ in
            guard manual, let item = items.first, item.hasPrefix("ghostty-ssh-server:"),
                  let id = UUID(uuidString: String(item.dropFirst("ghostty-ssh-server:".count))) else { return false }
            Task { await store.reorderServer(from: id, to: server.id) }
            return true
        }
    }

    private func sectionHeader(_ section: SSHCatalog.Section) -> some View {
        HStack(spacing: 5) {
            if let group = section.group {
                SSHIcon(group.collapsed ? "chevron.right" : "chevron.down", "Toggle group") {
                    var next = group
                    next.collapsed.toggle()
                    Task { await store.save(next) }
                }
            }
            Image(systemName: section.id == "common" ? "star" : "folder")
                .accessibilityHidden(true)
            Text(section.title).font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text("\(section.servers.count)").font(.caption.monospacedDigit())
            Spacer(minLength: 8)
            if section.id != "common" {
                SSHIcon("plus", "Add server to group") {
                    editingServer = store.catalog.newServer(groupId: section.group?.id)
                }
            }
            if let group = section.group {
                if store.catalog.sort == .manual {
                    Image(systemName: "line.3.horizontal")
                        .help("Drag group to reorder")
                        .draggable("ghostty-ssh-group:" + group.id.uuidString)
                    SSHIcon("chevron.up", "Move group up") { Task { await store.moveGroup(group, by: -1) } }
                    SSHIcon("chevron.down", "Move group down") { Task { await store.moveGroup(group, by: 1) } }
                }
                SSHIcon("square.and.pencil", "Edit group") { editingGroup = group }
                SSHIcon("trash", "Delete group") {
                    deletingGroup = group
                    confirmingDelete = true
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.secondary)
        .dropDestination(for: String.self) { items, _ in
            guard store.catalog.sort == .manual, let group = section.group,
                  let item = items.first, item.hasPrefix("ghostty-ssh-group:"),
                  let id = UUID(uuidString: String(item.dropFirst("ghostty-ssh-group:".count))) else { return false }
            Task { await store.reorderGroup(from: id, to: group.id) }
            return true
        }
    }

    private func toggleFavorite(_ server: SSHServer) {
        var updated = server
        updated.favorite.toggle()
        Task { await store.save(updated) }
    }
}

struct SSHIcon: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @State private var hovering = false

    init(_ symbol: String, _ title: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 28, height: 28)
                .background(hovering ? Color.primary.opacity(0.08) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct SSHServerCard: View {
    let server: SSHServer
    let connect: (SSHServer, SSHLaunchMode?) -> Void
    let sessionCount: Int
    let selected: Bool
    let select: () -> Void
    let showSessions: () -> Void
    let move: ((Int) -> Void)?
    let edit: () -> Void
    let favorite: () -> Void
    let delete: () -> Void
    @State private var hovered = false
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var copied = false
    @State private var copyFailed = false
    @State private var copyTask: Task<Void, Never>?

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SSHHomeDesign.cardRadius)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            identity
            Divider()
            actions
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(SSHHomeDesign.cardInset)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay {
            shape.fill(Color.primary.opacity(hovered ? 0.045 : 0))
                .allowsHitTesting(false)
        }
        .overlay {
            shape.strokeBorder(
                selected ? Color.accentColor : hovered ? Color.accentColor.opacity(0.65)
                    : Color.primary.opacity(contrast == .increased ? 0.5 : 0.18),
                lineWidth: selected || hovered || contrast == .increased ? 1.5 : 1
            )
            .allowsHitTesting(false)
        }
        .onHover { hovered = $0 }
        .onDisappear {
            copyTask?.cancel()
            copied = false
            copyFailed = false
            hovered = false
        }
    }

    private var identity: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .font(.title3)
                .foregroundStyle(selected || hovered ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(server.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(server.address).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if sessionCount > 0 {
                HStack(spacing: 4) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text("\(sessionCount)").font(.caption.monospacedDigit())
                }
                .foregroundStyle(.secondary)
                .help("\(sessionCount) active sessions")
                .accessibilityLabel("\(sessionCount) active sessions")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { select(); connect(server, nil) }
        .onTapGesture { select() }
        .help(server.name + " — " + server.address)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { connect(server, nil) }
    }

    private var actions: some View {
        HStack(spacing: 1) {
            if selected {
                SSHIcon("terminal", "Connect in new tab (Return)") { connect(server, .tab) }
                    .keyboardShortcut(.return, modifiers: [])
            } else {
                SSHIcon("terminal", "Connect in new tab") { connect(server, .tab) }
            }
            SSHIcon("macwindow.badge.plus", "Connect in new window") { connect(server, .window) }
            SSHIcon("rectangle.split.2x1", "Connect in new split") { connect(server, .split) }
            SSHIcon("rectangle.stack", "Sessions (\(sessionCount) active)", action: showSessions)
            Divider().frame(height: 16)
            SSHIcon(server.favorite ? "star.fill" : "star", "Toggle favorite", action: favorite)
            SSHIcon(copied ? "checkmark" : copyFailed ? "exclamationmark.circle" : "document.on.document",
                    copied ? "Copied" : copyFailed ? "Copy failed" : "Copy SSH command", action: copy)
                .foregroundStyle(copied ? Color.green : copyFailed ? Color.red : Color.primary)
            Divider().frame(height: 16)
            if let move {
                Image(systemName: "line.3.horizontal")
                    .frame(width: 28, height: 28)
                    .foregroundStyle(.secondary)
                    .help("Drag server to reorder")
                    .draggable("ghostty-ssh-server:" + server.id.uuidString)
                SSHIcon("chevron.up", "Move server up") { move(-1) }
                SSHIcon("chevron.down", "Move server down") { move(1) }
            }
            SSHIcon("square.and.pencil", "Edit server", action: edit)
            SSHIcon("trash", "Delete server", action: delete)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func copy() {
        copyTask?.cancel()
        if let command = server.command {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(command, forType: .string)
        } else {
            copied = false
        }
        copyFailed = !copied
        copyTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            copied = false
            copyFailed = false
        }
    }
}

@MainActor
private struct SSHServerEditor: View {
    @State var server: SSHServer
    @ObservedObject var store: SSHStore
    let connect: (SSHServer, SSHLaunchMode?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var showPassword = false
    @State private var removePassword = false
    @State private var passwordCopied = false
    @State private var passwordCopyFailed = false
    @State private var passwordCopyTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SSHDialogHeader(store.catalog.servers.contains { $0.id == server.id } ? "Edit SSH Server" : "Add SSH Server",
                            disabled: store.busy) {
                password = ""
                store.error = nil
                dismiss()
            }
            Form {
                TextField("Name", text: $server.name)
                Picker("Group", selection: $server.groupId) {
                    Text("Ungrouped").tag(UUID?.none)
                    ForEach(store.catalog.groups) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Authentication", selection: $server.authentication) {
                    ForEach(SSHServer.Authentication.allCases) { Text($0.title).tag($0) }
                }
                if server.authentication == .configAlias {
                    TextField("Host alias", text: $server.alias)
                } else {
                    TextField("Host", text: $server.host)
                    TextField("Port", value: $server.port, format: .number.grouping(.never))
                    TextField("Username", text: $server.username)
                    if server.authentication == .identityFile {
                        HStack {
                            TextField("Private key path", text: $server.identityFile)
                            SSHIcon("folder", "Choose private key") {
                                let panel = NSOpenPanel()
                                panel.canChooseDirectories = false
                                panel.allowsMultipleSelection = false
                                if panel.runModal() == .OK, let url = panel.url { server.identityFile = url.path }
                            }
                        }
                    }
                }
                if server.authentication == .password {
                    HStack {
                        if showPassword {
                            TextField("Password", text: $password)
                        } else {
                            SecureField("New password (optional)", text: $password)
                        }
                        SSHIcon(showPassword ? "eye.slash" : "eye", "Show or hide password") {
                            showPassword.toggle()
                        }
                    }
                    if store.hasPassword(server) {
                        SSHIcon("eye", "Reveal saved password") {
                            Task {
                                if let saved = await store.revealPassword(server) {
                                    password = saved
                                    showPassword = true
                                }
                            }
                        }
                    }
                    Text("Saved passwords can be used automatically for trusted direct hosts. New hosts and MFA require interactive login. Clipboard contents are visible to other apps.").font(.caption)
                }
                if store.hasPassword(server) {
                    Toggle("Remove saved password", isOn: $removePassword)
                }
                if server.authentication == .password {
                    SSHIcon(passwordCopied ? "checkmark" : passwordCopyFailed ? "exclamationmark.circle" : "document.on.document",
                            passwordCopied ? "Copied" : passwordCopyFailed ? "Copy failed" : "Copy password explicitly") {
                        copyPassword()
                    }
                    .foregroundStyle(passwordCopied ? Color.green : passwordCopyFailed ? Color.red : Color.primary)
                    .disabled(store.busy || (password.isEmpty && !store.hasPassword(server)))
                }
                TextField("Notes", text: $server.remark)
            }
            if let message = store.error ?? server.validationError {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Save and Connect") { save(connectAfter: true) }
                    .disabled(server.validationError != nil || store.busy)
                Button("Save") { save(connectAfter: false) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(server.validationError != nil || store.busy)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onDisappear {
            password = ""
            passwordCopyTask?.cancel()
        }
        .onChange(of: store.vaultUnlocked) { unlocked in
            if !unlocked { showPassword = false; password = "" }
        }
    }

    private func copyPassword() {
        passwordCopyTask?.cancel()
        passwordCopyTask = Task { @MainActor in
            let value: String?
            if password.isEmpty {
                value = await store.revealPassword(server)
            } else {
                value = password
            }
            guard !Task.isCancelled else { return }
            if let value {
                NSPasteboard.general.clearContents()
                passwordCopied = NSPasteboard.general.setString(value, forType: .string)
            } else {
                passwordCopied = false
            }
            passwordCopyFailed = !passwordCopied
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            passwordCopied = false
            passwordCopyFailed = false
        }
    }

    private func save(connectAfter: Bool) {
        Task {
            store.error = nil
            if await store.save(server, password: removePassword ? nil : password, removePassword: removePassword) {
                password = ""
                dismiss()
                if connectAfter { connect(server, nil) }
            }
        }
    }
}

@MainActor
private struct SSHGroupEditor: View {
    @State var group: SSHGroup
    @ObservedObject var store: SSHStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SSHDialogHeader(store.catalog.groups.contains { $0.id == group.id } ? "Edit SSH Group" : "Add SSH Group",
                            disabled: store.busy) {
                store.error = nil
                dismiss()
            }
            TextField("Name", text: $group.name)
            if let error = store.error { Text(error).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Save") {
                    Task {
                        store.error = nil
                        if await store.save(group) { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.busy)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
