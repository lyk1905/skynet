package app.skynet.core

class RuleEngine {
    fun evaluate(
        target: String,
        rules: List<RoutingRule>,
        mode: RoutingMode = RoutingMode.Config,
        activeScene: ScenePreset = ScenePreset.AutoRule
    ): RuleMatchResult {
        val start = System.nanoTime()
        val cleaned = normalizeTarget(target)
        val effectiveMode = if (mode == RoutingMode.Scene) activeScene.effectiveMode else mode
        when (effectiveMode) {
            RoutingMode.Direct -> return RuleMatchResult(
                cleaned, RulePolicy.Direct, null,
                if (mode == RoutingMode.Scene) "Scene -> DIRECT" else "Global Direct Mode",
                elapsed(start)
            )
            RoutingMode.Proxy -> return RuleMatchResult(
                cleaned, RulePolicy.Proxy, null,
                if (mode == RoutingMode.Scene) "Scene -> PROXY" else "Global Proxy Mode",
                elapsed(start)
            )
            else -> {}
        }
        val targetLower = cleaned.lowercase()
        val parsedIPv4 = IPAddressMatcher.parseIPv4(targetLower)
        val parsedIPv6 = if (parsedIPv4 == null) IPAddressMatcher.parseIPv6(targetLower) else null
        for (rule in rules) {
            if (!rule.isEnabled) continue
            when (rule.type) {
                RuleType.Domain -> if (targetLower == rule.value.trim().lowercase()) {
                    return RuleMatchResult(cleaned, rule.policy, rule, "Matched exact domain", elapsed(start))
                }
                RuleType.DomainSuffix -> {
                    val suffix = rule.value.trim().lowercase()
                    if (suffix.isNotEmpty() && (targetLower == suffix || targetLower.endsWith(".$suffix"))) {
                        return RuleMatchResult(cleaned, rule.policy, rule, "Matched domain suffix", elapsed(start))
                    }
                }
                RuleType.DomainKeyword -> {
                    val keyword = rule.value.trim().lowercase()
                    if (keyword.isNotEmpty() && targetLower.contains(keyword)) {
                        return RuleMatchResult(cleaned, rule.policy, rule, "Matched domain keyword", elapsed(start))
                    }
                }
                RuleType.IpCidr -> if (parsedIPv4 != null && IPAddressMatcher.matchesIPv4CIDR(parsedIPv4, rule.value)) {
                    return RuleMatchResult(cleaned, rule.policy, rule, "Matched IPv4 CIDR", elapsed(start))
                }
                RuleType.IpCidr6 -> if (parsedIPv6 != null && IPAddressMatcher.matchesIPv6CIDR(parsedIPv6, rule.value)) {
                    return RuleMatchResult(cleaned, rule.policy, rule, "Matched IPv6 CIDR", elapsed(start))
                }
                RuleType.GeoIP -> {
                    val country = rule.value.trim().uppercase()
                    if (GeoIPClassifier.matches(targetLower, parsedIPv4, parsedIPv6, country)) {
                        return RuleMatchResult(cleaned, rule.policy, rule, "Matched GeoIP ($country)", elapsed(start))
                    }
                }
                RuleType.Final -> return RuleMatchResult(cleaned, rule.policy, rule, "Matched FINAL rule", elapsed(start))
            }
        }
        return RuleMatchResult(cleaned, RulePolicy.Direct, null, "Default fallback (no FINAL rule)", elapsed(start))
    }

    fun normalizeTarget(raw: String): String {
        var value = raw.trim()
        val scheme = value.indexOf("://")
        if (scheme >= 0) value = value.substring(scheme + 3)
        val slash = value.indexOf('/')
        if (slash >= 0) value = value.substring(0, slash)
        if (value.startsWith("[")) {
            val close = value.indexOf(']')
            if (close >= 0) value = value.substring(1, close)
        } else if (value.count { it == ':' } == 1) {
            value = value.substringBeforeLast(":")
        }
        if (value.endsWith(".")) value = value.dropLast(1)
        return value
    }

    private fun elapsed(start: Long) = maxOf(1, ((System.nanoTime() - start) / 1000).toInt())
}

object IPAddressMatcher {
    data class IPv6Address(val high: ULong, val low: ULong)

    fun parseIPv4(string: String): UInt? {
        val parts = string.split(".")
        if (parts.size != 4) return null
        var value = 0u
        for (part in parts) {
            val n = part.toIntOrNull() ?: return null
            if (n !in 0..255) return null
            value = (value shl 8) or n.toUInt()
        }
        return value
    }

    fun matchesIPv4CIDR(ip: UInt, cidr: String): Boolean {
        val parts = cidr.trim().split("/")
        if (parts.size != 2) return false
        val network = parseIPv4(parts[0]) ?: return false
        val prefix = parts[1].toIntOrNull() ?: return false
        if (prefix !in 0..32) return false
        if (prefix == 0) return true
        val mask = 0xffffffffu shl (32 - prefix)
        return (ip and mask) == (network and mask)
    }

    fun parseIPv6(string: String): IPv6Address? {
        // Rule preview must never resolve a hostname, even for malformed input
        // or a CIDR supplied in an imported rule.
        if (string.length !in 2..45 || ':' !in string) return null
        val address = if ('.' in string) {
            val tail = parseIPv4(string.substringAfterLast(':')) ?: return null
            string.substringBeforeLast(':') + ":${(tail shr 16).toString(16)}:${(tail and 0xffffu).toString(16)}"
        } else string
        fun words(part: String) = if (part.isEmpty()) emptyList() else part.split(':')
        val left = words(address.substringBefore("::"))
        val right = words(address.substringAfter("::", ""))
        val omitted = 8 - left.size - right.size
        if ("::" in address && omitted < 1) return null
        if ("::" !in address && omitted != 0) return null
        var high = 0uL
        var low = 0uL
        for (word in left + List(omitted) { "0" } + right) {
            if (word.length !in 1..4 || word.any { it !in "0123456789abcdefABCDEF" }) return null
            high = (high shl 16) or (low shr 48)
            low = (low shl 16) or word.toULong(16)
        }
        return IPv6Address(high, low)
    }

    fun matchesIPv6CIDR(ip: IPv6Address, cidr: String): Boolean {
        val parts = cidr.trim().split("/")
        if (parts.size != 2) return false
        val network = parseIPv6(parts[0]) ?: return false
        val prefix = parts[1].toIntOrNull() ?: return false
        if (prefix !in 0..128) return false
        if (prefix == 0) return true
        if (prefix <= 64) {
            val mask = ULong.MAX_VALUE shl (64 - prefix)
            return (ip.high and mask) == (network.high and mask)
        }
        if (ip.high != network.high) return false
        val lowPrefix = prefix - 64
        val mask = ULong.MAX_VALUE shl (64 - lowPrefix)
        return (ip.low and mask) == (network.low and mask)
    }
}

object GeoIPClassifier {
    private val lanCIDRs = listOf(
        "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16", "100.64.0.0/10"
    )
    private val lanCIDR6s = listOf("::1/128", "fc00::/7", "fe80::/10")
    private val countryCIDRs = mapOf(
        "CN" to listOf(
            "1.0.1.0/24", "1.2.4.0/24", "36.0.0.0/8", "42.120.0.0/16", "58.14.0.0/15",
            "110.242.0.0/16", "114.114.114.0/24", "119.29.29.0/24", "180.76.76.0/24",
            "223.5.5.0/24", "223.6.6.0/24"
        ),
        "US" to listOf(
            "1.1.1.0/24", "8.8.8.0/24", "8.8.4.0/24", "13.32.0.0/15", "17.0.0.0/8",
            "104.16.0.0/12", "140.82.112.0/20", "142.250.0.0/15"
        ),
        "JP" to listOf("45.76.192.0/18", "103.4.12.0/22", "133.0.0.0/8", "202.214.0.0/16"),
        "SG" to listOf("45.32.96.0/19", "103.21.244.0/22", "128.199.64.0/18")
    )

    fun matches(target: String, ipv4: UInt?, ipv6: IPAddressMatcher.IPv6Address?, countryCode: String): Boolean {
        val code = countryCode.uppercase()
        if (code == "LAN" || code == "PRIVATE") {
            if (ipv4 != null) return lanCIDRs.any { IPAddressMatcher.matchesIPv4CIDR(ipv4, it) }
            if (ipv6 != null) return lanCIDR6s.any { IPAddressMatcher.matchesIPv6CIDR(ipv6, it) }
            return target == "localhost" || target.endsWith(".local")
        }
        if (ipv4 != null) {
            countryCIDRs[code]?.let { cidrs -> return cidrs.any { IPAddressMatcher.matchesIPv4CIDR(ipv4, it) } }
        }
        if (ipv4 == null && ipv6 == null) {
            if (code == "CN" && (target.endsWith(".cn") || target == "cn")) return true
            if (code == "JP" && target.endsWith(".jp")) return true
        }
        return false
    }
}
