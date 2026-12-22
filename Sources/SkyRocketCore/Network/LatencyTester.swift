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
            // First verify TCP reachability to the proxy node itself, or fall back to direct HTTP test if loopback/http
            let targetURLString: String
            if node.protocolType == .http {
                let scheme = node.tls ? "https" : "http"
                targetURLString = "\(scheme)://\(node.host):\(node.port)"
            } else {
                targetURLString = testURL.isEmpty ? "https://www.gstatic.com/generate_204" : testURL
            }
            return await testHTTPHead(urlString: targetURLString, timeout: clampedTimeout)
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

    public func testHTTPHead(urlString: String, timeout: TimeInterval) async -> LatencyStatus {
        guard let url = URL(string: urlString) else {
            return .failed("Invalid URL")
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "HEAD"

        let start = CFAbsoluteTimeGetCurrent()
        do {
            _ = try await session.data(for: request)
            let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            return .reachable(ms: elapsedMs)
        } catch let urlError as URLError where urlError.code == .timedOut {
            return .timeout
        } catch {
            return .failed(error.localizedDescription)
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
