import Network
import SwiftUI

struct ContentView: View {
    @State private var controller: TunnelController
    @State private var service: ScriptService
    @State private var selection: TunnelServer.ID?
    @Environment(\.scenePhase) private var scenePhase

    /// Built here rather than as two property initializers because the service
    /// needs the controller: a server a script asks for goes through the same
    /// path as a tap in the list. Both live for the life of the window, so a
    /// schedule is never rebuilt under a running run.
    init() {
#if os(macOS)
        // The window and the menu bar must act on the same state.
        let controller = TunnelController.shared
#else
        let controller = TunnelController()
#endif
        _controller = State(initialValue: controller)
        _service = State(initialValue: ScriptService.live(controller: controller))
    }

    var body: some View {
        AppShell(controller: controller, service: service, selection: $selection)
        .tint(Palette.accent)
        .task {
            await controller.refresh()
            // Launch and coming forward are the only cadences a profile that
            // keeps itself current needs; the app has no background scheduling,
            // so this is where "auto-update" actually happens.
            await controller.refreshDueSubscriptions()
            service.bind(to: controller)
            service.start()
            // After `start()`, which is what loads the scripts.
            service.noteAppLaunched()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            service.noteAppForeground()
            Task { await controller.refreshDueSubscriptions() }
        }
    }
}

#if os(macOS)
extension TunnelController {
    static let shared = TunnelController()
}

/// The Mac's one place to connect. System proxy needs no paid membership;
/// the VPN tunnel does.
struct HomeView: View {
    var controller: TunnelController
    @State private var systemMode = SystemModeController.shared
    @AppStorage("macConnectionMode") private var mode = "proxy"
    @AppStorage("routingMode") private var routing = RoutingMode.rules
    @State private var testResult = ""
    @State private var log = ""
    @State private var recent: [EngineConnection] = []
    @AppStorage("autoSwitch") private var autoSwitch = false

    var body: some View {
        VStack(spacing: 16) {
            Picker("Mode", selection: $mode) {
                Text("System Proxy").tag("proxy")
                Text("VPN").tag("vpn")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 260)
            // Keep Stop reachable while the proxy is on.
            .disabled(systemMode.isRunning)

            if mode == "vpn" {
                Text("VPN mode needs a paid Apple Developer membership.")
                    .font(.footnote)
                    .foregroundStyle(Palette.neutral)
                ConnectionCard(controller: controller)
            } else {
                proxy
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var proxy: some View {
        ScrollView {
            VStack(spacing: 16) {
                statusCard
                overviewCard
                if systemMode.isRunning {
                    activityCard
                    DisclosureGroup("Engine Log") {
                        Button("Refresh") { log = systemMode.engineLog() }
                        ScrollView {
                            Text(verbatim: log)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 160)
                    }
                    .modifier(Card())
                }
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .task(id: systemMode.isRunning) {
            while systemMode.isRunning, !Task.isCancelled {
                recent = Array(systemMode.currentConnections().suffix(5))
                try? await Task.sleep(for: .seconds(1))
            }
            recent = []
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(systemMode.isRunning ? "Connected" : "Not connected")
                        .font(.title.bold())
                        .foregroundStyle(systemMode.isRunning ? Palette.positive : Color.primary)
                    Text(controller.configuration.servers.first?.name ?? "Add or import a server to begin.")
                        .foregroundStyle(Palette.neutral)
                }
                Spacer()
                Button(systemMode.isRunning ? "Stop" : "Start") {
                    systemMode.toggle(configuration: routing.apply(to: controller.configuration))
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
                .disabled(systemMode.isBusy || controller.configuration.servers.isEmpty)
            }
            Picker("Routing", selection: $routing) {
                Text("Rules").tag(RoutingMode.rules)
                Text("Global").tag(RoutingMode.global)
                Text("Direct").tag(RoutingMode.direct)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(systemMode.isBusy)
            Toggle("Switch server automatically if it fails", isOn: $autoSwitch)
            if systemMode.isRunning {
                HStack {
                    if let traffic = systemMode.traffic {
                        Text("↓ \(bytes(traffic.bytesIn))   ↑ \(bytes(traffic.bytesOut))")
                            .monospacedDigit()
                    }
                    Spacer()
                    Button("Test Connection") { Task { await testConnection() } }
                }
                if !testResult.isEmpty {
                    Text(testResult).font(.footnote).textSelection(.enabled)
                }
            }
            if let error = systemMode.lastError {
                ErrorText(error, alignment: .leading)
                Text(hint(for: error))
                    .font(.footnote)
                    .foregroundStyle(Palette.neutral)
            }
        }
        .modifier(Card())
    }

    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Overview").font(.headline)
            LabeledContent("Profile", value: controller.activeProfile?.name ?? "Default")
            if let server = controller.configuration.servers.first {
                LabeledContent("Protocol", value: server.transport.capitalized)
                LabeledContent("Address") {
                    Text(verbatim: "\(server.host):\(server.port)").textSelection(.enabled)
                }
            }
            LabeledContent("Servers", value: String(controller.configuration.servers.count))
            LabeledContent("Rules", value: String(controller.configuration.rules.count))
        }
        .modifier(Card())
    }

    private var activityCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent Activity").font(.headline)
            if recent.isEmpty {
                Text("Nothing yet.").foregroundStyle(Palette.neutral)
            }
            ForEach(recent) { connection in
                HStack {
                    Text(verbatim: connection.domain.flatMap { $0.isEmpty ? nil : $0 } ?? connection.destination)
                        .lineLimit(1)
                    Spacer()
                    Text(verbatim: connection.outbound)
                        .foregroundStyle(Palette.neutral)
                }
                .font(.callout)
            }
        }
        .modifier(Card())
    }

    /// One request through the local listener, so a dead server is visible.
    private func testConnection() async {
        testResult = "Testing…"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        if let port = NWEndpoint.Port(rawValue: UInt16(SystemModeController.listenerPort)) {
            configuration.proxyConfigurations = [
                ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port)),
            ]
        }
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let url = URL(string: "https://www.gstatic.com/generate_204")!
            let (_, response) = try await session.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            testResult = status == 204 ? "Working through the server." : "Unexpected reply: \(status)"
        } catch {
            testResult = "Failed: \(error.localizedDescription)"
        }
        log = systemMode.engineLog()
    }

    private func hint(for error: String) -> String {
        if error.contains("engine library") { return "Rebuild the app with the engine linked." }
        if error.contains("-128") { return "The admin prompt was cancelled. Try again and approve it." }
        return "Check the server's address, password and method, or try another server."
    }

    private func bytes(_ count: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .binary)
    }
}

/// One rounded panel on the Home screen.
private struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: .rect(cornerRadius: 14))
    }
}

/// Servers by name, so choosing one moves the checkmark and nothing else.
struct HomeServerList: View {
    var controller: TunnelController

    var body: some View {
        List {
            Section {
                ForEach(controller.configuration.servers.sorted {
                    $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }) { server in
                    row(server)
                }
            } header: {
                HStack {
                    Text("Servers")
                    Spacer()
                    Button("Test All") { Task { await controller.checkAllLatencies() } }
                        .disabled(controller.isTestingLatency)
                }
            }
        }
    }

    private func row(_ server: TunnelServer) -> some View {
        let active = server.id == controller.configuration.servers.first?.id
        return Button {
            controller.setActiveServer(server.id)
        } label: {
            HStack {
                Image(systemName: "checkmark")
                    .foregroundStyle(Palette.accent)
                    .opacity(active ? 1 : 0)
                VStack(alignment: .leading) {
                    Text(server.name)
                    Text(server.transport.capitalized)
                        .font(.footnote)
                        .foregroundStyle(Palette.neutral)
                }
                Spacer()
                if let latency = controller.latencies[server.id] {
                    Text(latency < 0 ? "failed" : LatencyLevel.label(milliseconds: latency))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(LatencyLevel(milliseconds: latency).color)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
#endif
