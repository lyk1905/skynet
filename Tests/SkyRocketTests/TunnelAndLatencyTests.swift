import XCTest
import Network
@testable import SkyRocketCore

final class TunnelAndLatencyTests: XCTestCase {
    private actor MockTunnelController: TunnelControlling {
        var startCount = 0
        var stopCount = 0
        var updateCount = 0
        var lastPayload: TunnelConfigurationPayload?
        var shouldFailStart = false

        func start(configuration: TunnelConfigurationPayload) async throws -> TunnelEngineMode {
            startCount += 1
            lastPayload = configuration
            if shouldFailStart {
                throw ProxyURIError.invalidFormat("Simulated start failure")
            }
            return .localSimulated
        }

        func stop() async {
            stopCount += 1
        }

        func updateConfiguration(_ configuration: TunnelConfigurationPayload) async {
            updateCount += 1
            lastPayload = configuration
        }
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
    func testConnectionStateTransitionsAndLiveUpdates() async {
        let mockTunnel = MockTunnelController()
        let store = SkyRocketStore(
            storageURL: nil,
            tunnelController: mockTunnel,
            telemetryIntervalNanos: 50_000_000
        )

        XCTAssertEqual(store.connectionState, .disconnected)

        await store.connect()
        XCTAssertEqual(store.connectionState, .connected)
        XCTAssertEqual(store.engineMode, .localSimulated)
        XCTAssertNotNil(store.connectedSince)
        let starts = await mockTunnel.startCount
        XCTAssertEqual(starts, 1)

        // Switching routing mode while connected pushes a live configuration update
        store.setRoutingMode(.direct)
        try? await Task.sleep(nanoseconds: 80_000_000)
        let updates = await mockTunnel.updateCount
        XCTAssertGreaterThanOrEqual(updates, 1)

        // Record evaluated connection log
        let log = store.recordEvaluatedConnection(host: "api.github.com")
        XCTAssertEqual(log.policy, .direct)
        XCTAssertEqual(store.connectionLogs.first?.targetHost, "api.github.com")

        // Disconnect transitions cleanly back to disconnected
        await store.disconnect()
        XCTAssertEqual(store.connectionState, .disconnected)
        XCTAssertNil(store.connectedSince)
        let stops = await mockTunnel.stopCount
        XCTAssertEqual(stops, 1)
    }

    @MainActor
    func testConnectFailsGracefullyWithoutNodes() async {
        let mockTunnel = MockTunnelController()
        let store = SkyRocketStore(storageURL: nil, tunnelController: mockTunnel)
        store.nodes.removeAll()
        store.selectedNodeId = nil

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
