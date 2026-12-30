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

/// Ready-made rules that can be added with one click.
enum RoutingPreset: String, CaseIterable {
    case localNetwork = "Local Network Direct"
    case apple = "Apple Services Direct"

    var rule: RoutingRule {
        switch self {
        case .localNetwork:
            RoutingRule(domainSuffixes: ["local"],
                        ipCIDRs: ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8"],
                        action: .direct)
        case .apple:
            RoutingRule(domainSuffixes: ["apple.com", "icloud.com"], action: .direct)
        }
    }

    /// Adds the rule after the user's own, so those still win.
    func adding(to rules: [RoutingRule]) -> [RoutingRule] {
        let wanted = rule
        let present = rules.contains {
            $0.action == wanted.action && $0.domainSuffixes == wanted.domainSuffixes
                && $0.ipCIDRs == wanted.ipCIDRs
        }
        return present ? rules : rules + [wanted]
    }
}
