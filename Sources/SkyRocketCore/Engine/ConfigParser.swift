import Foundation

public struct ParsedConfig: Equatable, Sendable {
    public var generalSettings: [String: String]
    public var rules: [RoutingRule]
    public var dnsServers: [String]
    public var ipv6Enabled: Bool?

    public init(
        generalSettings: [String: String] = [:],
        rules: [RoutingRule] = [],
        dnsServers: [String] = [],
        ipv6Enabled: Bool? = nil
    ) {
        self.generalSettings = generalSettings
        self.rules = rules
        self.dnsServers = dnsServers
        self.ipv6Enabled = ipv6Enabled
    }
}

public enum ConfigParser {
    public static let defaultRules: [RoutingRule] = [
        // Ad & Tracker Rejects
        RoutingRule(type: .domainSuffix, value: "doubleclick.net", policy: .reject, comment: "Ad network"),
        RoutingRule(type: .domainSuffix, value: "googlesyndication.com", policy: .reject, comment: "Ad network"),
        RoutingRule(type: .domainKeyword, value: "adservice", policy: .reject, comment: "Ad tracker"),

        // Local & LAN Bypass
        RoutingRule(type: .domain, value: "localhost", policy: .direct, comment: "Loopback"),
        RoutingRule(type: .domainSuffix, value: "local", policy: .direct, comment: "mDNS"),
        RoutingRule(type: .ipCidr, value: "127.0.0.0/8", policy: .direct, noResolve: true, comment: "Loopback"),
        RoutingRule(type: .ipCidr, value: "10.0.0.0/8", policy: .direct, noResolve: true, comment: "RFC1918"),
        RoutingRule(type: .ipCidr, value: "172.16.0.0/12", policy: .direct, noResolve: true, comment: "RFC1918"),
        RoutingRule(type: .ipCidr, value: "192.168.0.0/16", policy: .direct, noResolve: true, comment: "LAN"),
        RoutingRule(type: .ipCidr6, value: "fc00::/7", policy: .direct, noResolve: true, comment: "IPv6 ULA"),
        RoutingRule(type: .geoIP, value: "LAN", policy: .direct, noResolve: true, comment: "Private LAN"),

        // Direct Domestic / Apple CDN
        RoutingRule(type: .domainSuffix, value: "cn", policy: .direct, comment: "CN TLD"),
        RoutingRule(type: .domainSuffix, value: "baidu.com", policy: .direct, comment: "Direct CN"),
        RoutingRule(type: .domainSuffix, value: "qq.com", policy: .direct, comment: "Direct CN"),
        RoutingRule(type: .domainSuffix, value: "apple.com", policy: .direct, comment: "Apple CDN"),
        RoutingRule(type: .geoIP, value: "CN", policy: .direct, noResolve: true, comment: "China GeoIP"),

        // Global Proxy Services
        RoutingRule(type: .domainSuffix, value: "github.com", policy: .proxy, comment: "Developer"),
        RoutingRule(type: .domainSuffix, value: "githubusercontent.com", policy: .proxy, comment: "Developer"),
        RoutingRule(type: .domainSuffix, value: "google.com", policy: .proxy, comment: "Global"),
        RoutingRule(type: .domainSuffix, value: "openai.com", policy: .proxy, comment: "AI"),
        RoutingRule(type: .domainSuffix, value: "anthropic.com", policy: .proxy, comment: "AI"),
        RoutingRule(type: .domainKeyword, value: "telegram", policy: .proxy, comment: "Messaging"),

        // Fallback
        RoutingRule(type: .final, value: "", policy: .proxy, comment: "Default fallback")
    ]

    public static func parse(_ rawConfig: String) -> ParsedConfig {
        var currentSection = ""
        var general: [String: String] = [:]
        var rules: [RoutingRule] = []
        var dnsServers: [String] = []
        var ipv6Enabled: Bool?

        for rawLine in rawConfig.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") || line.hasPrefix("//") {
                continue
            }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                currentSection = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces).lowercased()
                continue
            }

            switch currentSection {
            case "general":
                if let eq = line.firstIndex(of: "=") {
                    let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
                    let val = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                    general[key] = val
                    if key == "dns-server" {
                        dnsServers = val
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty && $0.lowercased() != "system" }
                    } else if key == "ipv6" {
                        ipv6Enabled = val.lowercased() == "true"
                    }
                }

            case "rule", "":
                if let rule = parseRuleLine(line) {
                    rules.append(rule)
                }

            default:
                continue
            }
        }

        return ParsedConfig(
            generalSettings: general,
            rules: rules,
            dnsServers: dnsServers,
            ipv6Enabled: ipv6Enabled
        )
    }

    public static func parseRuleLine(_ rawLine: String) -> RoutingRule? {
        let stripped: String
        let comment: String
        if let hashIndex = rawLine.firstIndex(of: "#") {
            stripped = String(rawLine[..<hashIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            comment = String(rawLine[rawLine.index(after: hashIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            stripped = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            comment = ""
        }

        let parts = stripped.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, let type = RuleType.parse(parts[0]) else {
            return nil
        }

        if type == .final {
            guard let policy = RulePolicy.parse(parts[1]) else { return nil }
            return RoutingRule(type: .final, value: "", policy: policy, isEnabled: true, comment: comment)
        }

        guard parts.count >= 3, let policy = RulePolicy.parse(parts[2]) else {
            return nil
        }
        let noResolve = parts.dropFirst(3).contains { $0.lowercased() == "no-resolve" }
        return RoutingRule(
            type: type,
            value: parts[1],
            policy: policy,
            isEnabled: true,
            noResolve: noResolve,
            comment: comment
        )
    }

    public static func serialize(rules: [RoutingRule], dnsConfig: DNSConfig) -> String {
        var lines: [String] = [
            "# skynet Shadowrocket-Compatible Configuration",
            "[General]",
            "bypass-system = true",
            "skip-proxy = 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, localhost, *.local",
            "dns-server = \(dnsConfig.servers.isEmpty ? "system" : dnsConfig.servers.joined(separator: ", "))",
            "ipv6 = \(dnsConfig.ipv6Enabled ? "true" : "false")"
        ]

        if dnsConfig.dohEnabled && !dnsConfig.dohURL.isEmpty {
            lines.append("doh-server = \(dnsConfig.dohURL)")
        }

        lines.append("")
        lines.append("[Rule]")
        for rule in rules {
            let prefix = rule.isEnabled ? "" : "# "
            let suffix = rule.comment.isEmpty ? "" : " # \(rule.comment)"
            lines.append("\(prefix)\(rule.formattedLine)\(suffix)")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    public static func exportJSON(snapshot: SkyRocketSnapshot) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        guard let str = String(data: data, encoding: .utf8) else {
            throw ProxyURIError.invalidJSON
        }
        return str
    }

    public static func importJSON(_ raw: String) throws -> SkyRocketSnapshot {
        guard let data = raw.data(using: .utf8) else {
            throw ProxyURIError.invalidJSON
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SkyRocketSnapshot.self, from: data)
    }
}
