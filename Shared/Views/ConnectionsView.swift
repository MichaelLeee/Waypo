import SwiftUI

/// Live list of the connections the engine is tracking while the tunnel is
/// up. Newest first; swipe to close one.
struct ConnectionsView: View {
    var controller: TunnelController

    @Environment(\.dismiss) private var dismiss

#if os(macOS)
    // System proxy mode runs its own engine, so it is polled separately.
    @State private var proxyConnections: [EngineConnection] = []
    private var proxy = SystemModeController.shared
#endif

    private var connections: [EngineConnection] {
#if os(macOS)
        if proxy.isRunning { return proxyConnections }
#endif
        return controller.connections
    }

    private func close(_ id: String) {
#if os(macOS)
        if proxy.isRunning { return proxy.closeConnection(id) }
#endif
        controller.closeConnection(id)
    }

    private func always(_ action: RoutingRule.Action, _ connection: EngineConnection) {
        // First match wins, so the new rule goes on top.
        controller.updateRules([.matching(connection, action: action)] + controller.configuration.rules)
    }

    init(controller: TunnelController) {
        self.controller = controller
    }

    var body: some View {
        NavigationStack {
            Group {
                if connections.isEmpty {
                    WaypoEmptyState(
                        "No Connections",
                        systemImage: "point.3.connected.trianglepath.dotted",
                        message: controller.isActive
                            ? "Connections made through the tunnel appear here."
                            : "Connect the tunnel to see live connections."
                    )
                } else {
                    connectionsList
                }
            }
            .navigationTitle("Connections")
#if os(macOS)
            .frame(minWidth: 600, minHeight: 420)
            .task {
                while !Task.isCancelled {
                    proxyConnections = proxy.currentConnections()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
#endif
            .inlineTitleOnIOS()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var connectionsList: some View {
        List {
            ForEach(connections) { connection in
                ConnectionRow(connection: connection)
#if os(iOS)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            close(connection.id)
                        } label: {
                            Label("Close", systemImage: "xmark.circle")
                        }
                    }
#else
                    .contextMenu {
                        Button("Always Send Directly") { always(.direct, connection) }
                        Button("Always Use Proxy") { always(.route, connection) }
                        Button("Always Block") { always(.reject, connection) }
                        Divider()
                        Button("Close Connection", role: .destructive) { close(connection.id) }
                    }
#endif
            }
        }
    }
}

private struct ConnectionRow: View {
    var connection: EngineConnection

    var body: some View {
        HStack {
            Image(systemName: networkIcon)
                .foregroundStyle(Palette.neutral)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(connection.domain ?? connection.destination)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(connection.network.uppercased())
                    Text(connection.rule ?? "default route")
                    Text(connection.outbound)
                }
                .font(.caption2)
                .foregroundStyle(Palette.neutral)
                .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("↑ \(byteCount(connection.upload))")
                Text("↓ \(byteCount(connection.download))")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Palette.neutral)
            .contentTransition(.numericText())
            .animation(.default, value: connection.upload)
        }
    }

    private var networkIcon: String {
        switch connection.network {
        case "tcp": "network"
        case "udp": "waveform.path.ecg"
        default: "network"
        }
    }

    private func byteCount(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
    }
}
