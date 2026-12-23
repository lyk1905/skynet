package app.skynet.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.util.UUID

@Serializable
enum class ProxyProtocol {
    @SerialName("ss") ss,
    @SerialName("vmess") vmess,
    @SerialName("vless") vless,
    @SerialName("trojan") trojan,
    @SerialName("socks5") socks5,
    @SerialName("http") http;

    val badgeLabel: String
        get() = when (this) {
            ss -> "SS"
            vmess -> "VMess"
            vless -> "VLESS"
            trojan -> "Trojan"
            socks5 -> "SOCKS5"
            http -> "HTTP"
        }

    val displayName: String
        get() = when (this) {
            ss -> "Shadowsocks"
            vmess -> "VMess"
            vless -> "VLESS"
            trojan -> "Trojan"
            socks5 -> "SOCKS5"
            http -> "HTTP / HTTPS"
        }

    val defaultPort: Int
        get() = when (this) {
            ss -> 8388
            vmess, vless, trojan -> 443
            socks5 -> 1080
            http -> 8080
        }
}

@Serializable
enum class TransportNetwork {
    @SerialName("tcp") tcp,
    @SerialName("ws") ws,
    @SerialName("grpc") grpc,
    @SerialName("h2") h2;

    val displayName: String
        get() = when (this) {
            tcp -> "TCP"
            ws -> "WebSocket"
            grpc -> "gRPC"
            h2 -> "HTTP/2"
        }
}

sealed class LatencyStatus {
    data object Untested : LatencyStatus()
    data object Testing : LatencyStatus()
    data class Reachable(val ms: Int) : LatencyStatus()
    data object Timeout : LatencyStatus()
    data class Failed(val message: String) : LatencyStatus()

    val latencyMs: Int? get() = (this as? Reachable)?.ms
    val displayText: String
        get() = when (this) {
            Untested -> "--"
            Testing -> "..."
            is Reachable -> "$ms ms"
            Timeout -> "Timeout"
            is Failed -> "Error"
        }
}

@Serializable
data class ProxyNode(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val protocolType: ProxyProtocol,
    val host: String,
    val port: Int,
    val username: String = "",
    val password: String = "",
    val uuid: String = "",
    val method: String = "aes-256-gcm",
    val alterId: Int = 0,
    val network: TransportNetwork = TransportNetwork.tcp,
    val tls: Boolean = false,
    val sni: String = "",
    val wsPath: String = "",
    val wsHost: String = "",
    val allowInsecure: Boolean = false,
    val flow: String = "",
    val obfs: String = "",
    val groupName: String = "Default",
    val subscriptionId: String? = null,
    val latencyMs: Int? = null,
    val lastTestedAt: String? = null,
    val createdAt: String = java.time.Instant.now().toString()
) {
    val addressDisplay: String get() = "$host:$port"

    val isLegacyExample: Boolean
        get() {
            if (subscriptionId != null) return false
            return when (Triple(name, host, port)) {
                Triple("Tokyo Edge 01", "jp-edge-01.example.net", 443),
                Triple("Singapore Direct", "sg-01.example.net", 8388),
                Triple("San Jose Core", "us-sjc.example.net", 443),
                Triple("Frankfurt Mesh", "de-fra.example.net", 443),
                Triple("Local SOCKS5 Loopback", "127.0.0.1", 1080) -> true
                else -> false
            }
        }
}

@Serializable
data class Subscription(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val url: String,
    val lastUpdated: String? = null,
    val nodeCount: Int = 0,
    val autoUpdate: Boolean = true
)

@Serializable
enum class RoutingMode {
    @SerialName("Config") Config,
    @SerialName("Proxy") Proxy,
    @SerialName("Direct") Direct,
    @SerialName("Scene") Scene
}

@Serializable
enum class ScenePreset {
    @SerialName("Auto (Config)") AutoRule,
    @SerialName("Home Wi-Fi (Direct)") HomeWiFi,
    @SerialName("Public Wi-Fi (Proxy)") PublicWiFi,
    @SerialName("Cellular (Config)") Cellular;

    val effectiveMode: RoutingMode
        get() = when (this) {
            AutoRule, Cellular -> RoutingMode.Config
            HomeWiFi -> RoutingMode.Direct
            PublicWiFi -> RoutingMode.Proxy
        }
}

@Serializable
enum class RuleType {
    @SerialName("DOMAIN") Domain,
    @SerialName("DOMAIN-SUFFIX") DomainSuffix,
    @SerialName("DOMAIN-KEYWORD") DomainKeyword,
    @SerialName("IP-CIDR") IpCidr,
    @SerialName("IP-CIDR6") IpCidr6,
    @SerialName("GEOIP") GeoIP,
    @SerialName("FINAL") Final;

    val raw: String
        get() = when (this) {
            Domain -> "DOMAIN"
            DomainSuffix -> "DOMAIN-SUFFIX"
            DomainKeyword -> "DOMAIN-KEYWORD"
            IpCidr -> "IP-CIDR"
            IpCidr6 -> "IP-CIDR6"
            GeoIP -> "GEOIP"
            Final -> "FINAL"
        }

    val requiresValue: Boolean get() = this != Final

    companion object {
        fun parse(raw: String): RuleType? {
            val normalized = raw.trim().uppercase()
            if (normalized == "MATCH") return Final
            return entries.firstOrNull { it.raw == normalized }
        }
    }
}

@Serializable
enum class RulePolicy {
    @SerialName("PROXY") Proxy,
    @SerialName("DIRECT") Direct,
    @SerialName("REJECT") Reject;

    val raw: String get() = name

    companion object {
        fun parse(raw: String): RulePolicy? = when (raw.trim().uppercase()) {
            "PROXY" -> Proxy
            "DIRECT" -> Direct
            "REJECT", "REJECT-TINYGIF", "REJECT-DROP" -> Reject
            else -> null
        }
    }
}

@Serializable
data class RoutingRule(
    val id: String = UUID.randomUUID().toString(),
    val type: RuleType,
    val value: String = "",
    val policy: RulePolicy,
    val isEnabled: Boolean = true,
    val noResolve: Boolean = false,
    val comment: String = ""
) {
    val formattedLine: String
        get() {
            if (type == RuleType.Final) return "FINAL,${policy.raw}"
            val parts = mutableListOf(type.raw, value, policy.raw)
            if (noResolve && (type == RuleType.IpCidr || type == RuleType.IpCidr6 || type == RuleType.GeoIP)) {
                parts += "no-resolve"
            }
            return parts.joinToString(",")
        }
}

data class RuleMatchResult(
    val target: String,
    val policy: RulePolicy,
    val matchedRule: RoutingRule?,
    val reason: String,
    val evaluationMicros: Int
) {
    val ruleSummary: String get() = matchedRule?.formattedLine ?: reason
}

@Serializable
enum class ConnectionState {
    @SerialName("Disconnected") Disconnected,
    @SerialName("Connecting") Connecting,
    @SerialName("Connected") Connected,
    @SerialName("Disconnecting") Disconnecting,
    @SerialName("Failed") Failed;

    val label: String
        get() = when (this) {
            Disconnected -> "Disconnected"
            Connecting -> "Connecting"
            Connected -> "Connected"
            Disconnecting -> "Disconnecting"
            Failed -> "Failed"
        }

    val isActive: Boolean get() = this == Connected || this == Connecting
}

data class TrafficStats(
    val uploadBytesPerSec: Long = 0,
    val downloadBytesPerSec: Long = 0,
    val totalUploadBytes: Long = 0,
    val totalDownloadBytes: Long = 0,
    val activeConnections: Int = 0,
    val totalRequests: Int = 0,
    val rejectedRequests: Int = 0
)

@Serializable
data class ConnectionLogEntry(
    @SerialName("ID") val id: Int,
    @SerialName("Transport") val transport: String,
    @SerialName("Port") val port: Int,
    @SerialName("Started") val started: Long,
    @SerialName("Up") val up: Long,
    @SerialName("Down") val down: Long
)

@Serializable
data class ForwardingSnapshot(
    @SerialName("Up") val up: Long = 0,
    @SerialName("Down") val down: Long = 0,
    @SerialName("Active") val active: Int = 0,
    @SerialName("Total") val total: Int = 0,
    @SerialName("Blocked") val blocked: Int = 0,
    @SerialName("Recent") val recent: List<ConnectionLogEntry> = emptyList()
)

@Serializable
data class DNSConfig(
    val servers: List<String> = listOf("1.1.1.1", "8.8.8.8"),
    val dohEnabled: Boolean = true,
    val dohURL: String = "https://cloudflare-dns.com/dns-query",
    val fallbackServers: List<String> = listOf("223.5.5.5", "9.9.9.9"),
    val ipv6Enabled: Boolean = false
)

@Serializable
enum class LatencyTestMethod {
    @SerialName("TCP") TCP,
    @SerialName("HTTP") HTTP
}

@Serializable
data class AppSettings(
    val onDemandEnabled: Boolean = false,
    val autoConnect: Boolean = false,
    val localHTTPPort: Int = 8080,
    val localSOCKS5Port: Int = 1080,
    val latencyTestMethod: LatencyTestMethod = LatencyTestMethod.TCP,
    val latencyTestURL: String = "https://www.gstatic.com/generate_204",
    val latencyTimeoutSeconds: Double = 3.0,
    val userAgent: String = "skynet/1.0",
    val dnsConfig: DNSConfig = DNSConfig(),
    val activeScene: ScenePreset = ScenePreset.AutoRule
)

@Serializable
data class SkynetSnapshot(
    val version: Int = 2,
    val nodes: List<ProxyNode>,
    val subscriptions: List<Subscription>,
    val selectedNodeId: String?,
    val routingMode: RoutingMode,
    val rules: List<RoutingRule>,
    val settings: AppSettings
)

object ByteFormatter {
    fun formatBytes(bytes: Long): String {
        val value = maxOf(0, bytes).toDouble()
        return when {
            value < 1024 -> "${value.toInt()} B"
            value < 1024 * 1024 -> String.format("%.1f KB", value / 1024)
            value < 1024 * 1024 * 1024 -> String.format("%.2f MB", value / (1024 * 1024))
            else -> String.format("%.2f GB", value / (1024 * 1024 * 1024))
        }
    }

    fun formatRate(bytesPerSec: Long) = "${formatBytes(bytesPerSec)}/s"

    fun formatDuration(seconds: Long): String {
        val total = maxOf(0, seconds)
        val h = total / 3600
        val m = (total % 3600) / 60
        val s = total % 60
        return String.format("%02d:%02d:%02d", h, m, s)
    }
}

enum class TunnelFailure(val message: String) {
    Permission("VPN permission was not granted."),
    Unsupported("Invalid or unsupported proxy. Check credentials, TLS, cipher and transport."),
    Unavailable("Proxy or DNS over HTTPS check failed. Check the node and resolver."),
    Startup("VPN failed to start. Check VpnService permission, the node and DNS."),
    Timeout("Timed out waiting for the system VPN."),
    Interrupted("VPN stopped unexpectedly."),
    PacketIO("The tunnel could not deliver return packets."),
    Engine("The forwarding engine is unavailable.");
}

data class TunnelConfigurationPayload(
    val id: String = UUID.randomUUID().toString(),
    val node: ProxyNode,
    val dnsConfig: DNSConfig
)
