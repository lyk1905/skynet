package app.skynet.core

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class ConfigAndStoreTest {
    @Test
    fun configParserRoundTripAndMatchAlias() {
        val raw = """
            # Custom Config
            [General]
            dns-server = 1.1.1.1, 9.9.9.9
            ipv6 = true

            [Rule]
            DOMAIN,api.github.com,PROXY # GitHub API
            DOMAIN-SUFFIX,doubleclick.net,REJECT
            IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
            GEOIP,CN,DIRECT,no-resolve
            MATCH,PROXY
        """.trimIndent()
        val parsed = ConfigParser.parse(raw)
        assertEquals(listOf("1.1.1.1", "9.9.9.9"), parsed.dnsServers)
        assertEquals(true, parsed.ipv6Enabled)
        assertEquals(5, parsed.rules.size)
        assertEquals("GitHub API", parsed.rules[0].comment)
        assertTrue(parsed.rules[2].noResolve)
        assertEquals(RuleType.Final, parsed.rules[4].type)
        val serialized = ConfigParser.serialize(parsed.rules, DNSConfig(servers = parsed.dnsServers, ipv6Enabled = true))
        val reparsed = ConfigParser.parse(serialized)
        assertEquals(parsed.rules.map { it.formattedLine }, reparsed.rules.map { it.formattedLine })
    }

    @Test
    fun storePersistenceAndJsonBackup() {
        val dir = File.createTempFile("skynet", "tests").apply { delete(); mkdirs() }
        val file = File(dir, "state.json")
        val store = SkynetStore(file, UnavailableTunnelController())
        val node = ProxyNode(name = "Custom Osaka", protocolType = ProxyProtocol.vless, host = "osaka.example.net", port = 443, uuid = "11111111-2222-3333-4444-555555555555", tls = true)
        store.addNode(node)
        store.selectNode(node)
        store.setRoutingMode(RoutingMode.Proxy)
        store.updateSettings { it.copy(localHTTPPort = 8888) }
        store.addRule(RoutingRule(type = RuleType.Domain, value = "custom.test", policy = RulePolicy.Reject))
        store.save()
        val reloaded = SkynetStore(file, UnavailableTunnelController())
        assertEquals("Custom Osaka", reloaded.state.value.selectedNode?.name)
        assertEquals(RoutingMode.Proxy, reloaded.state.value.routingMode)
        assertEquals(8888, reloaded.state.value.settings.localHTTPPort)
        assertTrue(reloaded.state.value.rules.any { it.value == "custom.test" && it.policy == RulePolicy.Reject })
        val backup = reloaded.exportJSONBackup()
        val fresh = SkynetStore(null, UnavailableTunnelController())
        fresh.importJSONBackup(backup)
        assertEquals("Custom Osaka", fresh.state.value.selectedNode?.name)
        dir.deleteRecursively()
    }

    @Test
    fun storeSubscriptionAddAndRefresh() = runBlocking {
        val payload = ProxyURIParser.encodeBase64String(
            "ss://${ProxyURIParser.encodeBase64String("aes-256-gcm:pass")}@sub1.example.com:8388#SubNode1\ntrojan://pw@sub2.example.com:443#SubNode2"
        )
        val store = SkynetStore(
            storageFile = null,
            tunnelController = UnavailableTunnelController(),
            subscriptionFetcher = { _, _ -> payload }
        )
        val added = store.addSubscription("MockSub", "https://example.com/sub")
        assertEquals(2, added)
        assertEquals(1, store.state.value.subscriptions.size)
        assertTrue(store.state.value.nodes.any { it.name == "SubNode1" })
        store.deleteSubscription(store.state.value.subscriptions[0])
        assertTrue(store.state.value.subscriptions.isEmpty())
        assertFalse(store.state.value.nodes.any { it.name == "SubNode1" })
    }

    @Test
    fun migrationRemovesOldExamplesButKeepsCustomNodes() {
        val store = SkynetStore(null, UnavailableTunnelController())
        val old = ProxyNode(name = "Local SOCKS5 Loopback", protocolType = ProxyProtocol.socks5, host = "127.0.0.1", port = 1080)
        val custom = ProxyNode(name = "Local", protocolType = ProxyProtocol.socks5, host = "127.0.0.1", port = 1080)
        val backup = store.snapshot().copy(version = 1, nodes = listOf(old, custom), selectedNodeId = old.id)
        store.importJSONBackup(ConfigParser.exportJSON(backup))
        assertEquals(listOf(custom.id), store.state.value.nodes.map { it.id })
        assertEquals(custom.id, store.state.value.selectedNodeId)
    }
}
