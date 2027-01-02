import AppKit
import SwiftUI

@main
struct WaypoMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .frame(minWidth: 420, minHeight: 320)
        }
        .windowResizability(.contentMinSize)

        MenuBarExtra("Waypo", systemImage: SystemModeController.shared.isRunning
                     ? "checkmark.shield.fill" : "shield") {
            MenuBarContent()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var lastRouting = AppDelegate.routing

    /// Settings left behind by a crash or a forced quit.
    func applicationDidFinishLaunching(_ notification: Notification) {
        SystemModeController.shared.restoreProxies()
        keepEngineCurrent()
        Task { @MainActor in
            while !Task.isCancelled {
                // Due at most daily; checked hourly so a sleeping Mac catches up.
                try? await Task.sleep(for: .seconds(60))
                await TunnelController.shared.refreshRuleListsIfDue()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
        Task { @MainActor in
            await FailoverMonitor.run(controller: .shared, mode: .shared)
        }
    }

    /// Quitting ends the in-process engine, so the proxies must be restored first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let mode = SystemModeController.shared
        return !mode.isRunning || mode.restoreProxies() ? .terminateNow : .terminateCancel
    }
}
