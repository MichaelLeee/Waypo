import Foundation

/// Which trigger starts a script.
public enum ScriptKind: String, Codable, CaseIterable, Sendable {
    case manual
    case cron
    case event
}

/// Lifecycle moments a script can subscribe to. Raw values are the stable
/// wire names; the UI supplies its own copy.
public enum ScriptEvent: String, Codable, CaseIterable, Sendable {
    case tunnelConnected = "tunnel.connected"
    case tunnelDisconnected = "tunnel.disconnected"
    case appLaunched = "app.launched"
    case appForeground = "app.foreground"
}

/// Where a script came from. Imported scripts never auto-run.
public enum ScriptOrigin: String, Codable, Sendable {
    case user
    case imported
}

/// How a run ended.
public enum ScriptOutcome: String, Codable, Sendable {
    case success
    case timeout
    case error
    case skipped
}

/// One script definition. Stored under its own App Group key rather than
/// inside `TunnelConfiguration`, so script source is never serialized into
/// the payload the packet tunnel provider reads.
public struct Script: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: ScriptKind
    public var source: String
    /// Plain global exposed to the script as `$argument`.
    public var argument: String?
    /// Present for `kind == .cron`.
    public var schedule: ScriptSchedule?
    /// Present for `kind == .event`.
    public var event: ScriptEvent?
    public var isEnabled: Bool
    public var origin: ScriptOrigin
    public var createdAt: Date
    public var updatedAt: Date
    public var lastRunAt: Date?
    /// Anchor the scheduler measures the next fire from. Manual runs
    /// deliberately do not move it.
    public var lastScheduledFireAt: Date?
    public var lastOutcome: ScriptOutcome?

    public init(id: UUID = UUID(), name: String, kind: ScriptKind = .manual, source: String = "",
         argument: String? = nil, schedule: ScriptSchedule? = nil, event: ScriptEvent? = nil,
         isEnabled: Bool = true, origin: ScriptOrigin = .user, createdAt: Date = Date(),
         updatedAt: Date = Date(), lastRunAt: Date? = nil,
         lastScheduledFireAt: Date? = nil, lastOutcome: ScriptOutcome? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.source = source
        self.argument = argument
        self.schedule = schedule
        self.event = event
        self.isEnabled = isEnabled
        self.origin = origin
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastRunAt = lastRunAt
        self.lastScheduledFireAt = lastScheduledFireAt
        self.lastOutcome = lastOutcome
    }

    public enum CodingKeys: String, CodingKey {
        case id, name, kind, source, argument, schedule, event, isEnabled, origin
        case createdAt, updatedAt, lastRunAt, lastScheduledFireAt, lastOutcome
    }

    /// Every field past `name` is optional with a default, so a stored script
    /// written by an older build still decodes. A schedule that no longer
    /// parses (`try?` flattens the optional) leaves the script without one
    /// rather than failing the whole decode.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = container.decodeStringEnum(ScriptKind.self, forKey: .kind) ?? .manual
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        argument = try container.decodeIfPresent(String.self, forKey: .argument)
        schedule = (try? container.decodeIfPresent(ScriptSchedule.self, forKey: .schedule)) ?? nil
        event = container.decodeStringEnum(ScriptEvent.self, forKey: .event)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        origin = container.decodeStringEnum(ScriptOrigin.self, forKey: .origin) ?? .user
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        lastRunAt = try container.decodeIfPresent(Date.self, forKey: .lastRunAt)
        lastScheduledFireAt = try container.decodeIfPresent(Date.self, forKey: .lastScheduledFireAt)
        lastOutcome = container.decodeStringEnum(ScriptOutcome.self, forKey: .lastOutcome)
    }
}

/// One completed run, kept for the history list. `scriptName` is captured at
/// run time so history survives the script being renamed or deleted.
public struct ScriptRunRecord: Codable, Hashable, Sendable, Identifiable {
    public enum Trigger: String, Codable, Hashable, Sendable {
        case manual
        case schedule
        case event
    }

    public var id: UUID
    public var scriptID: UUID
    public var scriptName: String
    public var trigger: Trigger
    public var startedAt: Date
    public var duration: TimeInterval
    public var outcome: ScriptOutcome
    /// Whatever `$done` produced, already truncated by the store.
    public var output: String?
    /// Captured `console` output, oldest first.
    public var log: [String]

    public init(id: UUID = UUID(), scriptID: UUID, scriptName: String, trigger: Trigger,
         startedAt: Date, duration: TimeInterval, outcome: ScriptOutcome,
         output: String? = nil, log: [String] = []) {
        self.id = id
        self.scriptID = scriptID
        self.scriptName = scriptName
        self.trigger = trigger
        self.startedAt = startedAt
        self.duration = duration
        self.outcome = outcome
        self.output = output
        self.log = log
    }
}

/// A network request a script asked for. The scheme is validated before
/// anything is sent; only `http` and `https` are allowed through.
public struct ScriptHTTPRequest: Sendable {
    public enum Method: String, Sendable, CaseIterable {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case delete = "DELETE"
    }

    public var method: Method
    public var url: String
    public var headers: [String: String]
    public var body: String?

    public init(method: Method, url: String, headers: [String: String], body: String? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// What came back. A non-2xx status is still a response, not an error, so the
/// script can decide what to do with it.
public struct ScriptHTTPResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: String

    public init(status: Int, headers: [String: String], body: String) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

/// Why a request produced no response at all. `message` is what the script
/// receives as its callback's error argument.
public struct ScriptHTTPError: Error, Sendable {
    public var message: String

    public init(message: String) {
        self.message = message
    }
}

/// The console channel a captured line came from.
public enum ScriptLogLevel: String, Sendable, CaseIterable {
    case log
    case warn
    case error

    public var prefix: String {
        switch self {
        case .log: ""
        case .warn: "[warn] "
        case .error: "[error] "
        }
    }
}

/// A read-only snapshot of the app handed to a run as `$waypo`. Built on the
/// main actor before the run starts, so a running script never reaches back
/// into the controller.
public struct ScriptEnvironment: Codable, Sendable {
    public struct Server: Codable, Sendable {
        public var id: UUID
        public var name: String
        public var transport: String

        public init(id: UUID, name: String, transport: String) {
            self.id = id
            self.name = name
            self.transport = transport
        }
    }

    public var profile: String
    /// One of `connected`, `connecting`, `disconnecting`, `disconnected`,
    /// `reasserting`, `invalid`. A plain string so a script can compare it
    /// without knowing the platform type behind it.
    public var status: String
    public var isActive: Bool
    public var activeServerID: UUID?
    public var version: String
    public var servers: [Server]

    public static let empty = ScriptEnvironment(profile: "", status: "invalid",
                                         isActive: false, activeServerID: nil,
                                         version: "", servers: [])

    public init(profile: String, status: String, isActive: Bool, activeServerID: UUID? = nil, version: String, servers: [Server]) {
        self.profile = profile
        self.status = status
        self.isActive = isActive
        self.activeServerID = activeServerID
        self.version = version
        self.servers = servers
    }
}

/// What one run produced. The caps are applied here so nothing downstream has
/// to remember them.
public struct ScriptResult: Sendable {
    public var outcome: ScriptOutcome
    public var output: String?
    /// Captured console lines, oldest first.
    public var log: [String]
    public var duration: TimeInterval

    public init(outcome: ScriptOutcome, output: String? = nil, log: [String] = [],
         duration: TimeInterval) {
        self.outcome = outcome
        self.output = output.map {
            ScriptLimits.truncate($0, toUTF8Bytes: ScriptLimits.outputBytes)
        }
        self.log = ScriptLimits.truncateLog(log)
        self.duration = duration
    }
}

extension KeyedDecodingContainer {
    /// Decodes a string-backed enum, returning nil when the key is absent,
    /// the value is the wrong shape, or the case no longer exists. Keeps a
    /// removed case from failing the decode of everything around it.
    public func decodeStringEnum<T: RawRepresentable>(_ type: T.Type, forKey key: Key) -> T?
    where T.RawValue == String {
        guard let raw = try? decode(String.self, forKey: key) else { return nil }
        return T(rawValue: raw)
    }
}

/// Ceilings on everything a script can accumulate.
public enum ScriptLimits {
    public static let history = 100
    public static let outputBytes = 8 * 1024
    public static let logBytes = 2 * 1024
    public static let persistentKeys = 256
    public static let persistentBytes = 256 * 1024

    /// Truncates to at most `limit` UTF-8 bytes without splitting a
    /// character, marking the cut with an ellipsis.
    public static func truncate(_ text: String, toUTF8Bytes limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        guard limit >= 3 else { return "" }
        let budget = limit - 3
        var kept = ""
        var used = 0
        for character in text {
            let size = String(character).utf8.count
            if used + size > budget { break }
            kept.append(character)
            used += size
        }
        return kept + "…"
    }

    /// Keeps the leading lines that fit the total byte budget. A line that
    /// does not fit is dropped whole rather than cut mid-line.
    public static func truncateLog(_ lines: [String]) -> [String] {
        var kept: [String] = []
        var used = 0
        for line in lines {
            let size = line.utf8.count + 1
            if used + size > logBytes { break }
            kept.append(line)
            used += size
        }
        return kept
    }
}
