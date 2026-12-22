import XCTest
@testable import SkyRocketCore

final class ConfigAndStoreTests: XCTestCase {
    func testConfigParserRoundTripAndMatchAlias() {
        let raw = """
        # Custom Config
        [General]
        dns-server = 1.1.1.1, 9.9.9.9
        ipv6 = true

        [Rule]
        DOMAIN,api.github.com,PROXY # GitHub API
        DOMAIN-SUFFIX,doubleclick.net,REJECT
        IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
        GEOIP,CN,DIRECT,no-resolve
        MATCH,PROXY
        """

        let parsed = ConfigParser.parse(raw)
        XCTAssertEqual(parsed.dnsServers, ["1.1.1.1", "9.9.9.9"])
        XCTAssertEqual(parsed.ipv6Enabled, true)
        XCTAssertEqual(parsed.rules.count, 5)
        XCTAssertEqual(parsed.rules[0].type, .domain)
        XCTAssertEqual(parsed.rules[0].comment, "GitHub API")
        XCTAssertEqual(parsed.rules[2].noResolve, true)
        XCTAssertEqual(parsed.rules[4].type, .final)
        XCTAssertEqual(parsed.rules[4].policy, .proxy)

        let serialized = ConfigParser.serialize(
            rules: parsed.rules,
            dnsConfig: DNSConfig(servers: parsed.dnsServers, ipv6Enabled: true)
        )
        let reparsed = ConfigParser.parse(serialized)
        XCTAssertEqual(reparsed.rules.map(\.formattedLine), parsed.rules.map(\.formattedLine))
        XCTAssertEqual(reparsed.dnsServers, ["1.1.1.1", "9.9.9.9"])
        XCTAssertEqual(reparsed.ipv6Enabled, true)
    }

    @MainActor
    func testStorePersistenceAndJSONBackup() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SkyRocketTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let storageFile = tempDir.appendingPathComponent("state.json")

        let store = SkyRocketStore(storageURL: storageFile)
        let customNode = ProxyNode(
            name: "Custom Osaka",
            protocolType: .vless,
            host: "osaka.example.net",
            port: 443,
            uuid: "11111111-2222-3333-4444-555555555555",
            tls: true
        )
        store.addNode(customNode)
        store.selectNode(customNode)
        store.setRoutingMode(.proxy)
        store.settings.localHTTPPort = 8888
        store.addRule(RoutingRule(type: .domain, value: "custom.test", policy: .reject))
        store.save()

        // Reload from disk in a brand new store instance
        let reloaded = SkyRocketStore(storageURL: storageFile)
        XCTAssertEqual(reloaded.selectedNode?.name, "Custom Osaka")
        XCTAssertEqual(reloaded.routingMode, .proxy)
        XCTAssertEqual(reloaded.settings.localHTTPPort, 8888)
        XCTAssertTrue(reloaded.rules.contains(where: { $0.value == "custom.test" && $0.policy == .reject }))

        // JSON backup export & import
        let backupJSON = try reloaded.exportJSONBackup()
        let freshStore = SkyRocketStore(storageURL: nil)
        try freshStore.importJSONBackup(backupJSON)
        XCTAssertEqual(freshStore.selectedNode?.name, "Custom Osaka")
        XCTAssertEqual(freshStore.settings.localHTTPPort, 8888)
    }

    @MainActor
    func testStoreSubscriptionAddAndRefresh() async throws {
        struct MockFetcher: SubscriptionFetching {
            let payload: String
            func fetch(urlString: String, userAgent: String) async throws -> String {
                payload
            }
        }

        let ssInfo = ProxyURIParser.encodeBase64String("aes-256-gcm:pass")
        let subPayload = ProxyURIParser.encodeBase64String(
            "ss://\(ssInfo)@sub1.example.com:8388#SubNode1\ntrojan://pw@sub2.example.com:443#SubNode2"
        )

        let store = SkyRocketStore(
            storageURL: nil,
            subscriptionFetcher: MockFetcher(payload: subPayload)
        )
        let added = try await store.addSubscription(name: "MockSub", url: "https://example.com/sub")
        XCTAssertEqual(added, 2)
        XCTAssertEqual(store.subscriptions.count, 1)
        XCTAssertEqual(store.subscriptions[0].nodeCount, 2)
        XCTAssertTrue(store.nodes.contains(where: { $0.name == "SubNode1" }))

        let refreshed = try await store.refreshSubscription(store.subscriptions[0])
        XCTAssertEqual(refreshed, 2)

        store.deleteSubscription(store.subscriptions[0])
        XCTAssertTrue(store.subscriptions.isEmpty)
        XCTAssertFalse(store.nodes.contains(where: { $0.name == "SubNode1" }))
    }
}
