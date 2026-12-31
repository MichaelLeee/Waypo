import Foundation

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
