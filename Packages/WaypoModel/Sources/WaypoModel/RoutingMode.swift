import Foundation

/// How traffic is split, chosen at connect time. The saved rules are untouched.
public enum RoutingMode: String, CaseIterable {
    case rules, global, direct

    public func apply(to configuration: TunnelConfiguration) -> TunnelConfiguration {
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

/// Ready-made rules that can be added with one click.
public enum RoutingPreset: String, CaseIterable {
    case localNetwork = "Local Network Direct"
    case apple = "Apple Services Direct"

    public var rule: RoutingRule {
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
    public func adding(to rules: [RoutingRule]) -> [RoutingRule] {
        let wanted = rule
        let present = rules.contains {
            $0.action == wanted.action && $0.domainSuffixes == wanted.domainSuffixes
                && $0.ipCIDRs == wanted.ipCIDRs
        }
        return present ? rules : rules + [wanted]
    }
}
