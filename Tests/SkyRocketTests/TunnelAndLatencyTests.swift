import XCTest
import Network
@testable import SkyRocketCore

final class TunnelAndLatencyTests: XCTestCase {
    @MainActor
    private final class MockTunnelController: TunnelControlling {
        var state: ConnectionState = .disconnected
        var connectedDate: Date? = Date()
        var failure: TunnelFailure?
        var data: Data?
        func restore() async throws {}
        func start(configuration: TunnelConfigurationPayload) async throws {}
        func stop() async { state = .disconnected }
        func snapshot(_ completion: @escaping @MainActor (Data?) -> Void) { completion(data) }
    }

    private struct MockLatencyTester: LatencyTesting {
        let fixedStatus: LatencyStatus
        func test(
            node: ProxyNode,
            method: LatencyTestMethod,
            testURL: String,
            timeout: TimeInterval
        ) async -> LatencyStatus {
            fixedStatus
        }
    }

    @MainActor
    func testStartReturnIsNotConnectionAndOnlyProviderDataIsDisplayed() async {
        let mockTunnel = MockTunnelController()
        let store = SkyRocketStore(storageURL: nil, tunnelController: mockTunnel)
        store.addNode(ProxyNode(name: "Local", protocolType: .socks5, host: "127.0.0.1", port: 1080))
        await store.connect()
        XCTAssertEqual(store.connectionState, .failed)
        mockTunnel.state = .connected
        await store.connect()
        XCTAssertEqual(store.connectionState, .connected)
        XCTAssertEqual(store.connectedSince, mockTunnel.connectedDate)
        _ = store.evaluateRule(for: "example.org")
        XCTAssertEqual(store.trafficStats, TrafficStats())
        XCTAssertTrue(store.connectionLogs.isEmpty)
        mockTunnel.data = Data("""
        {"Active":0,"Total":1,"Blocked":0,"Up":42,"Down":200,
        "Recent":[{"ID":1,"Transport":"TCP","Port":443,"Started":123,"Up":42,"Down":200}]}
        """.utf8)
        store.refreshTunnel()
        XCTAssertEqual(store.connectionLogs.first?.down, 200)
        store.clearLogs()
        store.refreshTunnel()
        XCTAssertTrue(store.connectionLogs.isEmpty)
        XCTAssertEqual(store.trafficStats.totalUploadBytes, 42)
        XCTAssertEqual(store.trafficStats.totalRequests, 1)
        XCTAssertEqual(store.trafficStats.downloadBytesPerSec, 0)
        mockTunnel.state = .disconnected
        mockTunnel.failure = .unavailable
        store.refreshTunnel()
        XCTAssertEqual(store.connectionState, .failed)
        XCTAssertEqual(store.lastErrorMessage, TunnelFailure.unavailable.localizedDescription)
        mockTunnel.failure = nil
        mockTunnel.state = .connected
        store.refreshTunnel()
        await store.disconnect()
        XCTAssertEqual(store.connectionState, .disconnected)
        XCTAssertNil(store.connectedSince)
    }

    func testUnsupportedConfigurationsCannotBecomePlainTCP() throws {
        let prefix = "vless://c2706412-9d30-4122-a519-633bd9ea121c@127.0.0.1:443?"
        XCTAssertThrowsError(try ProxyURIParser.parse(prefix + "security=reality"))
        XCTAssertThrowsError(try ProxyURIParser.parse(prefix + "security=tls&type=xhttp"))
        let node = try ProxyURIParser.parse(prefix + "security=tls&flow=xtls-rprx-vision")
        XCTAssertThrowsError(try PacketEngine(configuration: .init(node: node, dnsConfig: DNSConfig())))
    }

    @MainActor
    func testMigrationRemovesOldExamplesButKeepsCustomNodes() throws {
        let store = SkyRocketStore(storageURL: nil)
        let old = ProxyNode(name: "Local SOCKS5 Loopback", protocolType: .socks5, host: "127.0.0.1", port: 1080)
        let custom = ProxyNode(name: "Local", protocolType: .socks5, host: "127.0.0.1", port: 1080)
        var backup = store.makeSnapshot()
        backup.version = 1
        backup.nodes = [old, custom]
        backup.selectedNodeId = old.id
        try store.importJSONBackup(ConfigParser.exportJSON(snapshot: backup))
        XCTAssertEqual(store.nodes.map(\.id), [custom.id])
        XCTAssertEqual(store.selectedNodeId, custom.id)
    }

    @MainActor
    func testConnectFailsGracefullyWithoutNodes() async {
        let mockTunnel = MockTunnelController()
        let store = SkyRocketStore(storageURL: nil, tunnelController: mockTunnel)
        XCTAssertTrue(store.nodes.isEmpty)
        XCTAssertNil(store.selectedNodeId)

        await store.connect()
        XCTAssertEqual(store.connectionState, .failed)
        XCTAssertNotNil(store.lastErrorMessage)
    }

    @MainActor
    func testConcurrentBatchLatencyTestingUpdatesStore() async {
        let store = SkyRocketStore(
            storageURL: nil,
            latencyTester: MockLatencyTester(fixedStatus: .reachable(ms: 42))
        )

        store.addNode(ProxyNode(name: "Local", protocolType: .socks5, host: "127.0.0.1", port: 1080))
        await store.testAllLatency()
        XCTAssertFalse(store.isTestingAllLatency)
        for node in store.nodes {
            XCTAssertEqual(store.latencyStatuses[node.id], .reachable(ms: 42))
            XCTAssertEqual(node.latencyMs, 42)
        }
    }

    func testRealTCPHandshakeLatencyAgainstLoopbackListener() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let queue = DispatchQueue(label: "com.skyrocket.test.listener")
        let readyExpectation = expectation(description: "NWListener ready")

        listener.stateUpdateHandler = { state in
            if case .ready = state {
                readyExpectation.fulfill()
            }
        }
        listener.newConnectionHandler = { conn in
            conn.start(queue: queue)
            conn.cancel()
        }
        listener.start(queue: queue)
        defer { listener.cancel() }

        await fulfillment(of: [readyExpectation], timeout: 3.0)
        guard let port = listener.port?.rawValue else {
            XCTFail("Expected bound ephemeral port")
            return
        }

        let tester = NetworkLatencyTester()
        let node = ProxyNode(name: "Loopback", protocolType: .socks5, host: "127.0.0.1", port: Int(port))
        let result = await tester.test(node: node, method: .tcp, testURL: "", timeout: 2.0)

        if case let .reachable(ms) = result {
            XCTAssertGreaterThanOrEqual(ms, 1)
            XCTAssertLessThan(ms, 2000)
        } else {
            XCTFail("Expected reachable TCP latency, got \(result)")
        }

        // Invalid port returns failed cleanly
        let invalidNode = ProxyNode(name: "Invalid", protocolType: .socks5, host: "", port: 0)
        let invalidResult = await tester.test(node: invalidNode, method: .tcp, testURL: "", timeout: 1.0)
        if case .failed = invalidResult {
            // expected
        } else {
            XCTFail("Expected failed status for invalid node, got \(invalidResult)")
        }
    }
}
