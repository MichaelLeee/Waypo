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
