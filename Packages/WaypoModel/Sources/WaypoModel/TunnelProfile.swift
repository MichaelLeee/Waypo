import Foundation

/// A named, independently persisted set of servers and tunnel settings.
public struct TunnelProfile: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var configuration: TunnelConfiguration
    /// Present when this profile came from a remote source that should be
    /// fetched again. Absent for a profile the user built or imported by hand.
    ///
    /// This lives on the profile and not in a sibling store because the store
    /// already persists the whole profile set and mirrors only the active
    /// profile's configuration to the extension — so a stale subscription can
    /// never outlive its profile or reach the tunnel.
    public var subscription: Subscription?
    /// The rules as the user typed them, with comments and list addresses.
    public var ruleText: String? = nil
    /// What the rules looked like when that text was saved, to spot later edits.
    public var ruleTextResult: String? = nil
    public var ruleTextDate: Date? = nil

    public init(id: UUID = UUID(), name: String,
         configuration: TunnelConfiguration = .empty,
         subscription: Subscription? = nil) {
        self.id = id
        self.name = name
        self.configuration = configuration
        self.subscription = subscription
    }
}

/// How a profile keeps itself current, and what the provider last said about
/// the account.
public struct Subscription: Codable, Hashable, Sendable {
    /// Daily. Providers change their server list on the order of days, and a
    /// shorter default would spend the user's quota on fetches.
    public static let defaultInterval: TimeInterval = 86_400

    public var url: String
    public var interval: TimeInterval = Subscription.defaultInterval
    public var lastUpdated: Date?
    /// Why the last attempt failed, kept so the failure is visible until the
    /// next one succeeds. A failed refresh never changes the configuration.
    public var lastError: String?
    public var userInfo: SubscriptionUserInfo?

    public init(url: String, interval: TimeInterval = Subscription.defaultInterval, lastUpdated: Date? = nil, lastError: String? = nil, userInfo: SubscriptionUserInfo? = nil) {
        self.url = url
        self.interval = interval
        self.lastUpdated = lastUpdated
        self.lastError = lastError
        self.userInfo = userInfo
    }
}

/// Everything the store persists for multi-profile support.
public struct ProfileSet: Codable, Hashable, Sendable {
    public var profiles: [TunnelProfile]
    public var activeProfileID: UUID

    public var activeProfile: TunnelProfile? {
        profiles.first { $0.id == activeProfileID }
    }

    public init(profiles: [TunnelProfile], activeProfileID: UUID) {
        self.profiles = profiles
        self.activeProfileID = activeProfileID
    }
}
