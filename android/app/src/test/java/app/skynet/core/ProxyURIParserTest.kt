package app.skynet.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class ProxyURIParserTest {
    @Test
    fun shadowsocksSip002ParseAndSerialize() {
        val userInfo = ProxyURIParser.encodeBase64String("chacha20-ietf-poly1305:my-secret-pass")
        val uri = "ss://$userInfo@ss.example.com:8388#Tokyo%20SS"
        val node = ProxyURIParser.parse(uri)
        assertEquals(ProxyProtocol.ss, node.protocolType)
        assertEquals("Tokyo SS", node.name)
        assertEquals("ss.example.com", node.host)
        assertEquals(8388, node.port)
        assertEquals("chacha20-ietf-poly1305", node.method)
        assertEquals("my-secret-pass", node.password)
        val reparsed = ProxyURIParser.parse(ProxyURIParser.serialize(node))
        assertEquals(node.host, reparsed.host)
        assertEquals(node.port, reparsed.port)
        assertEquals(node.password, reparsed.password)
    }

    @Test
    fun shadowsocksLegacyBase64Parse() {
        val raw = ProxyURIParser.encodeBase64String("aes-256-gcm:legacyPass@198.51.100.10:9000")
        val node = ProxyURIParser.parse("ss://$raw#LegacyNode")
        assertEquals("198.51.100.10", node.host)
        assertEquals(9000, node.port)
        assertEquals("legacyPass", node.password)
        assertEquals("LegacyNode", node.name)
    }

    @Test
    fun vmessParseAndSerializeRoundTrip() {
        val json = """{"v":"2","ps":"Frankfurt VMess","add":"de.example.net","port":"443","id":"a4c1e9f0-3d2b-4a8e-b71f-9c6d4e2a1b05","aid":"0","scy":"auto","net":"ws","type":"none","host":"cdn.example.net","path":"/vmess","tls":"tls","sni":"de.example.net"}"""
        val node = ProxyURIParser.parse("vmess://${ProxyURIParser.encodeBase64String(json)}")
        assertEquals(ProxyProtocol.vmess, node.protocolType)
        assertEquals("Frankfurt VMess", node.name)
        assertEquals(TransportNetwork.ws, node.network)
        assertTrue(node.tls)
        val reparsed = ProxyURIParser.parse(ProxyURIParser.serialize(node))
        assertEquals(node.uuid, reparsed.uuid)
        assertEquals(node.wsPath, reparsed.wsPath)
    }

    @Test
    fun vlessParseAndSerializeRoundTrip() {
        val uri = "vless://8f6d2e4c-1b9a-4d3e-9a7c-2f8b5e1c4a90@jp.example.net:443?encryption=none&security=tls&type=ws&sni=jp.example.net&path=%2Fvless&host=ws.example.net&flow=xtls-rprx-vision&allowInsecure=1#Tokyo%20VLESS"
        val node = ProxyURIParser.parse(uri)
        assertEquals("Tokyo VLESS", node.name)
        assertEquals("/vless", node.wsPath)
        assertEquals("xtls-rprx-vision", node.flow)
        assertTrue(node.allowInsecure)
        val reparsed = ProxyURIParser.parse(ProxyURIParser.serialize(node))
        assertEquals(node.sni, reparsed.sni)
        assertEquals(node.flow, reparsed.flow)
    }

    @Test
    fun trojanAndSocksAndHttpRoundTrip() {
        val trojan = ProxyURIParser.parse("trojan://super-secret@us.example.net:443?security=tls&type=tcp&sni=us.example.net&allowInsecure=1#San%20Jose")
        assertEquals("super-secret", trojan.password)
        assertEquals("San Jose", trojan.name)
        val socks = ProxyURIParser.parse("socks5://alice:p4ss@127.0.0.1:1080#LocalSocks")
        assertEquals("alice", socks.username)
        val http = ProxyURIParser.parse("https://corp:tok@proxy.example.com:8443#CorpHTTPS")
        assertTrue(http.tls)
        assertEquals(8443, http.port)
    }

    @Test
    fun invalidUrisThrow() {
        try {
            ProxyURIParser.parse("ftp://example.com:21")
            fail()
        } catch (e: ProxyURIError) {
            assertTrue(e.message!!.contains("ftp"))
        }
        try {
            ProxyURIParser.parse("not-a-uri")
            fail()
        } catch (_: ProxyURIError) {
        }
    }

    @Test
    fun unsupportedVlessSecurityRejected() {
        try {
            ProxyURIParser.parse("vless://c2706412-9d30-4122-a519-633bd9ea121c@127.0.0.1:443?security=reality")
            fail()
        } catch (_: ProxyURIError) {
        }
        try {
            ProxyURIParser.parse("vless://c2706412-9d30-4122-a519-633bd9ea121c@127.0.0.1:443?security=tls&type=xhttp")
            fail()
        } catch (_: ProxyURIError) {
        }
    }

    @Test
    fun base64SubscriptionDecoding() {
        val ssInfo = ProxyURIParser.encodeBase64String("aes-256-gcm:pass1")
        val rawList = listOf(
            "ss://$ssInfo@1.2.3.4:8388#Node1",
            "trojan://pass2@5.6.7.8:443?sni=5.6.7.8#Node2",
            "socks5://127.0.0.1:1080#Node3"
        ).joinToString("\n")
        val result = SubscriptionParser.parse(ProxyURIParser.encodeBase64String(rawList), "SubA")
        assertEquals(SubscriptionParseResult.DetectedFormat.Base64, result.format)
        assertEquals(listOf("Node1", "Node2", "Node3"), result.nodes.map { it.name })
    }
}
