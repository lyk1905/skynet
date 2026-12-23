package app.skynet.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.charset.StandardCharsets

class ProxyURIError(message: String) : Exception(message)

object ProxyURIParser {
    fun parse(rawURI: String, groupName: String = "Default"): ProxyNode {
        val trimmed = rawURI.trim()
        val schemeEnd = trimmed.indexOf("://")
        if (trimmed.isEmpty() || schemeEnd < 0) throw ProxyURIError("Invalid proxy URI: Missing scheme separator")
        return when (val scheme = trimmed.substring(0, schemeEnd).lowercase()) {
            "ss" -> parseShadowsocks(trimmed, groupName)
            "vmess" -> parseVMess(trimmed, groupName)
            "vless" -> parseVLESS(trimmed, groupName)
            "trojan" -> parseTrojan(trimmed, groupName)
            "socks5", "socks" -> parseSocks5(trimmed, groupName)
            "http", "https" -> parseHTTP(trimmed, scheme == "https", groupName)
            else -> throw ProxyURIError("Unsupported protocol scheme: $scheme")
        }
    }

    fun serialize(node: ProxyNode): String = when (node.protocolType) {
        ProxyProtocol.ss -> serializeShadowsocks(node)
        ProxyProtocol.vmess -> serializeVMess(node)
        ProxyProtocol.vless -> serializeVLESS(node)
        ProxyProtocol.trojan -> serializeTrojan(node)
        ProxyProtocol.socks5 -> serializeSocks5(node)
        ProxyProtocol.http -> serializeHTTP(node)
    }

    fun decodeBase64String(input: String): String? {
        val data = decodeBase64Data(input) ?: return null
        return String(data, StandardCharsets.UTF_8)
    }

    fun decodeBase64Data(input: String): ByteArray? {
        var cleaned = input.trim()
            .replace("-", "+")
            .replace("_", "/")
            .replace("\n", "")
            .replace("\r", "")
            .replace(" ", "")
        val remainder = cleaned.length % 4
        if (remainder > 0) cleaned += "=".repeat(4 - remainder)
        return try {
            java.util.Base64.getDecoder().decode(cleaned)
        } catch (_: Exception) {
            null
        }
    }

    fun encodeBase64String(input: String): String =
        java.util.Base64.getEncoder().encodeToString(input.toByteArray(StandardCharsets.UTF_8))

    private fun parseShadowsocks(uri: String, groupName: String): ProxyNode {
        val body = uri.removePrefix("ss://")
        val (mainAndQuery, fragment) = splitFragment(body)
        val (mainPart, queryPart) = splitQuery(mainAndQuery)
        val name = fragment?.let { decode(it) }?.takeIf { it.isNotEmpty() }
        val method: String
        val password: String
        val host: String
        val port: Int
        val atIndex = mainPart.lastIndexOf('@')
        if (atIndex >= 0) {
            val userInfoRaw = mainPart.substring(0, atIndex)
            val hostPortRaw = mainPart.substring(atIndex + 1)
            val decodedUserInfo = if (userInfoRaw.contains(":")) decode(userInfoRaw) else
                decodeBase64String(userInfoRaw) ?: throw ProxyURIError("Failed to decode Base64 payload")
            val colon = decodedUserInfo.indexOf(':')
            if (colon < 0) throw ProxyURIError("Invalid proxy URI: Shadowsocks userinfo missing ':'")
            method = decodedUserInfo.substring(0, colon)
            password = decodedUserInfo.substring(colon + 1)
            val hp = parseHostPort(hostPortRaw)
            host = hp.first
            port = hp.second
        } else {
            val decoded = decodeBase64String(mainPart) ?: throw ProxyURIError("Failed to decode Base64 payload")
            val legacyAt = decoded.lastIndexOf('@')
            if (legacyAt < 0) throw ProxyURIError("Invalid proxy URI: Legacy ss:// missing '@'")
            val userInfo = decoded.substring(0, legacyAt)
            val hostPortRaw = decoded.substring(legacyAt + 1)
            val colon = userInfo.indexOf(':')
            if (colon < 0) throw ProxyURIError("Invalid proxy URI: Legacy ss:// missing ':'")
            method = userInfo.substring(0, colon)
            password = userInfo.substring(colon + 1)
            val hp = parseHostPort(hostPortRaw)
            host = hp.first
            port = hp.second
        }
        val params = parseQueryItems(queryPart)
        return ProxyNode(
            name = name ?: "$host:$port",
            protocolType = ProxyProtocol.ss,
            host = host,
            port = port,
            password = password,
            method = method,
            obfs = params["plugin"] ?: params["obfs"] ?: "",
            groupName = groupName
        )
    }

    private fun serializeShadowsocks(node: ProxyNode): String {
        val userInfo = encodeBase64String("${node.method}:${node.password}")
            .replace("+", "-").replace("/", "_").replace("=", "")
        var uri = "ss://$userInfo@${formatHostPort(node.host, node.port)}"
        if (node.obfs.isNotEmpty()) uri += "?plugin=${encodeQuery(node.obfs)}"
        if (node.name.isNotEmpty()) uri += "#${encodeFragment(node.name)}"
        return uri
    }

    private fun parseVMess(uri: String, groupName: String): ProxyNode {
        val payloadRaw = uri.removePrefix("vmess://")
        val (base64Part, fragment) = splitFragment(payloadRaw)
        val data = decodeBase64Data(base64Part) ?: throw ProxyURIError("Failed to decode Base64 payload")
        val json = try {
            Json.parseToJsonElement(String(data, StandardCharsets.UTF_8)) as JsonObject
        } catch (_: Exception) {
            throw ProxyURIError("Failed to parse JSON payload")
        }
        fun str(key: String) = json[key]?.jsonPrimitive?.contentOrNull ?: json[key]?.jsonPrimitive?.intOrNull?.toString() ?: ""
        val host = str("add").trim()
        if (host.isEmpty()) throw ProxyURIError("Missing server host or port")
        val port = json["port"]?.jsonPrimitive?.intOrNull ?: str("port").toIntOrNull()
            ?: throw ProxyURIError("Missing server host or port")
        val uuid = str("id")
        val alterId = json["aid"]?.jsonPrimitive?.intOrNull ?: str("aid").toIntOrNull() ?: 0
        val method = str("scy").ifEmpty { str("security").ifEmpty { "auto" } }
        val netRaw = str("net").ifEmpty { "tcp" }.lowercase()
        val network = TransportNetwork.entries.firstOrNull { it.name == netRaw }
            ?: throw ProxyURIError("Invalid proxy URI: Unsupported VMess transport")
        val tlsRaw = str("tls").lowercase()
        if (tlsRaw !in setOf("", "none", "0", "false", "1", "true", "tls")) {
            throw ProxyURIError("Invalid proxy URI: Unsupported VMess security")
        }
        val tls = tlsRaw == "tls" || tlsRaw == "1" || tlsRaw == "true"
        val wsHost = str("host")
        val wsPath = str("path")
        val sni = str("sni").ifEmpty { if (tls && wsHost.isNotEmpty()) wsHost else "" }
        val ps = str("ps").trim().takeIf { it.isNotEmpty() }
        val fallbackName = fragment?.let { decode(it) }
        val name = listOfNotNull(ps, fallbackName).firstOrNull { it.isNotEmpty() } ?: "$host:$port"
        return ProxyNode(
            name = name,
            protocolType = ProxyProtocol.vmess,
            host = host,
            port = port,
            uuid = uuid,
            method = method,
            alterId = alterId,
            network = network,
            tls = tls,
            sni = sni,
            wsPath = wsPath,
            wsHost = wsHost,
            groupName = groupName
        )
    }

    private fun serializeVMess(node: ProxyNode): String {
        val payload = buildJsonObject {
            put("v", "2")
            put("ps", node.name)
            put("add", node.host)
            put("port", node.port)
            put("id", node.uuid)
            put("aid", node.alterId)
            put("scy", node.method.ifEmpty { "auto" })
            put("net", node.network.name)
            put("type", "none")
            put("host", node.wsHost)
            put("path", node.wsPath)
            put("tls", if (node.tls) "tls" else "")
            put("sni", node.sni)
        }
        return "vmess://${java.util.Base64.getEncoder().encodeToString(payload.toString().toByteArray())}"
    }

    private fun parseVLESS(uri: String, groupName: String): ProxyNode {
        val parsed = parseUri(uri)
        val host = parsed.host ?: throw ProxyURIError("Missing server host or port")
        val port = parsed.port.takeIf { it > 0 } ?: throw ProxyURIError("Missing server host or port")
        val uuid = parsed.userInfo?.substringBefore(":") ?: ""
        val params = queryMap(parsed)
        val method = params["encryption"] ?: "none"
        val security = (params["security"] ?: "").lowercase()
        if (security !in setOf("", "none", "tls") || params.containsKey("pbk")) {
            throw ProxyURIError("Invalid proxy URI: Unsupported VLESS security")
        }
        val tls = security == "tls"
        val netRaw = (params["type"] ?: "tcp").lowercase()
        val network = TransportNetwork.entries.firstOrNull { it.name == netRaw }
            ?: throw ProxyURIError("Invalid proxy URI: Unsupported VLESS transport")
        val name = parsed.fragment?.takeIf { it.isNotEmpty() } ?: "$host:$port"
        return ProxyNode(
            name = name,
            protocolType = ProxyProtocol.vless,
            host = host,
            port = port,
            uuid = uuid,
            method = method,
            network = network,
            tls = tls,
            sni = params["sni"] ?: params["peer"] ?: "",
            wsPath = params["path"] ?: "",
            wsHost = params["host"] ?: "",
            allowInsecure = params["allowInsecure"] == "1" || params["allowInsecure"].equals("true", true),
            flow = params["flow"] ?: "",
            groupName = groupName
        )
    }

    private fun serializeVLESS(node: ProxyNode): String {
        val items = mutableListOf(
            "encryption=${encodeQuery(node.method.ifEmpty { "none" })}",
            "security=${if (node.tls) "tls" else "none"}",
            "type=${node.network.name}"
        )
        if (node.sni.isNotEmpty()) items += "sni=${encodeQuery(node.sni)}"
        if (node.wsPath.isNotEmpty()) items += "path=${encodeQuery(node.wsPath)}"
        if (node.wsHost.isNotEmpty()) items += "host=${encodeQuery(node.wsHost)}"
        if (node.flow.isNotEmpty()) items += "flow=${encodeQuery(node.flow)}"
        if (node.allowInsecure) items += "allowInsecure=1"
        val frag = if (node.name.isEmpty()) "" else "#${encodeFragment(node.name)}"
        return "vless://${node.uuid}@${formatHostPort(node.host, node.port)}?${items.joinToString("&")}$frag"
    }

    private fun parseTrojan(uri: String, groupName: String): ProxyNode {
        val parsed = parseUri(uri)
        val host = parsed.host ?: throw ProxyURIError("Missing server host or port")
        val port = parsed.port.takeIf { it > 0 } ?: throw ProxyURIError("Missing server host or port")
        val password = parsed.userInfo?.substringBefore(":") ?: ""
        val params = queryMap(parsed)
        val netRaw = (params["type"] ?: "tcp").lowercase()
        val network = TransportNetwork.entries.firstOrNull { it.name == netRaw }
            ?: throw ProxyURIError("Invalid proxy URI: Unsupported Trojan transport")
        val security = (params["security"] ?: "tls").lowercase()
        if (security !in setOf("none", "tls")) throw ProxyURIError("Invalid proxy URI: Unsupported Trojan security")
        val name = parsed.fragment?.takeIf { it.isNotEmpty() } ?: "$host:$port"
        return ProxyNode(
            name = name,
            protocolType = ProxyProtocol.trojan,
            host = host,
            port = port,
            password = password,
            network = network,
            tls = security != "none",
            sni = params["sni"] ?: params["peer"] ?: "",
            wsPath = params["path"] ?: "",
            wsHost = params["host"] ?: "",
            allowInsecure = params["allowInsecure"] == "1" || params["allowInsecure"].equals("true", true),
            groupName = groupName
        )
    }

    private fun serializeTrojan(node: ProxyNode): String {
        val items = mutableListOf(
            "security=${if (node.tls) "tls" else "none"}",
            "type=${node.network.name}"
        )
        if (node.sni.isNotEmpty()) items += "sni=${encodeQuery(node.sni)}"
        if (node.wsPath.isNotEmpty()) items += "path=${encodeQuery(node.wsPath)}"
        if (node.wsHost.isNotEmpty()) items += "host=${encodeQuery(node.wsHost)}"
        if (node.allowInsecure) items += "allowInsecure=1"
        val frag = if (node.name.isEmpty()) "" else "#${encodeFragment(node.name)}"
        return "trojan://${encodeQuery(node.password)}@${formatHostPort(node.host, node.port)}?${items.joinToString("&")}$frag"
    }

    private fun parseSocks5(uri: String, groupName: String): ProxyNode {
        try {
            val parsed = parseUri(uri)
            val host = parsed.host
            val port = parsed.port
            if (!host.isNullOrEmpty() && port > 0) {
                val user = parsed.userInfo?.substringBefore(":") ?: ""
                val pass = parsed.userInfo?.substringAfter(":", "") ?: ""
                val name = parsed.fragment?.takeIf { it.isNotEmpty() } ?: "$host:$port"
                return ProxyNode(
                    name = name,
                    protocolType = ProxyProtocol.socks5,
                    host = host,
                    port = port,
                    username = user,
                    password = if (parsed.userInfo?.contains(":") == true) pass else "",
                    groupName = groupName
                )
            }
        } catch (_: Exception) {
        }
        val prefix = if (uri.lowercase().startsWith("socks5://")) "socks5://" else "socks://"
        val body = uri.substring(prefix.length)
        val (mainPart, fragment) = splitFragment(body)
        val decoded = decodeBase64String(mainPart) ?: throw ProxyURIError("Missing server host or port")
        var username = ""
        var password = ""
        val hostPortPart: String
        val atIndex = decoded.lastIndexOf('@')
        if (atIndex >= 0) {
            val creds = decoded.substring(0, atIndex)
            hostPortPart = decoded.substring(atIndex + 1)
            val colon = creds.indexOf(':')
            if (colon >= 0) {
                username = creds.substring(0, colon)
                password = creds.substring(colon + 1)
            } else username = creds
        } else hostPortPart = decoded
        val (host, port) = parseHostPort(hostPortPart)
        val name = fragment?.let { decode(it) }?.takeIf { it.isNotEmpty() } ?: "$host:$port"
        return ProxyNode(
            name = name,
            protocolType = ProxyProtocol.socks5,
            host = host,
            port = port,
            username = username,
            password = password,
            groupName = groupName
        )
    }

    private fun serializeSocks5(node: ProxyNode): String {
        val auth = when {
            node.username.isNotEmpty() && node.password.isNotEmpty() ->
                "${encodeQuery(node.username)}:${encodeQuery(node.password)}@"
            node.username.isNotEmpty() -> "${encodeQuery(node.username)}@"
            else -> ""
        }
        val frag = if (node.name.isEmpty()) "" else "#${encodeFragment(node.name)}"
        return "socks5://$auth${formatHostPort(node.host, node.port)}$frag"
    }

    private fun parseHTTP(uri: String, isHTTPS: Boolean, groupName: String): ProxyNode {
        val parsed = parseUri(uri)
        val host = parsed.host ?: throw ProxyURIError("Missing server host or port")
        if (host.isEmpty()) throw ProxyURIError("Missing server host or port")
        val port = if (parsed.port > 0) parsed.port else if (isHTTPS) 443 else 8080
        val user = parsed.userInfo?.substringBefore(":") ?: ""
        val pass = if (parsed.userInfo?.contains(":") == true) parsed.userInfo.substringAfter(":") else ""
        val name = parsed.fragment?.takeIf { it.isNotEmpty() } ?: "$host:$port"
        return ProxyNode(
            name = name,
            protocolType = ProxyProtocol.http,
            host = host,
            port = port,
            username = user,
            password = pass,
            tls = isHTTPS,
            groupName = groupName
        )
    }

    private fun serializeHTTP(node: ProxyNode): String {
        val scheme = if (node.tls) "https" else "http"
        val auth = when {
            node.username.isNotEmpty() && node.password.isNotEmpty() ->
                "${encodeQuery(node.username)}:${encodeQuery(node.password)}@"
            node.username.isNotEmpty() -> "${encodeQuery(node.username)}@"
            else -> ""
        }
        val frag = if (node.name.isEmpty()) "" else "#${encodeFragment(node.name)}"
        return "$scheme://$auth${formatHostPort(node.host, node.port)}$frag"
    }

    private fun parseUri(uri: String): URI = try {
        URI(uri)
    } catch (_: Exception) {
        throw ProxyURIError("Missing server host or port")
    }

    private fun queryMap(uri: URI): Map<String, String> {
        val raw = uri.rawQuery ?: return emptyMap()
        return parseQueryItems(raw)
    }

    private fun splitFragment(input: String): Pair<String, String?> {
        val idx = input.indexOf('#')
        return if (idx < 0) input to null else input.substring(0, idx) to input.substring(idx + 1)
    }

    private fun splitQuery(input: String): Pair<String, String?> {
        val idx = input.indexOf('?')
        return if (idx < 0) input to null else input.substring(0, idx) to input.substring(idx + 1)
    }

    private fun parseQueryItems(query: String?): Map<String, String> {
        if (query.isNullOrEmpty()) return emptyMap()
        val result = mutableMapOf<String, String>()
        for (pair in query.split("&")) {
            val kv = pair.split("=", limit = 2)
            val key = decode(kv[0])
            val value = if (kv.size > 1) decode(kv[1]) else ""
            result[key] = value
        }
        return result
    }

    private fun parseHostPort(raw: String): Pair<String, Int> {
        val cleaned = raw.trim().trim('/')
        if (cleaned.startsWith("[")) {
            val close = cleaned.indexOf(']')
            if (close < 0) throw ProxyURIError("Missing server host or port")
            val host = cleaned.substring(1, close)
            val remainder = cleaned.substring(close + 1)
            if (!remainder.startsWith(":")) throw ProxyURIError("Missing server host or port")
            val port = remainder.drop(1).toIntOrNull()
            if (port == null || port !in 1..65535) throw ProxyURIError("Missing server host or port")
            return host to port
        }
        val lastColon = cleaned.lastIndexOf(':')
        if (lastColon < 0) throw ProxyURIError("Missing server host or port")
        val host = cleaned.substring(0, lastColon)
        val port = cleaned.substring(lastColon + 1).toIntOrNull()
        if (host.isEmpty() || port == null || port !in 1..65535) throw ProxyURIError("Missing server host or port")
        return host to port
    }

    private fun formatHostPort(host: String, port: Int): String =
        if (host.contains(":") && !host.startsWith("[")) "[$host]:$port" else "$host:$port"

    private fun decode(value: String): String = try {
        URLDecoder.decode(value, StandardCharsets.UTF_8)
    } catch (_: Exception) {
        value
    }

    private fun encodeQuery(value: String): String =
        URLEncoder.encode(value, StandardCharsets.UTF_8).replace("+", "%20")

    private fun encodeFragment(value: String): String =
        URLEncoder.encode(value, StandardCharsets.UTF_8).replace("+", "%20")
}
