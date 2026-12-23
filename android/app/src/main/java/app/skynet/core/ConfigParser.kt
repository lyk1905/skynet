package app.skynet.core

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

data class ParsedConfig(
    val generalSettings: Map<String, String> = emptyMap(),
    val rules: List<RoutingRule> = emptyList(),
    val dnsServers: List<String> = emptyList(),
    val ipv6Enabled: Boolean? = null
)

object ConfigParser {
    val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        prettyPrint = true
    }

    val defaultRules: List<RoutingRule> = listOf(
        RoutingRule(type = RuleType.DomainSuffix, value = "doubleclick.net", policy = RulePolicy.Reject, comment = "Ad network"),
        RoutingRule(type = RuleType.DomainSuffix, value = "googlesyndication.com", policy = RulePolicy.Reject, comment = "Ad network"),
        RoutingRule(type = RuleType.DomainKeyword, value = "adservice", policy = RulePolicy.Reject, comment = "Ad tracker"),
        RoutingRule(type = RuleType.Domain, value = "localhost", policy = RulePolicy.Direct, comment = "Loopback"),
        RoutingRule(type = RuleType.DomainSuffix, value = "local", policy = RulePolicy.Direct, comment = "mDNS"),
        RoutingRule(type = RuleType.IpCidr, value = "127.0.0.0/8", policy = RulePolicy.Direct, noResolve = true, comment = "Loopback"),
        RoutingRule(type = RuleType.IpCidr, value = "10.0.0.0/8", policy = RulePolicy.Direct, noResolve = true, comment = "RFC1918"),
        RoutingRule(type = RuleType.IpCidr, value = "172.16.0.0/12", policy = RulePolicy.Direct, noResolve = true, comment = "RFC1918"),
        RoutingRule(type = RuleType.IpCidr, value = "192.168.0.0/16", policy = RulePolicy.Direct, noResolve = true, comment = "LAN"),
        RoutingRule(type = RuleType.IpCidr6, value = "fc00::/7", policy = RulePolicy.Direct, noResolve = true, comment = "IPv6 ULA"),
        RoutingRule(type = RuleType.GeoIP, value = "LAN", policy = RulePolicy.Direct, noResolve = true, comment = "Private LAN"),
        RoutingRule(type = RuleType.DomainSuffix, value = "cn", policy = RulePolicy.Direct, comment = "CN TLD"),
        RoutingRule(type = RuleType.DomainSuffix, value = "baidu.com", policy = RulePolicy.Direct, comment = "Direct CN"),
        RoutingRule(type = RuleType.DomainSuffix, value = "qq.com", policy = RulePolicy.Direct, comment = "Direct CN"),
        RoutingRule(type = RuleType.DomainSuffix, value = "apple.com", policy = RulePolicy.Direct, comment = "Apple CDN"),
        RoutingRule(type = RuleType.GeoIP, value = "CN", policy = RulePolicy.Direct, noResolve = true, comment = "China GeoIP"),
        RoutingRule(type = RuleType.DomainSuffix, value = "github.com", policy = RulePolicy.Proxy, comment = "Developer"),
        RoutingRule(type = RuleType.DomainSuffix, value = "githubusercontent.com", policy = RulePolicy.Proxy, comment = "Developer"),
        RoutingRule(type = RuleType.DomainSuffix, value = "google.com", policy = RulePolicy.Proxy, comment = "Global"),
        RoutingRule(type = RuleType.DomainSuffix, value = "openai.com", policy = RulePolicy.Proxy, comment = "AI"),
        RoutingRule(type = RuleType.DomainSuffix, value = "anthropic.com", policy = RulePolicy.Proxy, comment = "AI"),
        RoutingRule(type = RuleType.DomainKeyword, value = "telegram", policy = RulePolicy.Proxy, comment = "Messaging"),
        RoutingRule(type = RuleType.Final, value = "", policy = RulePolicy.Proxy, comment = "Default fallback")
    )

    fun parse(rawConfig: String): ParsedConfig {
        var currentSection = ""
        val general = mutableMapOf<String, String>()
        val rules = mutableListOf<RoutingRule>()
        var dnsServers = emptyList<String>()
        var ipv6Enabled: Boolean? = null
        for (rawLine in rawConfig.lines()) {
            val line = rawLine.trim()
            if (line.isEmpty() || line.startsWith("#") || line.startsWith(";") || line.startsWith("//")) continue
            if (line.startsWith("[") && line.endsWith("]")) {
                currentSection = line.drop(1).dropLast(1).trim().lowercase()
                continue
            }
            when (currentSection) {
                "general" -> {
                    val eq = line.indexOf('=')
                    if (eq >= 0) {
                        val key = line.substring(0, eq).trim().lowercase()
                        val value = line.substring(eq + 1).trim()
                        general[key] = value
                        if (key == "dns-server") {
                            dnsServers = value.split(",").map { it.trim() }
                                .filter { it.isNotEmpty() && !it.equals("system", true) }
                        } else if (key == "ipv6") {
                            ipv6Enabled = value.equals("true", true)
                        }
                    }
                }
                "rule", "" -> parseRuleLine(line)?.let { rules += it }
            }
        }
        return ParsedConfig(general, rules, dnsServers, ipv6Enabled)
    }

    fun parseRuleLine(rawLine: String): RoutingRule? {
        val hash = rawLine.indexOf('#')
        val stripped = if (hash >= 0) rawLine.substring(0, hash).trim() else rawLine.trim()
        val comment = if (hash >= 0) rawLine.substring(hash + 1).trim() else ""
        val parts = stripped.split(",").map { it.trim() }
        if (parts.size < 2) return null
        val type = RuleType.parse(parts[0]) ?: return null
        if (type == RuleType.Final) {
            val policy = RulePolicy.parse(parts[1]) ?: return null
            return RoutingRule(type = RuleType.Final, policy = policy, comment = comment)
        }
        if (parts.size < 3) return null
        val policy = RulePolicy.parse(parts[2]) ?: return null
        val noResolve = parts.drop(3).any { it.equals("no-resolve", true) }
        return RoutingRule(type = type, value = parts[1], policy = policy, noResolve = noResolve, comment = comment)
    }

    fun serialize(rules: List<RoutingRule>, dnsConfig: DNSConfig): String {
        val lines = mutableListOf(
            "# skynet Shadowrocket-Compatible Configuration",
            "[General]",
            "bypass-system = true",
            "skip-proxy = 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, localhost, *.local",
            "dns-server = ${if (dnsConfig.servers.isEmpty()) "system" else dnsConfig.servers.joinToString(", ")}",
            "ipv6 = ${if (dnsConfig.ipv6Enabled) "true" else "false"}"
        )
        if (dnsConfig.dohEnabled && dnsConfig.dohURL.isNotEmpty()) {
            lines += "doh-server = ${dnsConfig.dohURL}"
        }
        lines += ""
        lines += "[Rule]"
        for (rule in rules) {
            val prefix = if (rule.isEnabled) "" else "# "
            val suffix = if (rule.comment.isEmpty()) "" else " # ${rule.comment}"
            lines += "$prefix${rule.formattedLine}$suffix"
        }
        return lines.joinToString("\n") + "\n"
    }

    fun exportJSON(snapshot: SkynetSnapshot): String = json.encodeToString(snapshot)

    fun importJSON(raw: String): SkynetSnapshot = json.decodeFromString(raw)
}
