import SwiftUI

@MainActor
struct SSHSettingsView: View {
    @ObservedObject var store: SSHStore
    @State private var settings = SSHPreferences()
    @State private var sort = SSHCatalog.Sort.frequency
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                TextField("Default SSH port", value: $settings.port, format: .number.grouping(.never))
                TextField("Default username", text: $settings.username)
                Picker("Authentication", selection: $settings.authentication) {
                    ForEach(SSHServer.Authentication.allCases) { Text($0.title).tag($0) }
                }
                Picker("Double-click connection", selection: $settings.launchMode) {
                    ForEach(SSHLaunchMode.allCases) { Text($0.title).tag($0) }
                }
                TextField("Connect timeout (seconds)", value: $settings.timeout, format: .number)
                TextField("Keepalive interval (seconds)", value: $settings.keepAliveInterval, format: .number)
                TextField("Keepalive failure count", value: $settings.keepAliveCount, format: .number)
                Picker("Server sort", selection: $sort) {
                    ForEach(SSHCatalog.Sort.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show frequent servers", isOn: $settings.showFrequent)
                Toggle("Remember collapsed groups", isOn: $settings.rememberCollapsed)
                Text("SSH config aliases retain their existing OpenSSH connection settings.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Use saved SSH passwords automatically", isOn: $settings.useSavedPassword)
                Text("Automatic login requires an explicit user and a trusted host. New hosts use interactive authentication. Turn this off for MFA, proxy or custom SSH config.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = store.error { Text(error).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Save") {
                    Task {
                        let value = settings
                        let order = sort
                        if await store.change({ $0.settings = value; $0.sort = order }) { store.error = nil }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!store.ready || store.busy || !(1...65535).contains(settings.port)
                          || settings.timeout < 1 || settings.keepAliveInterval < 0 || settings.keepAliveCount < 1)
            }
        }
        .task {
            SSHTextEditing.install()
            await store.load()
            settings = store.catalog.settings
            sort = store.catalog.sort
        }
        .onChange(of: store.ready) { ready in
            if ready { settings = store.catalog.settings; sort = store.catalog.sort }
        }
    }
}
