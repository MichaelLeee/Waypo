import SwiftUI

/// What is known about one server, with the actions used most.
struct ServerDetail: View {
    var controller: TunnelController
    var server: TunnelServer

    var body: some View {
        let active = server.id == controller.configuration.servers.first?.id
        Form {
            Section(server.name) {
                LabeledContent("Protocol", value: server.transport.capitalized)
                LabeledContent("Host", value: server.host)
                LabeledContent("Port", value: String(server.port))
                LabeledContent("Latency") {
                    if let latency = controller.latencies[server.id] {
                        Text(latency < 0 ? "failed" : LatencyLevel.label(milliseconds: latency))
                    } else {
                        Text(ServerLatency.canMeasure(server.transport) ? "not tested" : "cannot be tested")
                    }
                }
            }
            Section {
                Button(active ? "In Use" : "Use This Server") { controller.setActiveServer(server.id) }
                    .disabled(active)
                Button("Test Latency") { Task { await controller.checkLatency(for: server.id) } }
                    .disabled(!ServerLatency.canMeasure(server.transport))
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
    }
}
