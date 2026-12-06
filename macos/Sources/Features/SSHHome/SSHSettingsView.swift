import SwiftUI

@MainActor
struct SSHSettingsView: View {
    @ObservedObject var store: SSHStore
    @State private var settings = SSHPreferences()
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
                Toggle("Show frequent servers", isOn: $settings.showFrequent)
                Toggle("Remember collapsed groups", isOn: $settings.rememberCollapsed)
                Text("SSH config aliases retain their existing OpenSSH connection settings.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Passwords are entered manually. No automatic reconnection, startup connection or vault unlock.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = store.error { Text(error).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Save") {
                    Task {
                        let value = settings
                        if await store.change({ $0.settings = value }) { store.error = nil }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!store.ready || store.busy || !(1...65535).contains(settings.port)
                          || settings.timeout < 1 || settings.keepAliveInterval < 0 || settings.keepAliveCount < 1)
            }
        }
        .task {
            await store.load()
            settings = store.catalog.settings
        }
        .onChange(of: store.ready) { ready in
            if ready { settings = store.catalog.settings }
        }
    }
}
