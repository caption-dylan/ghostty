import AppKit
import SwiftUI

/// No network probes. The existing terminal surface is the authority on process lifetime.
@MainActor
final class SSHSessions: ObservableObject {
    static let shared = SSHSessions()
    @Published private(set) var revision = 0
    @Published private(set) var activeCounts: [UUID: Int] = [:]

    struct Session: Identifiable {
        let surface: Ghostty.SurfaceView
        let controller: BaseTerminalController
        let id: UUID
        @MainActor var title: String { surface.title }
        @MainActor var active: Bool {
            surface.surface != nil && surface.childExitedMessage == nil && !surface.processExited
        }
    }

    func changed(excluding closing: BaseTerminalController? = nil) {
        var counts: [UUID: Int] = [:]
        for controller in TerminalController.all where controller !== closing {
            for surface in controller.surfaceTree {
                guard let id = surface.sshServerId, surface.surface != nil,
                      surface.childExitedMessage == nil, !surface.processExited else { continue }
                counts[id, default: 0] += 1
            }
        }
        if activeCounts != counts { activeCounts = counts }
        revision &+= 1
    }

    func sessions(for server: UUID) -> [Session] {
        TerminalController.all.flatMap { controller in
            controller.surfaceTree.compactMap { surface in
                guard surface.sshServerId == server else { return nil }
                return Session(surface: surface, controller: controller, id: surface.id)
            }
        }
    }

    func focus(_ session: Session) {
        guard let owner = BaseTerminalController.controller(owning: session.surface) else { return }
        if let window = owner.window {
            window.tabGroup?.selectedWindow = window
            window.makeKeyAndOrderFront(nil)
        }
        owner.focusSurface(session.surface)
    }

    func disconnect(_ session: Session, confirmed: Bool = false) {
        BaseTerminalController.controller(owning: session.surface)?.closeSurface(session.surface, withConfirmation: !confirmed)
    }
}

@MainActor
struct SSHSessionsView: View {
    let server: SSHServer
    @ObservedObject var sessions = SSHSessions.shared
    let connect: (SSHServer, SSHLaunchMode?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingAll = false
    @State private var reconnecting: SSHSessions.Session?

    var body: some View {
        let entries = sessions.sessions(for: server.id)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(server.name).font(.headline)
                Spacer()
                SSHIcon("plus", "New SSH session") { connect(server, .tab) }
                SSHIcon("bolt.slash", "Close all SSH sessions") { confirmingAll = true }
                    .disabled(entries.isEmpty)
            }
            if entries.isEmpty {
                Text("No SSH sessions").foregroundStyle(.secondary)
            } else {
                ForEach(entries) { session in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(session.title.isEmpty ? server.address : session.title).lineLimit(1)
                            Text(session.active ? "Session started" : "Process exited")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        SSHIcon("arrow.up.forward.app", "Focus session") { sessions.focus(session); dismiss() }
                        SSHIcon("arrow.clockwise", "Reconnect in a new tab") {
                            if session.active {
                                reconnecting = session
                            } else {
                                sessions.disconnect(session, confirmed: true)
                                connect(server, .tab)
                            }
                        }
                        SSHIcon("bolt.slash", "Close session") { sessions.disconnect(session) }
                    }
                }
            }
            Text("Session started does not mean SSH authentication succeeded.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .confirmationDialog("Close all sessions for this server?", isPresented: $confirmingAll) {
            Button("Close all", role: .destructive) {
                for entry in sessions.sessions(for: server.id) { sessions.disconnect(entry, confirmed: true) }
                dismiss()
            }
        }
        .confirmationDialog("Close the current session and reconnect?", isPresented: Binding(
            get: { reconnecting != nil },
            set: { if !$0 { reconnecting = nil } }
        )) {
            Button("Reconnect", role: .destructive) {
                if let session = reconnecting {
                    sessions.disconnect(session, confirmed: true)
                    reconnecting = nil
                    connect(server, .tab)
                }
            }
        }
    }
}
