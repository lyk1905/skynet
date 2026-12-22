import Foundation
import Darwin

public struct RuleEngine: Sendable {
    public init() {}

    public func evaluate(
        target rawTarget: String,
        rules: [RoutingRule],
        mode: RoutingMode = .config,
        activeScene: ScenePreset = .autoRule
    ) -> RuleMatchResult {
        let start = CFAbsoluteTimeGetCurrent()
        let cleaned = normalizeTarget(rawTarget)

        let effectiveMode = mode == .scene ? activeScene.effectiveMode : mode

        switch effectiveMode {
        case .direct:
            return RuleMatchResult(
                target: cleaned,
                policy: .direct,
                matchedRule: nil,
                reason: mode == .scene ? "Scene (\(activeScene.rawValue)) -> DIRECT" : "Global Direct Mode",
                evaluationMicros: elapsedMicros(since: start)
            )
        case .proxy:
            return RuleMatchResult(
                target: cleaned,
                policy: .proxy,
                matchedRule: nil,
                reason: mode == .scene ? "Scene (\(activeScene.rawValue)) -> PROXY" : "Global Proxy Mode",
                evaluationMicros: elapsedMicros(since: start)
            )
        case .config, .scene:
            break
        }

        let targetLower = cleaned.lowercased()
        let parsedIPv4 = IPAddressMatcher.parseIPv4(targetLower)
        let parsedIPv6 = parsedIPv4 == nil ? IPAddressMatcher.parseIPv6(targetLower) : nil

        for rule in rules where rule.isEnabled {
            switch rule.type {
            case .domain:
                if targetLower == rule.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                    return RuleMatchResult(
                        target: cleaned,
                        policy: rule.policy,
                        matchedRule: rule,
                        reason: "Matched exact domain",
                        evaluationMicros: elapsedMicros(since: start)
                    )
                }

            case .domainSuffix:
                let suffix = rule.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !suffix.isEmpty else { continue }
                if targetLower == suffix || targetLower.hasSuffix(".\(suffix)") {
                    return RuleMatchResult(
                        target: cleaned,
                        policy: rule.policy,
                        matchedRule: rule,
                        reason: "Matched domain suffix",
                        evaluationMicros: elapsedMicros(since: start)
                    )
                }

            case .domainKeyword:
                let keyword = rule.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !keyword.isEmpty else { continue }
                if targetLower.contains(keyword) {
                    return RuleMatchResult(
                        target: cleaned,
                        policy: rule.policy,
                        matchedRule: rule,
                        reason: "Matched domain keyword",
                        evaluationMicros: elapsedMicros(since: start)
                    )
                }

            case .ipCidr:
                if let ip = parsedIPv4, IPAddressMatcher.matchesIPv4CIDR(ip, cidr: rule.value) {
                    return RuleMatchResult(
                        target: cleaned,
                        policy: rule.policy,
                        matchedRule: rule,
                        reason: "Matched IPv4 CIDR",
                        evaluationMicros: elapsedMicros(since: start)
                    )
                }

            case .ipCidr6:
                if let ip6 = parsedIPv6, IPAddressMatcher.matchesIPv6CIDR(ip6, cidr: rule.value) {
                    return RuleMatchResult(
                        target: cleaned,
                        policy: rule.policy,
                        matchedRule: rule,
                        reason: "Matched IPv6 CIDR",
                        evaluationMicros: elapsedMicros(since: start)
                    )
                }

            case .geoIP:
                let country = rule.value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if GeoIPClassifier.matches(target: targetLower, ipv4: parsedIPv4, ipv6: parsedIPv6, countryCode: country) {
                    return RuleMatchResult(
                        target: cleaned,
                        policy: rule.policy,
                        matchedRule: rule,
                        reason: "Matched GeoIP (\(country))",
                        evaluationMicros: elapsedMicros(since: start)
                    )
                }

            case .final:
                return RuleMatchResult(
                    target: cleaned,
                    policy: rule.policy,
                    matchedRule: rule,
                    reason: "Matched FINAL rule",
                    evaluationMicros: elapsedMicros(since: start)
                )
            }
        }

        return RuleMatchResult(
            target: cleaned,
            policy: .direct,
            matchedRule: nil,
            reason: "Default fallback (no FINAL rule)",
            evaluationMicros: elapsedMicros(since: start)
        )
    }

    public func normalizeTarget(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let schemeRange = value.range(of: "://") {
            value = String(value[schemeRange.upperBound...])
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[..<slash])
        }
        if value.hasPrefix("["), let close = value.firstIndex(of: "]") {
            value = String(value[value.index(after: value.startIndex)..<close])
        } else if value.filter({ $0 == ":" }).count == 1, let colon = value.lastIndex(of: ":") {
            value = String(value[..<colon])
        }
        if value.hasSuffix(".") {
            value.removeLast()
        }
        return value
    }

    private func elapsedMicros(since start: CFAbsoluteTime) -> Int {
        max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1_000_000))
    }
}

public enum IPAddressMatcher {
    public struct IPv6Address: Equatable, Sendable {
        public let high: UInt64
        public let low: UInt64

        public init(high: UInt64, low: UInt64) {
            self.high = high
            self.low = low
        }
    }

    public static func parseIPv4(_ string: String) -> UInt32? {
        var addr = in_addr()
        let result = string.withCString { inet_pton(AF_INET, $0, &addr) }
        guard result == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    public static func matchesIPv4CIDR(_ ip: UInt32, cidr: String) -> Bool {
        let parts = cidr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/")
        guard parts.count == 2,
              let network = parseIPv4(String(parts[0])),
              let prefix = Int(parts[1]),
              (0...32).contains(prefix) else {
            return false
        }
        if prefix == 0 { return true }
        let mask: UInt32 = ~UInt32(0) << UInt32(32 - prefix)
        return (ip & mask) == (network & mask)
    }

    public static func parseIPv6(_ string: String) -> IPv6Address? {
        var addr = in6_addr()
        let result = string.withCString { inet_pton(AF_INET6, $0, &addr) }
        guard result == 1 else { return nil }
        return withUnsafeBytes(of: &addr) { raw in
            let high = raw.load(fromByteOffset: 0, as: UInt64.self).bigEndian
            let low = raw.load(fromByteOffset: 8, as: UInt64.self).bigEndian
            return IPv6Address(high: high, low: low)
        }
    }

    public static func matchesIPv6CIDR(_ ip: IPv6Address, cidr: String) -> Bool {
        let parts = cidr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/")
        guard parts.count == 2,
              let network = parseIPv6(String(parts[0])),
              let prefix = Int(parts[1]),
              (0...128).contains(prefix) else {
            return false
        }
        if prefix == 0 { return true }
        if prefix <= 64 {
            let mask: UInt64 = ~UInt64(0) << UInt64(64 - prefix)
            return (ip.high & mask) == (network.high & mask)
        } else {
            guard ip.high == network.high else { return false }
            let lowPrefix = prefix - 64
            let mask: UInt64 = ~UInt64(0) << UInt64(64 - lowPrefix)
            return (ip.low & mask) == (network.low & mask)
        }
    }
}

public enum GeoIPClassifier {
    private static let lanCIDRs = [
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
        "127.0.0.0/8",
        "169.254.0.0/16",
        "100.64.0.0/10"
    ]

    private static let lanCIDR6s = [
        "::1/128",
        "fc00::/7",
        "fe80::/10"
    ]

    private static let countryCIDRs: [String: [String]] = [
        "CN": [
            "1.0.1.0/24",
            "1.2.4.0/24",
            "36.0.0.0/8",
            "42.120.0.0/16",
            "58.14.0.0/15",
            "110.242.0.0/16",
            "114.114.114.0/24",
            "119.29.29.0/24",
            "180.76.76.0/24",
            "223.5.5.0/24",
            "223.6.6.0/24"
        ],
        "US": [
            "1.1.1.0/24",
            "8.8.8.0/24",
            "8.8.4.0/24",
            "13.32.0.0/15",
            "17.0.0.0/8",
            "104.16.0.0/12",
            "140.82.112.0/20",
            "142.250.0.0/15"
        ],
        "JP": [
            "45.76.192.0/18",
            "103.4.12.0/22",
            "133.0.0.0/8",
            "202.214.0.0/16"
        ],
        "SG": [
            "45.32.96.0/19",
            "103.21.244.0/22",
            "128.199.64.0/18"
        ]
    ]

    public static func matches(
        target: String,
        ipv4: UInt32?,
        ipv6: IPAddressMatcher.IPv6Address?,
        countryCode: String
    ) -> Bool {
        let code = countryCode.uppercased()
        if code == "LAN" || code == "PRIVATE" {
            if let ipv4 {
                return lanCIDRs.contains { IPAddressMatcher.matchesIPv4CIDR(ipv4, cidr: $0) }
            }
            if let ipv6 {
                return lanCIDR6s.contains { IPAddressMatcher.matchesIPv6CIDR(ipv6, cidr: $0) }
            }
            return target == "localhost" || target.hasSuffix(".local")
        }

        if let ipv4, let cidrs = countryCIDRs[code] {
            return cidrs.contains { IPAddressMatcher.matchesIPv4CIDR(ipv4, cidr: $0) }
        }

        // Lightweight TLD fallback for domain inputs when offline GeoIP is tested
        if ipv4 == nil && ipv6 == nil {
            if code == "CN" && (target.hasSuffix(".cn") || target == "cn") {
                return true
            }
            if code == "JP" && target.hasSuffix(".jp") {
                return true
            }
        }

        return false
    }
}
