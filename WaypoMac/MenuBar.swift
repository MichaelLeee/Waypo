import AppKit
import Observation
import SwiftUI

/// Connect, switch mode and switch server without opening the window.
struct MenuBarContent: View {
    private let controller = TunnelController.shared
    private let systemMode = SystemModeController.shared
    @AppStorage("routingMode") private var routing = RoutingMode.rules
    @AppStorage("autoSwitch") private var autoSwitch = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(systemMode.isRunning ? "Connected" : "Not connected")
        Button(systemMode.isRunning ? "Stop" : "Start") {
            systemMode.toggle(configuration: routing.apply(to: controller.configuration))
        }
        .disabled(systemMode.isBusy || controller.configuration.servers.isEmpty)
        if let error = systemMode.lastError {
            Text(error)
        }
        Divider()
        Picker("Routing", selection: $routing) {
            Text("Rules").tag(RoutingMode.rules)
            Text("Global").tag(RoutingMode.global)
            Text("Direct").tag(RoutingMode.direct)
        }
        Toggle("Switch Server on Failure", isOn: $autoSwitch)
        Menu("Server") {
            ForEach(controller.configuration.servers.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }) { server in
                Toggle(server.name, isOn: Binding(
                    get: { server.id == controller.configuration.servers.first?.id },
                    set: { _ in controller.setActiveServer(server.id) }))
            }
        }
        Divider()
        Button("Open Waypo") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Quit Waypo") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

extension AppDelegate {
    /// Restarts the engine when the configuration or routing mode changes, no
    /// matter which screen made the change, or whether a window is open.
    func keepEngineCurrent() {
        Task { @MainActor in
            var applied: TunnelConfiguration?
            let changes = Observations {
                TunnelController.shared.configuration
            }
            for await configuration in changes {
                let next = Self.routing.apply(to: configuration)
                if next != applied {
                    applied = next
                    await SystemModeController.shared.reload(next)
                }
            }
        }
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                let mode = Self.routing
                guard mode != AppDelegate.lastRouting else { return }
                AppDelegate.lastRouting = mode
                await SystemModeController.shared.reload(
                    mode.apply(to: TunnelController.shared.configuration))
            }
        }
    }

    static var routing: RoutingMode {
        UserDefaults.standard.string(forKey: "routingMode").flatMap(RoutingMode.init) ?? .rules
    }
}

/// Gray while idle, full strength while traffic goes through the app.
struct MenuBarIcon: View {
    private let systemMode = SystemModeController.shared

    var body: some View {
        Image(nsImage: Self.image(active: systemMode.isRunning))
            .accessibilityLabel(systemMode.isRunning ? "Waypo, connected" : "Waypo, not connected")
    }

    /// The menu bar ignores view modifiers such as opacity, so the fading is
    /// drawn into the image. A template image keeps its alpha.
    private static func image(active: Bool) -> NSImage {
        let base = NSImage(named: "WaypoMenuBarIcon") ?? NSImage()
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            base.draw(in: rect.insetBy(dx: 1, dy: 1), from: .zero, operation: .sourceOver, fraction: active ? 1 : 0.4)
            return true
        }
        image.isTemplate = true
        return image
    }
}
