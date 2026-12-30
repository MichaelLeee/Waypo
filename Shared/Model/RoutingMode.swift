import Foundation

/// How traffic is split, chosen at connect time. The saved rules are untouched.
enum RoutingMode: String, CaseIterable {
    case rules, global, direct

    func apply(to configuration: TunnelConfiguration) -> TunnelConfiguration {
        guard self != .rules else { return configuration }
        var result = configuration
        result.rules = []
        result.ruleSets = []
        result.finalPolicy = .active
        if self == .direct {
            result.finalPolicy.kind = .direct
        }
        return result
    }
}

extension RoutingRule {
    /// A rule for wherever this connection went: its domain and subdomains,
    /// or the single address when no domain is known.
    static func matching(_ connection: EngineConnection, action: Action) -> RoutingRule {
        if let domain = connection.domain, !domain.isEmpty {
            return RoutingRule(domainSuffixes: [domain], action: action)
        }
        let destination = connection.destination
        let end = destination.lastIndex(of: ":") ?? destination.endIndex
        let host = destination[..<end].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return RoutingRule(ipCIDRs: [host + (host.contains(":") ? "/128" : "/32")], action: action)
    }
}
