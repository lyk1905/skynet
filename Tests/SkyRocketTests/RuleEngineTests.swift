import XCTest
@testable import SkyRocketCore

final class RuleEngineTests: XCTestCase {
    private let engine = RuleEngine()

    func testDomainExactSuffixAndKeywordMatching() {
        let rules = [
            RoutingRule(type: .domain, value: "exact.example.com", policy: .direct),
            RoutingRule(type: .domainSuffix, value: "example.com", policy: .proxy),
            RoutingRule(type: .domainKeyword, value: "tracker", policy: .reject),
            RoutingRule(type: .final, value: "", policy: .direct)
        ]

        // Exact match takes priority over suffix
        let exact = engine.evaluate(target: "EXACT.EXAMPLE.COM", rules: rules)
        XCTAssertEqual(exact.policy, .direct)
        XCTAssertEqual(exact.matchedRule?.type, .domain)

        // Subdomain matches suffix
        let sub = engine.evaluate(target: "api.example.com", rules: rules)
        XCTAssertEqual(sub.policy, .proxy)
        XCTAssertEqual(sub.matchedRule?.type, .domainSuffix)

        // Suffix boundary check: notexample.com must NOT match example.com
        let boundary = engine.evaluate(target: "notexample.com", rules: rules)
        XCTAssertEqual(boundary.policy, .direct)
        XCTAssertEqual(boundary.matchedRule?.type, .final)

        // Keyword match case-insensitive
        let kw = engine.evaluate(target: "https://sub.AdTracker-CDN.net:443/pixel", rules: rules)
        XCTAssertEqual(kw.policy, .reject)
        XCTAssertEqual(kw.matchedRule?.type, .domainKeyword)
    }

    func testIPv4AndIPv6CIDRMatching() {
        let rules = [
            RoutingRule(type: .ipCidr, value: "192.168.0.0/16", policy: .direct),
            RoutingRule(type: .ipCidr, value: "172.16.0.0/12", policy: .direct),
            RoutingRule(type: .ipCidr, value: "203.0.113.42/32", policy: .reject),
            RoutingRule(type: .ipCidr6, value: "fc00::/7", policy: .direct),
            RoutingRule(type: .ipCidr6, value: "2001:db8:abcd::/48", policy: .proxy),
            RoutingRule(type: .final, value: "", policy: .proxy)
        ]

        XCTAssertEqual(engine.evaluate(target: "192.168.42.9", rules: rules).policy, .direct)
        XCTAssertEqual(engine.evaluate(target: "172.31.255.1", rules: rules).policy, .direct)
        XCTAssertEqual(engine.evaluate(target: "172.32.0.1", rules: rules).matchedRule?.type, .final)
        XCTAssertEqual(engine.evaluate(target: "203.0.113.42", rules: rules).policy, .reject)
        XCTAssertEqual(engine.evaluate(target: "fd12:3456::1", rules: rules).policy, .direct)
        XCTAssertEqual(engine.evaluate(target: "2001:db8:abcd:0001::5", rules: rules).matchedRule?.type, .ipCidr6)
    }

    func testGeoIPAndPriorityAndDisabledRules() {
        let rules = [
            RoutingRule(type: .domainSuffix, value: "google.com", policy: .reject, isEnabled: false),
            RoutingRule(type: .domainSuffix, value: "google.com", policy: .proxy, isEnabled: true),
            RoutingRule(type: .geoIP, value: "LAN", policy: .direct),
            RoutingRule(type: .geoIP, value: "CN", policy: .direct),
            RoutingRule(type: .final, value: "", policy: .proxy)
        ]

        // Disabled first rule must be skipped
        let google = engine.evaluate(target: "www.google.com", rules: rules)
        XCTAssertEqual(google.policy, .proxy)

        // GeoIP LAN & CN
        XCTAssertEqual(engine.evaluate(target: "10.0.1.5", rules: rules).policy, .direct)
        XCTAssertEqual(engine.evaluate(target: "223.5.5.5", rules: rules).policy, .direct)
        XCTAssertEqual(engine.evaluate(target: "example.cn", rules: rules).policy, .direct)
        XCTAssertEqual(engine.evaluate(target: "8.8.8.8", rules: rules).policy, .proxy)
    }

    func testGlobalRoutingModesOverrideRules() {
        let rules = ConfigParser.defaultRules

        XCTAssertEqual(engine.evaluate(target: "ads.doubleclick.net", rules: rules, mode: .config).policy, .reject)
        XCTAssertEqual(engine.evaluate(target: "ads.doubleclick.net", rules: rules, mode: .direct).policy, .direct)
        XCTAssertEqual(engine.evaluate(target: "192.168.1.1", rules: rules, mode: .proxy).policy, .proxy)

        // Scene mode adapts to active scene preset
        XCTAssertEqual(
            engine.evaluate(target: "api.github.com", rules: rules, mode: .scene, activeScene: .homeWiFi).policy,
            .direct
        )
        XCTAssertEqual(
            engine.evaluate(target: "192.168.1.1", rules: rules, mode: .scene, activeScene: .publicWiFi).policy,
            .proxy
        )
        XCTAssertEqual(
            engine.evaluate(target: "192.168.1.1", rules: rules, mode: .scene, activeScene: .autoRule).policy,
            .direct
        )
    }
}
