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
        let controller = TunnelController()
        _controller = State(initialValue: controller)
        _service = State(initialValue: ScriptService.live(controller: controller))
    }

    var body: some View {
        Group {
#if os(macOS)
            NavigationSplitView {
                ServerListView(controller: controller, service: service, selection: $selection)
                    .navigationSplitViewColumnWidth(min: 220, ideal: 260)
                    .navigationTitle("Waypo")
            } detail: {
                HomeView(controller: controller)
            }
#else
            ServerListView(controller: controller, service: service, selection: $selection,
                           showsConnectionRow: true)
                .navigationTitle("Waypo")
#endif
        }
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
/// The Mac's one place to connect. System proxy needs no paid membership;
/// the VPN tunnel does.
struct HomeView: View {
    var controller: TunnelController
    @State private var systemMode = SystemModeController.shared
    @AppStorage("macConnectionMode") private var mode = "proxy"
    @AppStorage("routingMode") private var routing = RoutingMode.rules
    @State private var testResult = ""
    @State private var log = ""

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
        // Mode, rule and server changes all take effect at once.
        .onChange(of: routing.apply(to: controller.configuration)) { _, next in
            Task { await systemMode.reload(next) }
        }
    }

    private var proxy: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: systemMode.isRunning ? "checkmark.shield.fill" : "shield")
                .font(.system(size: 56))
                .foregroundStyle(systemMode.isRunning ? Palette.positive : Palette.neutral)
            Text(systemMode.isRunning ? "Connected" : "Not connected")
                .font(.title2.bold())
            if let server = controller.configuration.servers.first {
                Text(verbatim: "\(server.name) · \(server.host):\(server.port)")
                    .foregroundStyle(Palette.neutral)
            } else {
                Text("Add or import a server to begin.")
                    .foregroundStyle(Palette.neutral)
            }
            Picker("Routing", selection: $routing) {
                Text("Rules").tag(RoutingMode.rules)
                Text("Global").tag(RoutingMode.global)
                Text("Direct").tag(RoutingMode.direct)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 260)
            .disabled(systemMode.isBusy)
            Button(systemMode.isRunning ? "Stop" : "Start") {
                systemMode.toggle(configuration: routing.apply(to: controller.configuration))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(systemMode.isBusy || controller.configuration.servers.isEmpty)
            if let error = systemMode.lastError {
                ErrorText(error, alignment: .center)
                Text(hint(for: error))
                    .font(.footnote)
                    .foregroundStyle(Palette.neutral)
            } else if systemMode.isRunning, let traffic = systemMode.traffic {
                Text("\(bytes(traffic.bytesIn)) in · \(bytes(traffic.bytesOut)) out")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Palette.neutral)
            }
            if systemMode.isRunning {
                Button("Test Connection") { Task { await testConnection() } }
                Text(testResult)
                    .font(.footnote)
                    .textSelection(.enabled)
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
            }
            Spacer()
        }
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
#endif
