import Foundation
import Network

public protocol LatencyTesting: Sendable {
    func test(
        node: ProxyNode,
        method: LatencyTestMethod,
        testURL: String,
        timeout: TimeInterval
    ) async -> LatencyStatus
}

public final class NetworkLatencyTester: LatencyTesting, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.skyrocket.latency", qos: .userInitiated, attributes: .concurrent)

    public init() {}

    public func test(
        node: ProxyNode,
        method: LatencyTestMethod,
        testURL: String,
        timeout: TimeInterval = 3.0
    ) async -> LatencyStatus {
        let clampedTimeout = max(0.2, min(timeout, 15.0))
        switch method {
        case .tcp:
            return await testTCPHandshake(host: node.host, port: node.port, timeout: clampedTimeout)
        case .http:
            return .failed("Only TCP reachability is supported")
        }
    }

    public func testTCPHandshake(host: String, port: Int, timeout: TimeInterval) async -> LatencyStatus {
        guard !host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0, port <= 65535 else {
            return .failed("Invalid host or port")
        }

        let startTime = CFAbsoluteTimeGetCurrent()
        let nwHost = NWEndpoint.Host(host)
        let parameters = NWParameters.tcp
        let connection = NWConnection(host: nwHost, port: nwPort, using: parameters)

        return await withCheckedContinuation { continuation in
            let gate = OnceContinuationGate(continuation: continuation)

            let timeoutWork = DispatchWorkItem {
                connection.stateUpdateHandler = nil
                connection.cancel()
                gate.resume(with: .timeout)
            }
            queue.asyncAfter(deadline: .now() + timeout, execute: timeoutWork)

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - startTime) * 1000))
                    timeoutWork.cancel()
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    gate.resume(with: .reachable(ms: elapsedMs))

                case let .failed(error):
                    timeoutWork.cancel()
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    gate.resume(with: .failed(error.localizedDescription))

                case let .waiting(error):
                    // On immediate refusal / unreachable host, fail cleanly rather than hanging until timeout
                    if case .posix(let code) = error,
                       code == .ECONNREFUSED || code == .ENETUNREACH || code == .EHOSTUNREACH {
                        timeoutWork.cancel()
                        connection.stateUpdateHandler = nil
                        connection.cancel()
                        gate.resume(with: .failed(error.localizedDescription))
                    }

                case .cancelled:
                    timeoutWork.cancel()
                    gate.resume(with: .timeout)

                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

}

private final class OnceContinuationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<LatencyStatus, Never>?

    init(continuation: CheckedContinuation<LatencyStatus, Never>) {
        self.continuation = continuation
    }

    func resume(with value: LatencyStatus) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }
}
