import Foundation

public enum ProxyProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case ss = "ss"
    case vmess = "vmess"
    case vless = "vless"
    case trojan = "trojan"
    case socks5 = "socks5"
    case http = "http"

    public var id: String { rawValue }

    public var badgeLabel: String {
        switch self {
        case .ss: return "SS"
        case .vmess: return "VMess"
        case .vless: return "VLESS"
        case .trojan: return "Trojan"
        case .socks5: return "SOCKS5"
        case .http: return "HTTP"
        }
    }

    public var displayName: String {
        switch self {
        case .ss: return "Shadowsocks"
        case .vmess: return "VMess"
        case .vless: return "VLESS"
        case .trojan: return "Trojan"
        case .socks5: return "SOCKS5"
        case .http: return "HTTP / HTTPS"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .ss: return 8388
        case .vmess: return 443
        case .vless: return 443
        case .trojan: return 443
        case .socks5: return 1080
        case .http: return 8080
        }
    }
}

public enum TransportNetwork: String, Codable, CaseIterable, Identifiable, Sendable {
    case tcp = "tcp"
    case ws = "ws"
    case grpc = "grpc"
    case h2 = "h2"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tcp: return "TCP"
        case .ws: return "WebSocket"
        case .grpc: return "gRPC"
        case .h2: return "HTTP/2"
        }
    }
}

public enum LatencyStatus: Codable, Equatable, Sendable {
    case untested
    case testing
    case reachable(ms: Int)
    case timeout
    case failed(String)

    public var latencyMs: Int? {
        if case let .reachable(ms) = self { return ms }
        return nil
    }

    public var displayText: String {
        switch self {
        case .untested: return "--"
        case .testing: return "..."
        case let .reachable(ms): return "\(ms) ms"
        case .timeout: return "Timeout"
        case .failed: return "Error"
        }
    }
}

public struct ProxyNode: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var protocolType: ProxyProtocol
    public var host: String
    public var port: Int
    public var username: String
    public var password: String
    public var uuid: String
    public var method: String
    public var alterId: Int
    public var network: TransportNetwork
    public var tls: Bool
    public var sni: String
    public var wsPath: String
    public var wsHost: String
    public var allowInsecure: Bool
    public var flow: String
    public var obfs: String
    public var groupName: String
    public var subscriptionId: UUID?
    public var latencyMs: Int?
    public var lastTestedAt: Date?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        protocolType: ProxyProtocol,
        host: String,
        port: Int,
        username: String = "",
        password: String = "",
        uuid: String = "",
        method: String = "aes-256-gcm",
        alterId: Int = 0,
        network: TransportNetwork = .tcp,
        tls: Bool = false,
        sni: String = "",
        wsPath: String = "",
        wsHost: String = "",
        allowInsecure: Bool = false,
        flow: String = "",
        obfs: String = "",
        groupName: String = "Default",
        subscriptionId: UUID? = nil,
        latencyMs: Int? = nil,
        lastTestedAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.protocolType = protocolType
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.uuid = uuid
        self.method = method
        self.alterId = alterId
        self.network = network
        self.tls = tls
        self.sni = sni
        self.wsPath = wsPath
        self.wsHost = wsHost
        self.allowInsecure = allowInsecure
        self.flow = flow
        self.obfs = obfs
        self.groupName = groupName
        self.subscriptionId = subscriptionId
        self.latencyMs = latencyMs
        self.lastTestedAt = lastTestedAt
        self.createdAt = createdAt
    }

    public var addressDisplay: String {
        "\(host):\(port)"
    }

    // Remove only the original examples when upgrading v1 snapshots.
    var isLegacyExample: Bool {
        guard subscriptionId == nil else { return false }
        switch (name, host, port) {
        case ("Tokyo Edge 01", "jp-edge-01.example.net", 443),
             ("Singapore Direct", "sg-01.example.net", 8388),
             ("San Jose Core", "us-sjc.example.net", 443),
             ("Frankfurt Mesh", "de-fra.example.net", 443),
             ("Local SOCKS5 Loopback", "127.0.0.1", 1080):
            return true
        default: return false
        }
    }
}

public struct Subscription: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var url: String
    public var lastUpdated: Date?
    public var nodeCount: Int
    public var autoUpdate: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        url: String,
        lastUpdated: Date? = nil,
        nodeCount: Int = 0,
        autoUpdate: Bool = true
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.lastUpdated = lastUpdated
        self.nodeCount = nodeCount
        self.autoUpdate = autoUpdate
    }
}
