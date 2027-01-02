import Foundation

/// Chooses where to go when the active server stops working.
enum Failover {
    /// The fastest reachable server that has not already failed.
    static func replacement(in servers: [TunnelServer],
                            latencies: [TunnelServer.ID: Double],
                            failed: Set<TunnelServer.ID>) -> TunnelServer.ID? {
        servers
            .filter { !failed.contains($0.id) && (latencies[$0.id] ?? -1) >= 0 }
            .min { latencies[$0.id]! < latencies[$1.id]! }?
            .id
    }
}

#if os(macOS)
/// While system proxy mode is on, checks that traffic still gets through.
@MainActor
enum FailoverMonitor {
    static func run(controller: TunnelController, mode: SystemModeController) async {
        var misses = 0
        var failed: Set<TunnelServer.ID> = []
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            let routing = UserDefaults.standard.string(forKey: "routingMode")
            guard UserDefaults.standard.bool(forKey: "autoSwitch"), mode.isRunning, !mode.isBusy,
                  routing != RoutingMode.direct.rawValue,
                  let current = controller.configuration.servers.first?.id
            else {
                misses = 0
                failed = []
                continue
            }
            if await reaches("https://www.gstatic.com/generate_204", throughProxy: true) {
                misses = 0
                failed = []
                continue
            }
            // Without a direct connection the network is down, not the server.
            guard await reaches("https://www.apple.com/library/test/success.html", throughProxy: false)
            else { continue }
            misses += 1
            // One lost request is not a dead server.
            guard misses >= 2 else { continue }
            misses = 0
            failed.insert(current)
            await controller.checkAllLatencies()
            if let next = Failover.replacement(in: controller.configuration.servers,
                                               latencies: controller.latencies, failed: failed) {
                controller.setActiveServer(next)
            }
        }
    }

    private static func reaches(_ address: String, throughProxy: Bool) async -> Bool {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        // An empty dictionary ignores the system proxy.
        configuration.connectionProxyDictionary = throughProxy ? [
            "HTTPSEnable": 1,
            "HTTPSProxy": "127.0.0.1",
            "HTTPSPort": SystemModeController.listenerPort,
        ] : [:]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        guard let url = URL(string: address),
              let (_, response) = try? await session.data(from: url),
              let status = (response as? HTTPURLResponse)?.statusCode
        else { return false }
        return (200..<300).contains(status)
    }
}
#endif
