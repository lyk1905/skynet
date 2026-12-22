import Foundation

public enum ConnectionState: String, Codable, Equatable, Sendable {
    case disconnected = "Disconnected"
    case connecting = "Connecting"
    case connected = "Connected"
    case disconnecting = "Disconnecting"
    case failed = "Failed"

    public var isActive: Bool {
        self == .connected || self == .connecting
    }
}

public enum TunnelEngineMode: String, Codable, Equatable, Sendable {
    case systemPacketTunnel = "System NE"
    case localSimulated = "Local Engine"
}

public struct TrafficStats: Codable, Equatable, Sendable {
    public var uploadBytesPerSec: Int64
    public var downloadBytesPerSec: Int64
    public var totalUploadBytes: Int64
    public var totalDownloadBytes: Int64
    public var activeConnections: Int
    public var totalRequests: Int
    public var rejectedRequests: Int

    public init(
        uploadBytesPerSec: Int64 = 0,
        downloadBytesPerSec: Int64 = 0,
        totalUploadBytes: Int64 = 0,
        totalDownloadBytes: Int64 = 0,
        activeConnections: Int = 0,
        totalRequests: Int = 0,
        rejectedRequests: Int = 0
    ) {
        self.uploadBytesPerSec = uploadBytesPerSec
        self.downloadBytesPerSec = downloadBytesPerSec
        self.totalUploadBytes = totalUploadBytes
        self.totalDownloadBytes = totalDownloadBytes
        self.activeConnections = activeConnections
        self.totalRequests = totalRequests
        self.rejectedRequests = rejectedRequests
    }
}

public struct ConnectionLogEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var timestamp: Date
    public var targetHost: String
    public var targetPort: Int
    public var protocolName: String
    public var matchedRule: String
    public var policy: RulePolicy
    public var nodeName: String
    public var latencyMs: Int
    public var bytesUp: Int64
    public var bytesDown: Int64

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        targetHost: String,
        targetPort: Int = 443,
        protocolName: String = "TCP",
        matchedRule: String,
        policy: RulePolicy,
        nodeName: String,
        latencyMs: Int,
        bytesUp: Int64,
        bytesDown: Int64
    ) {
        self.id = id
        self.timestamp = timestamp
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.protocolName = protocolName
        self.matchedRule = matchedRule
        self.policy = policy
        self.nodeName = nodeName
        self.latencyMs = latencyMs
        self.bytesUp = bytesUp
        self.bytesDown = bytesDown
    }

    public var totalBytes: Int64 {
        bytesUp + bytesDown
    }
}

public struct DNSConfig: Codable, Equatable, Sendable {
    public var servers: [String]
    public var dohEnabled: Bool
    public var dohURL: String
    public var fallbackServers: [String]
    public var ipv6Enabled: Bool

    public init(
        servers: [String] = ["1.1.1.1", "8.8.8.8"],
        dohEnabled: Bool = true,
        dohURL: String = "https://cloudflare-dns.com/dns-query",
        fallbackServers: [String] = ["223.5.5.5", "9.9.9.9"],
        ipv6Enabled: Bool = false
    ) {
        self.servers = servers
        self.dohEnabled = dohEnabled
        self.dohURL = dohURL
        self.fallbackServers = fallbackServers
        self.ipv6Enabled = ipv6Enabled
    }
}

public enum LatencyTestMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case tcp = "TCP"
    case http = "HTTP"

    public var id: String { rawValue }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var onDemandEnabled: Bool
    public var autoConnect: Bool
    public var localHTTPPort: Int
    public var localSOCKS5Port: Int
    public var latencyTestMethod: LatencyTestMethod
    public var latencyTestURL: String
    public var latencyTimeoutSeconds: Double
    public var userAgent: String
    public var dnsConfig: DNSConfig
    public var activeScene: ScenePreset

    public init(
        onDemandEnabled: Bool = false,
        autoConnect: Bool = false,
        localHTTPPort: Int = 8080,
        localSOCKS5Port: Int = 1080,
        latencyTestMethod: LatencyTestMethod = .tcp,
        latencyTestURL: String = "https://www.gstatic.com/generate_204",
        latencyTimeoutSeconds: Double = 3.0,
        userAgent: String = "skynet/1.0",
        dnsConfig: DNSConfig = DNSConfig(),
        activeScene: ScenePreset = .autoRule
    ) {
        self.onDemandEnabled = onDemandEnabled
        self.autoConnect = autoConnect
        self.localHTTPPort = localHTTPPort
        self.localSOCKS5Port = localSOCKS5Port
        self.latencyTestMethod = latencyTestMethod
        self.latencyTestURL = latencyTestURL
        self.latencyTimeoutSeconds = latencyTimeoutSeconds
        self.userAgent = userAgent
        self.dnsConfig = dnsConfig
        self.activeScene = activeScene
    }
}

public struct SkyRocketSnapshot: Codable, Equatable, Sendable {
    public var version: Int
    public var nodes: [ProxyNode]
    public var subscriptions: [Subscription]
    public var selectedNodeId: UUID?
    public var routingMode: RoutingMode
    public var rules: [RoutingRule]
    public var settings: AppSettings

    public init(
        version: Int = 1,
        nodes: [ProxyNode],
        subscriptions: [Subscription],
        selectedNodeId: UUID?,
        routingMode: RoutingMode,
        rules: [RoutingRule],
        settings: AppSettings
    ) {
        self.version = version
        self.nodes = nodes
        self.subscriptions = subscriptions
        self.selectedNodeId = selectedNodeId
        self.routingMode = routingMode
        self.rules = rules
        self.settings = settings
    }
}

public enum ByteFormatter {
    public static func formatBytes(_ bytes: Int64) -> String {
        let value = Double(max(0, bytes))
        if value < 1024 {
            return "\(Int(value)) B"
        } else if value < 1024 * 1024 {
            return String(format: "%.1f KB", value / 1024)
        } else if value < 1024 * 1024 * 1024 {
            return String(format: "%.2f MB", value / (1024 * 1024))
        } else {
            return String(format: "%.2f GB", value / (1024 * 1024 * 1024))
        }
    }

    public static func formatRate(_ bytesPerSec: Int64) -> String {
        "\(formatBytes(bytesPerSec))/s"
    }

    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
