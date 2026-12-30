#if os(macOS)
import AppKit
import Foundation
import Observation

#if canImport(Libbox)
import Libbox
#endif

/// macOS system-wide mode: the engine runs in-process with a loopback mixed
/// inbound, and the system network configuration (web, secure web, SOCKS) is
/// pointed at it through a single privileged command. Needs no profile
/// install, so it works on free developer teams and is the full end-to-end
/// test path alongside the harness.
@MainActor
@Observable
final class SystemModeController {
    static let listenerPort = 7219
    /// One per app: a second window must not undo the first one's settings.
    static let shared = SystemModeController()

    private(set) var isRunning = false
    private(set) var isBusy = false
    private(set) var lastError: String?
    private(set) var traffic: CoreStats?

    private let proxies = SystemProxySettings(listenerPort: SystemModeController.listenerPort)

#if canImport(Libbox)
    private var engine: LibboxCoreEngine?
    private var pending: TunnelConfiguration?
    private var statsTask: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
#endif

    func toggle(configuration: TunnelConfiguration) {
        Task { await toggleStart(configuration: configuration) }
    }

    func toggleStart(configuration: TunnelConfiguration) async {
        if isRunning {
            await stop()
        } else {
            await start(configuration: configuration)
        }
    }

    func start(configuration: TunnelConfiguration) async {
        guard !isRunning, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        lastError = nil
#if canImport(Libbox)
        let newEngine = LibboxCoreEngine(listenerPort: Self.listenerPort)
        do {
            try await newEngine.start(configuration: configuration, packetFlow: UnavailablePacketFlow())
        } catch {
            lastError = error.localizedDescription
            return
        }
        // The engine is live; point the system at it. If the user declines
        // the authorization prompt, roll the engine back so nothing is left
        // half-configured.
        do {
            try proxies.apply()
        } catch {
            // Undoes a partial apply; a cancelled prompt leaves nothing to undo.
            try? proxies.restore()
            await newEngine.stop()
            lastError = error.localizedDescription
            return
        }
        engine = newEngine
        isRunning = true
        monitorEngine(newEngine)
#else
        lastError = "The packaged engine library is not available in this build."
#endif
    }

    func stop() async {
        guard isRunning else { return }
        // Settings come first. If they cannot be restored, keep the engine
        // running so traffic still flows and Stop can be tried again.
        guard restoreProxies() else { return }
#if canImport(Libbox)
        statsTask?.cancel()
        statsTask = nil
        eventTask?.cancel()
        eventTask = nil
        await engine?.stop()
        engine = nil
        traffic = nil
#endif
        isRunning = false
    }

    /// The engine's latest log lines, for diagnosing a failed connection.
    func engineLog() -> String {
#if canImport(Libbox)
        engine?.recentLogs().suffix(60).joined(separator: "\n") ?? ""
#else
        ""
#endif
    }

    /// Applies a changed configuration while running. Only the engine restarts;
    /// the proxies stay pointed at the same port, so no prompt is needed.
    func reload(_ configuration: TunnelConfiguration) async {
#if canImport(Libbox)
        guard isRunning else { return }
        pending = configuration
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        while let next = pending {
            pending = nil
            statsTask?.cancel()
            eventTask?.cancel()
            await engine?.stop()
            let newEngine = LibboxCoreEngine(listenerPort: Self.listenerPort)
            do {
                try await newEngine.start(configuration: next, packetFlow: UnavailablePacketFlow())
                engine = newEngine
                monitorEngine(newEngine)
            } catch {
                restoreProxies()
                engine = nil
                traffic = nil
                isRunning = false
                pending = nil
                lastError = error.localizedDescription
            }
        }
#endif
    }

    func currentConnections() -> [EngineConnection] {
#if canImport(Libbox)
        engine?.currentConnections() ?? []
#else
        []
#endif
    }

    func closeConnection(_ id: String) {
#if canImport(Libbox)
        engine?.closeConnection(id: id)
#endif
    }

    /// Also used at launch, to recover from a crash, and before quitting.
    @discardableResult
    func restoreProxies() -> Bool {
        do {
            try proxies.restore()
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

#if canImport(Libbox)
    private func monitorEngine(_ engine: LibboxCoreEngine) {
        statsTask = Task { [weak self] in
            for await stats in engine.stats() {
                self?.traffic = stats
            }
        }
        eventTask = Task { [weak self] in
            for await event in engine.events() {
                if case .stopped = event {
                    await self?.handleUnexpectedStop()
                }
            }
        }
    }

    /// The engine stopped without user action; revert the system network
    /// configuration so apps are not left pointed at a dead listener.
    private func handleUnexpectedStop() async {
        guard isRunning else { return }
        restoreProxies()
        statsTask?.cancel()
        statsTask = nil
        eventTask?.cancel()
        eventTask = nil
        await engine?.stop()
        engine = nil
        traffic = nil
        isRunning = false
    }

    /// Satisfies the CoreEngine contract, which always takes a packet flow;
    /// system-wide mode has no tun device to feed.
    private final class UnavailablePacketFlow: PacketFlow, @unchecked Sendable {
        func readPackets() -> AsyncStream<Data> { AsyncStream { $0.finish() } }
        func writePackets(_ packets: [Data]) async {}
    }
#endif
}

/// Points the system proxies at the loopback listener and puts them back. What
/// was there before is saved first, so a later launch can restore it even if
/// this process crashed.
struct SystemProxySettings {
    struct Setting: Codable, Equatable {
        var enabled = false
        var server = ""
        var port = 0
    }

    struct Entry: Codable, Equatable {
        let service: String
        /// `networksetup` flag suffix: webproxy, securewebproxy, socksfirewallproxy.
        let kind: String
        let setting: Setting
    }

    static let kinds = ["webproxy", "securewebproxy", "socksfirewallproxy"]
    private static let savedKey = "systemProxySnapshot"

    let listenerPort: Int
    var defaults: UserDefaults = .standard
    /// Runs `networksetup` without privileges and returns its output.
    var read: ([String]) throws -> String = SystemProxySettings.networksetup
    var runPrivileged: (String) throws -> Void = SystemProxySettings.administrator

    func apply() throws {
        let services = try listServices().filter { !$0.hasPrefix("*") }
        guard !services.isEmpty else {
            throw SystemModeError("No network services found to configure.")
        }
        let earlier = savedEntries()
        var entries: [Entry] = []
        var commands: [String] = []
        for service in services {
            for kind in Self.kinds {
                var current = try setting(kind, of: service)
                // Left over from an unrestored session: keep the true original.
                if isOurs(current) {
                    current = earlier.first { $0.service == service && $0.kind == kind }?.setting ?? Setting()
                }
                entries.append(Entry(service: service, kind: kind, setting: current))
                commands.append("networksetup -set\(kind) \(quoted(service)) 127.0.0.1 \(listenerPort)")
            }
        }
        defaults.set(try JSONEncoder().encode(entries), forKey: Self.savedKey)
        try runPrivileged(commands.joined(separator: " && "))
    }

    /// Restores only the entries that still point at this app, so a cancelled
    /// or partial apply, or a later change by the user, is left as it is.
    func restore() throws {
        let entries = savedEntries()
        guard !entries.isEmpty else { return }
        let services = try listServices().map { $0.hasPrefix("*") ? String($0.dropFirst()) : $0 }
        var commands: [String] = []
        for entry in entries where services.contains(entry.service) {
            guard isOurs(try setting(entry.kind, of: entry.service)) else { continue }
            let name = quoted(entry.service)
            let old = entry.setting
            let hasServer = !old.server.isEmpty && old.port > 0
            if hasServer {
                commands.append("networksetup -set\(entry.kind) \(name) \(quoted(old.server)) \(old.port)")
            }
            if !old.enabled || !hasServer {
                commands.append("networksetup -set\(entry.kind)state \(name) off")
            }
        }
        if !commands.isEmpty {
            try runPrivileged(commands.joined(separator: " && "))
        }
        defaults.removeObject(forKey: Self.savedKey)
    }

    private func savedEntries() -> [Entry] {
        guard let data = defaults.data(forKey: Self.savedKey) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    private func isOurs(_ setting: Setting) -> Bool {
        setting.enabled && setting.server == "127.0.0.1" && setting.port == listenerPort
    }

    private func listServices() throws -> [String] {
        try read(["-listallnetworkservices"])
            .split(whereSeparator: \.isNewline)
            .dropFirst() // header line
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func setting(_ kind: String, of service: String) throws -> Setting {
        var result = Setting()
        for line in try read(["-get\(kind)", service]).split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "Enabled": result.enabled = parts[1] == "Yes"
            case "Server": result.server = parts[1]
            case "Port": result.port = Int(parts[1]) ?? 0
            default: break
            }
        }
        return result
    }

    /// Single quotes, so the root shell expands nothing inside the value.
    private func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func networksetup(_ arguments: [String]) throws -> String {
        try run("/usr/sbin/networksetup", arguments)
    }

    /// Runs a shell command after asking the user for administrator approval.
    private static func administrator(_ command: String) throws {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        _ = try run("/usr/bin/osascript",
                    ["-e", "do shell script \"\(escaped)\" with administrator privileges"])
    }

    private static func run(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errorData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw SystemModeError(message.isEmpty ? "The command failed." : message)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

struct SystemModeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
#endif
