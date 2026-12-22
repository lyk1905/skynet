import Foundation

public enum RoutingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case config = "Config"
    case proxy = "Proxy"
    case direct = "Direct"
    case scene = "Scene"

    public var id: String { rawValue }

    public var descriptionText: String {
        switch self {
        case .config: return "Rule-based smart routing"
        case .proxy: return "Route all traffic via active node"
        case .direct: return "Bypass proxy for all traffic"
        case .scene: return "Adapt routing to network scene"
        }
    }
}

public enum ScenePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case autoRule = "Auto (Config)"
    case homeWiFi = "Home Wi-Fi (Direct)"
    case publicWiFi = "Public Wi-Fi (Proxy)"
    case cellular = "Cellular (Config)"

    public var id: String { rawValue }

    public var effectiveMode: RoutingMode {
        switch self {
        case .autoRule, .cellular: return .config
        case .homeWiFi: return .direct
        case .publicWiFi: return .proxy
        }
    }
}

public enum RuleType: String, Codable, CaseIterable, Identifiable, Sendable {
    case domain = "DOMAIN"
    case domainSuffix = "DOMAIN-SUFFIX"
    case domainKeyword = "DOMAIN-KEYWORD"
    case ipCidr = "IP-CIDR"
    case ipCidr6 = "IP-CIDR6"
    case geoIP = "GEOIP"
    case final = "FINAL"

    public var id: String { rawValue }

    public var requiresValue: Bool {
        self != .final
    }

    public var placeholder: String {
        switch self {
        case .domain: return "api.github.com"
        case .domainSuffix: return "google.com"
        case .domainKeyword: return "analytics"
        case .ipCidr: return "192.168.0.0/16"
        case .ipCidr6: return "fc00::/7"
        case .geoIP: return "CN"
        case .final: return ""
        }
    }

    public static func parse(_ raw: String) -> RuleType? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if normalized == "MATCH" {
            return .final
        }
        return RuleType(rawValue: normalized)
    }
}

public enum RulePolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case proxy = "PROXY"
    case direct = "DIRECT"
    case reject = "REJECT"

    public var id: String { rawValue }

    public static func parse(_ raw: String) -> RulePolicy? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch normalized {
        case "PROXY": return .proxy
        case "DIRECT": return .direct
        case "REJECT", "REJECT-TINYGIF", "REJECT-DROP": return .reject
        default: return nil
        }
    }
}

public struct RoutingRule: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var type: RuleType
    public var value: String
    public var policy: RulePolicy
    public var isEnabled: Bool
    public var noResolve: Bool
    public var comment: String

    public init(
        id: UUID = UUID(),
        type: RuleType,
        value: String = "",
        policy: RulePolicy,
        isEnabled: Bool = true,
        noResolve: Bool = false,
        comment: String = ""
    ) {
        self.id = id
        self.type = type
        self.value = value
        self.policy = policy
        self.isEnabled = isEnabled
        self.noResolve = noResolve
        self.comment = comment
    }

    public var formattedLine: String {
        if type == .final {
            return "FINAL,\(policy.rawValue)"
        }
        var parts = [type.rawValue, value, policy.rawValue]
        if noResolve && (type == .ipCidr || type == .ipCidr6 || type == .geoIP) {
            parts.append("no-resolve")
        }
        return parts.joined(separator: ",")
    }
}

public struct RuleMatchResult: Equatable, Sendable {
    public let target: String
    public let policy: RulePolicy
    public let matchedRule: RoutingRule?
    public let reason: String
    public let evaluationMicros: Int

    public init(
        target: String,
        policy: RulePolicy,
        matchedRule: RoutingRule?,
        reason: String,
        evaluationMicros: Int
    ) {
        self.target = target
        self.policy = policy
        self.matchedRule = matchedRule
        self.reason = reason
        self.evaluationMicros = evaluationMicros
    }

    public var ruleSummary: String {
        if let rule = matchedRule {
            return rule.formattedLine
        }
        return reason
    }
}
