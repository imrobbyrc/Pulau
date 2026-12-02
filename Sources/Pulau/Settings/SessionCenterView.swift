import AppKit
import SwiftUI

struct SessionCenterView: View {
    @ObservedObject var store: PiSessionCenterStore
    @State private var selection: Selection?
    @State private var pendingStopSession: PiSession?
    @State private var showingRexError = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Requests") {
                    ForEach(store.requests.sorted { $0.createdAt > $1.createdAt }) { request in
                        Label(request.title, systemImage: request.kind == .approval ? "hand.raised" : "questionmark.circle")
                            .lineLimit(1)
                            .tag(Selection.request(request.id))
                    }
                }
                Section("Pi sessions") {
                    ForEach(store.sessions.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { session in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(session.connected ? .green : .secondary)
                                .frame(width: 7, height: 7)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.name).lineLimit(1)
                                Text(session.status.capitalized)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(Selection.session(session.id))
                    }
                }
            }
            .navigationTitle("Sessions")
            .safeAreaInset(edge: .bottom) {
                bridgeStatus
            }
        } detail: {
            detail
        }
        .frame(minWidth: 760, minHeight: 480)
        .onAppear {
            if selection == nil, let request = store.activeRequest {
                selection = .request(request.id)
            } else if selection == nil, let session = store.sessions.first {
                selection = .session(session.id)
            }
        }
        .onChange(of: store.activeRequest?.id) { _, requestId in
            guard selection == nil, let requestId else { return }
            selection = .request(requestId)
        }
        .onChange(of: store.rexOpenError) { _, error in showingRexError = error != nil }
        .alert("Could not open Rex session", isPresented: $showingRexError) {
            Button("OK", role: .cancel) { store.clearRexOpenError() }
        } message: {
            Text(store.rexOpenError ?? "Rex could not switch sessions.")
        }
        .alert("Stop this Pi session?", isPresented: Binding(
            get: { pendingStopSession != nil },
            set: { if !$0 { pendingStopSession = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingStopSession = nil }
            Button("Stop", role: .destructive) {
                if let session = pendingStopSession { store.requestStop(sessionId: session.id) }
                pendingStopSession = nil
            }
        } message: {
            Text("This aborts the current Pi operation. It cannot be paused or resumed.")
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .request(let id):
            if let request = store.requests.first(where: { $0.id == id }) {
                PiRequestContentView(store: store, request: request) {
                    SessionCenterWindowController.show(store: store)
                }
            } else {
                ContentUnavailableView("Request unavailable", systemImage: "questionmark.circle")
            }
        case .session(let id):
            if let session = store.sessions.first(where: { $0.id == id }) {
                sessionDetail(session)
            } else {
                ContentUnavailableView("Session unavailable", systemImage: "terminal")
            }
        case nil:
            if store.sessions.isEmpty && store.requests.isEmpty {
                emptyState
            } else {
                ContentUnavailableView("Select an item", systemImage: "sidebar.left")
            }
        }
    }

    private var bridgeStatus: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(bridgeColor)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(bridgeText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
    }

    private var bridgeText: String {
        switch store.bridgeState {
        case .starting: "Starting local Pi bridge…"
        case .listening: "Waiting for an opted-in Pi session"
        case .connected: "Pi session connected"
        case .failed(let message): "Bridge unavailable: \(message)"
        case .stopped: "Local Pi bridge stopped"
        }
    }

    private var bridgeColor: Color {
        switch store.bridgeState {
        case .connected: .green
        case .failed: .red
        case .starting, .listening: .orange
        case .stopped: .secondary
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Pi sessions connected", systemImage: "terminal")
        } description: {
            Text("Pulau does not change Pi settings. Run this command in a Pi terminal to opt in:")
        } actions: {
            if let command = store.launchCommand {
                HStack {
                    Text(command)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                    .accessibilityLabel("Copy Pi extension launch command")
                }
            } else {
                Text("The bundled Pi extension could not be found.")
            }
        }
    }

    private func sessionDetail(_ session: PiSession) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(session.name)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Label(session.connected ? session.status.capitalized : "Disconnected", systemImage: session.connected ? "circle.fill" : "circle.slash")
                    .font(.subheadline)
                    .foregroundStyle(session.connected ? .green : .secondary)
                if let directory = session.workingDirectory {
                    Text(directory)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            HStack {
                Button("Open in Rex") { store.openInRex(sessionId: session.id) }
                    .disabled(!session.connected || session.rexSessionId == nil)
                if session.status == "working" || session.status == "blocked" {
                    Button("Stop…", role: .destructive) { pendingStopSession = session }
                        .disabled(session.stopPending)
                }
            }
            .buttonStyle(.bordered)

            if let error = session.stopError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Stop aborts the current operation. Pi does not expose a pause/resume action.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private enum Selection: Hashable {
        case request(String)
        case session(String)
    }
}
