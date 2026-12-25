import AppKit
import SwiftUI

@main
struct WaypoMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 420, minHeight: 320)
        }
        .windowResizability(.contentMinSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Settings left behind by a crash or a forced quit.
    func applicationDidFinishLaunching(_ notification: Notification) {
        SystemModeController.shared.restoreProxies()
    }

    /// Quitting ends the in-process engine, so the proxies must be restored first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let mode = SystemModeController.shared
        return !mode.isRunning || mode.restoreProxies() ? .terminateNow : .terminateCancel
    }
}
