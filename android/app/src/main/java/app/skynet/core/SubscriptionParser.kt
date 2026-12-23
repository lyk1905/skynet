package app.skynet.core

data class SubscriptionParseResult(
    val nodes: List<ProxyNode>,
    val format: DetectedFormat
) {
    enum class DetectedFormat { UriList, Base64, ClashYAML, ShadowrocketConf }
}

object SubscriptionParser {
    fun parse(
        rawContent: String,
        groupName: String = "Default",
        subscriptionId: String? = null
    ): SubscriptionParseResult {
        val trimmed = rawContent.trim()
        if (trimmed.isEmpty()) return SubscriptionParseResult(emptyList(), SubscriptionParseResult.DetectedFormat.UriList)
        if (trimmed.contains("[Proxy]")) {
            val nodes = parseShadowrocketConfProxies(trimmed, groupName, subscriptionId)
            if (nodes.isNotEmpty()) return SubscriptionParseResult(nodes, SubscriptionParseResult.DetectedFormat.ShadowrocketConf)
        }
        if (trimmed.contains("proxies:")) {
            val nodes = parseClashYAML(trimmed, groupName, subscriptionId)
            if (nodes.isNotEmpty()) return SubscriptionParseResult(nodes, SubscriptionParseResult.DetectedFormat.ClashYAML)
        }
        val direct = parseURILines(trimmed, groupName, subscriptionId)
        if (direct.isNotEmpty()) return SubscriptionParseResult(direct, SubscriptionParseResult.DetectedFormat.UriList)
        val decoded = ProxyURIParser.decodeBase64String(trimmed)
        if (decoded != null) {
            val decodedNodes = parseURILines(decoded, groupName, subscriptionId)
            if (decodedNodes.isNotEmpty()) return SubscriptionParseResult(decodedNodes, SubscriptionParseResult.DetectedFormat.Base64)
        }
        return SubscriptionParseResult(emptyList(), SubscriptionParseResult.DetectedFormat.UriList)
    }

    private fun parseURILines(text: String, groupName: String, subscriptionId: String?): List<ProxyNode> {
        val nodes = mutableListOf<ProxyNode>()
        for (line in text.lines()) {
            val cleaned = line.trim()
            if (cleaned.isEmpty() || !cleaned.contains("://")) continue
            try {
                nodes += ProxyURIParser.parse(cleaned, groupName).copy(subscriptionId = subscriptionId)
            } catch (_: Exception) {
            }
        }
        return nodes
    }

    private fun parseShadowrocketConfProxies(text: String, groupName: String, subscriptionId: String?): List<ProxyNode> {
        var inProxy = false
        val nodes = mutableListOf<ProxyNode>()
        for (rawLine in text.lines()) {
            val line = rawLine.trim()
            if (line.isEmpty() || line.startsWith("#") || line.startsWith("//")) continue
            if (line.startsWith("[") && line.endsWith("]")) {
                inProxy = line.equals("[proxy]", true)
                continue
            }
            if (!inProxy) continue
            val eq = line.indexOf('=')
            if (eq < 0) continue
            val name = line.substring(0, eq).trim()
            val rhs = line.substring(eq + 1).trim()
            val parts = rhs.split(",").map { it.trim() }
            if (parts.size < 3) continue
            val typeRaw = parts[0].lowercase()
            val host = parts[1]
            val port = parts[2].toIntOrNull() ?: continue
            val kv = mutableMapOf<String, String>()
            val positional = mutableListOf<String>()
            for (item in parts.drop(3)) {
                val idx = item.indexOf('=')
                if (idx >= 0) kv[item.substring(0, idx).trim().lowercase()] = item.substring(idx + 1).trim()
                else positional += item
            }
            val proto = when (typeRaw) {
                "ss", "shadowsocks" -> ProxyProtocol.ss
                "vmess" -> ProxyProtocol.vmess
                "vless" -> ProxyProtocol.vless
                "trojan" -> ProxyProtocol.trojan
                "socks5", "socks5-tls" -> ProxyProtocol.socks5
                "http", "https" -> ProxyProtocol.http
                else -> continue
            }
            if (kv["reality"] != null || kv["reality-public-key"] != null) continue
            val fallback = if (proto == ProxyProtocol.vless) "none" else if (proto == ProxyProtocol.vmess) "auto" else ""
            val method = kv["encrypt-method"] ?: kv["method"] ?: positional.firstOrNull() ?: fallback
            val password = kv["password"] ?: positional.getOrNull(1) ?: ""
            val username = kv["username"] ?: ""
            val uuid = kv["uuid"] ?: if (proto == ProxyProtocol.vmess || proto == ProxyProtocol.vless) (kv["username"] ?: password) else ""
            val tls = typeRaw == "https" || typeRaw == "socks5-tls" || proto == ProxyProtocol.trojan || kv["tls"] == "true"
            val wsPath = kv["ws-path"] ?: ""
            val transport = kv["network"] ?: if (kv["ws"] == "true" || wsPath.isNotEmpty()) "ws" else "tcp"
            val network = TransportNetwork.entries.firstOrNull { it.name == transport } ?: continue
            nodes += ProxyNode(
                name = name,
                protocolType = proto,
                host = host,
                port = port,
                username = username,
                password = password,
                uuid = uuid,
                method = method,
                network = network,
                tls = tls,
                sni = kv["sni"] ?: "",
                wsPath = wsPath,
                wsHost = kv["ws-host"] ?: "",
                flow = kv["flow"] ?: "",
                obfs = kv["plugin"] ?: kv["obfs"] ?: "",
                groupName = groupName,
                subscriptionId = subscriptionId
            )
        }
        return nodes
    }

    private fun parseClashYAML(text: String, groupName: String, subscriptionId: String?): List<ProxyNode> {
        var inProxies = false
        val rawEntries = mutableListOf<Map<String, String>>()
        var current: MutableMap<String, String>? = null
        for (rawLine in text.lines()) {
            val trimmed = rawLine.trim()
            if (trimmed.isEmpty() || trimmed.startsWith("#")) continue
            if (!rawLine.startsWith(" ") && !rawLine.startsWith("\t") && !rawLine.startsWith("-")) {
                current?.let { rawEntries += it }
                current = null
                inProxies = trimmed.startsWith("proxies:")
                continue
            }
            if (!inProxies) continue
            if (trimmed.startsWith("- {") && trimmed.endsWith("}")) {
                current?.let { rawEntries += it }
                current = null
                rawEntries += parseInlineYAMLMap(trimmed.drop(3).dropLast(1))
            } else if (trimmed.startsWith("- ")) {
                current?.let { rawEntries += it }
                current = mutableMapOf()
                parseYAMLKeyValue(trimmed.drop(2))?.let { current!![it.first] = it.second }
            } else if (current != null) {
                parseYAMLKeyValue(trimmed)?.let { current!![it.first] = it.second }
            }
        }
        current?.let { rawEntries += it }
        return rawEntries.mapNotNull { map ->
            val typeRaw = map["type"]?.lowercase() ?: return@mapNotNull null
            val server = map["server"]?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val port = map["port"]?.toIntOrNull() ?: return@mapNotNull null
            val proto = when (typeRaw) {
                "ss" -> ProxyProtocol.ss
                "vmess" -> ProxyProtocol.vmess
                "vless" -> ProxyProtocol.vless
                "trojan" -> ProxyProtocol.trojan
                "socks5" -> ProxyProtocol.socks5
                "http" -> ProxyProtocol.http
                else -> return@mapNotNull null
            }
            if (map["reality-opts"] != null || map["public-key"] != null) return@mapNotNull null
            val net = TransportNetwork.entries.firstOrNull { it.name == (map["network"] ?: "tcp").lowercase() }
                ?: return@mapNotNull null
            val ws = parseInlineYAMLMap((map["ws-opts"] ?: "").trim('{', '}'))
            val headers = parseInlineYAMLMap((ws["headers"] ?: "").trim('{', '}'))
            ProxyNode(
                name = map["name"] ?: "$server:$port",
                protocolType = proto,
                host = server,
                port = port,
                username = map["username"] ?: "",
                password = map["password"] ?: "",
                uuid = map["uuid"] ?: "",
                method = map["cipher"] ?: if (proto == ProxyProtocol.vless) "none" else "auto",
                alterId = map["alterId"]?.toIntOrNull() ?: 0,
                network = net,
                tls = map["tls"].equals("true", true) || proto == ProxyProtocol.trojan,
                sni = map["servername"] ?: map["sni"] ?: "",
                wsPath = ws["path"] ?: map["path"] ?: "",
                wsHost = headers["Host"] ?: map["Host"] ?: map["host"] ?: "",
                allowInsecure = map["skip-cert-verify"].equals("true", true),
                flow = map["flow"] ?: "",
                obfs = map["plugin"] ?: "",
                groupName = groupName,
                subscriptionId = subscriptionId
            )
        }
    }

    private fun parseInlineYAMLMap(text: String): Map<String, String> {
        val result = mutableMapOf<String, String>()
        val parts = mutableListOf<String>()
        var token = StringBuilder()
        var inQuotes = false
        var quoteChar = '"'
        var depth = 0
        for (ch in text) {
            if (inQuotes) {
                token.append(ch)
                if (ch == quoteChar) inQuotes = false
            } else when (ch) {
                '"', '\'' -> {
                    inQuotes = true
                    quoteChar = ch
                    token.append(ch)
                }
                '{', '[' -> {
                    depth++
                    token.append(ch)
                }
                '}', ']' -> {
                    depth = maxOf(0, depth - 1)
                    token.append(ch)
                }
                ',' -> if (depth == 0) {
                    parts += token.toString()
                    token = StringBuilder()
                } else token.append(ch)
                else -> token.append(ch)
            }
        }
        if (token.isNotEmpty()) parts += token.toString()
        for (part in parts) parseYAMLKeyValue(part)?.let { result[it.first] = it.second }
        return result
    }

    private fun parseYAMLKeyValue(line: String): Pair<String, String>? {
        val colon = line.indexOf(':')
        if (colon < 0) return null
        val key = line.substring(0, colon).trim()
        var value = line.substring(colon + 1).trim()
        if ((value.startsWith("\"") && value.endsWith("\"")) || (value.startsWith("'") && value.endsWith("'"))) {
            value = value.drop(1).dropLast(1)
        }
        return key to value
    }
}

fun interface SubscriptionFetching {
    suspend fun fetch(urlString: String, userAgent: String): String
}
