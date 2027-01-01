import Foundation

/// All of a profile's routing rules as editable `TYPE,value,POLICY` lines.
enum RuleText {
    static let supported: Set<String> = ["DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "IP-CIDR", "IP-CIDR6", "DST-PORT"]

    /// Rules a line cannot express are kept as they are when the text is saved.
    static func canWrite(_ rule: RoutingRule) -> Bool {
        let addresses = rule.domains + rule.domainSuffixes + rule.domainKeywords + rule.ipCIDRs
        return rule.ruleSetTags.isEmpty && !rule.invert && (rule.ports.isEmpty || addresses.isEmpty)
    }

    static func write(_ configuration: TunnelConfiguration) -> String {
        var names: [UUID: String] = [:]
        for server in configuration.servers { names[server.id] = server.name }
        for group in configuration.groups { names[group.id] = group.name }
        func name(_ id: UUID?) -> String { id.flatMap { names[$0] } ?? "PROXY" }

        var lines: [String] = []
        for rule in configuration.rules where canWrite(rule) {
            let policy = switch rule.action {
            case .direct: "DIRECT"
            case .reject: "REJECT"
            case .route: name(rule.outboundID)
            }
            lines += rule.domains.map { "DOMAIN,\($0),\(policy)" }
            lines += rule.domainSuffixes.map { "DOMAIN-SUFFIX,\($0),\(policy)" }
            lines += rule.domainKeywords.map { "DOMAIN-KEYWORD,\($0),\(policy)" }
            lines += rule.ipCIDRs.map { "IP-CIDR,\($0),\(policy)" }
            lines += rule.ports.map { "DST-PORT,\($0),\(policy)" }
        }
        let final = switch configuration.finalPolicy.kind {
        case .direct: "DIRECT"
        case .reject: "REJECT"
        case .outbound: name(configuration.finalPolicy.outboundID)
        case .active: "PROXY"
        }
        return (lines + ["FINAL,\(final)"]).joined(separator: "\n")
    }

    /// Turns one downloaded `.list` into rule lines that share a policy.
    static func lines(fromList list: String, policy: String) -> (lines: [String], skipped: Int) {
        var lines: [String] = []
        var skipped = 0
        for raw in list.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            let parts = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count > 1, supported.contains(parts[0].uppercased()) {
                lines.append("\(parts[0]),\(parts[1]),\(policy)")
            } else if parts.count == 1, !line.contains(" "), line.contains(".") {
                let type = line.contains("/") ? "IP-CIDR" : line.hasPrefix(".") ? "DOMAIN-SUFFIX" : "DOMAIN"
                lines.append("\(type),\(line.trimmingPrefix(".")),\(policy)")
            } else {
                skipped += 1
            }
        }
        return (lines, skipped)
    }

    /// Replaces each `RULE-SET,https://…,POLICY` line with the list's contents.
    static func expand(_ text: String) async -> (text: String, errors: [String], skipped: Int) {
        var output: [String] = []
        var errors: [String] = []
        var skipped = 0
        for line in text.components(separatedBy: .newlines) {
            let parts = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 3, parts[0].uppercased() == "RULE-SET" else {
                output.append(line)
                continue
            }
            guard let url = URL(string: parts[1]), url.scheme == "https",
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1_000_000
            else {
                errors.append("Could not download \(parts[1]) (https only, under 1 MB).")
                continue
            }
            let list = lines(fromList: String(decoding: data, as: UTF8.self), policy: parts[2])
            output += list.lines
            skipped += list.skipped
        }
        return (output.joined(separator: "\n"), errors, skipped)
    }

    /// Joins neighbours with one destination, so a long list stays a few rules.
    static func merged(_ rules: [RoutingRule]) -> [RoutingRule] {
        var result: [RoutingRule] = []
        for rule in rules {
            if var last = result.last, last.action == rule.action, last.outboundID == rule.outboundID,
               last.ports.isEmpty, rule.ports.isEmpty {
                last.domains += rule.domains
                last.domainSuffixes += rule.domainSuffixes
                last.domainKeywords += rule.domainKeywords
                last.ipCIDRs += rule.ipCIDRs
                result[result.count - 1] = last
            } else {
                result.append(rule)
            }
        }
        return result
    }
}
