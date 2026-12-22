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

    public static let sampleNodes: [ProxyNode] = [
        ProxyNode(
            name: "Tokyo Edge 01",
            protocolType: .vless,
            host: "jp-edge-01.example.net",
            port: 443,
            uuid: "8f6d2e4c-1b9a-4d3e-9a7c-2f8b5e1c4a90",
            method: "none",
            network: .ws,
            tls: true,
            sni: "jp-edge-01.example.net",
            wsPath: "/vless",
            groupName: "Default"
        ),
        ProxyNode(
            name: "Singapore Direct",
            protocolType: .ss,
            host: "sg-01.example.net",
            port: 8388,
            password: "demo-ss-password",
            method: "chacha20-ietf-poly1305",
            groupName: "Default"
        ),
        ProxyNode(
            name: "San Jose Core",
            protocolType: .trojan,
            host: "us-sjc.example.net",
            port: 443,
            password: "demo-trojan-secret",
            tls: true,
            sni: "us-sjc.example.net",
            groupName: "Default"
        ),
        ProxyNode(
            name: "Frankfurt Mesh",
            protocolType: .vmess,
            host: "de-fra.example.net",
            port: 443,
            uuid: "a4c1e9f0-3d2b-4a8e-b71f-9c6d4e2a1b05",
            method: "auto",
            alterId: 0,
            network: .ws,
            tls: true,
            sni: "de-fra.example.net",
            wsPath: "/ws",
            groupName: "Default"
        ),
        ProxyNode(
            name: "Local SOCKS5 Loopback",
            protocolType: .socks5,
            host: "127.0.0.1",
            port: 1080,
            groupName: "Default"
        )
    ]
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
