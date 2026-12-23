package app.skynet.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.system.measureTimeMillis

class StoreStressTest {
    private class MockTunnelController : TunnelControlling {
        override var state: ConnectionState = ConnectionState.Disconnected
        override var connectedDateMillis: Long? = 1_700_000_000_000
        override var failure: TunnelFailure? = null
        var data: String? = """{"Active":0,"Total":0,"Blocked":0,"Up":0,"Down":0,"Recent":[]}"""
        override suspend fun restore() {}
        override suspend fun start(configuration: TunnelConfigurationPayload) {
            state = ConnectionState.Connected
        }
        override suspend fun stop() { state = ConnectionState.Disconnected }
        override fun snapshot(): String? = data
    }

    @Test
    fun parserRuleAndStoreStress() = runBlocking {
        val parserMs = measureTimeMillis {
            repeat(2_000) { index ->
                val uri = "socks5://127.0.0.1:${10000 + (index % 1000)}#Node$index"
                val node = ProxyURIParser.parse(uri)
                ProxyURIParser.parse(ProxyURIParser.serialize(node))
            }
        }
        val engine = RuleEngine()
        val ruleMs = measureTimeMillis {
            repeat(5_000) { index ->
                engine.evaluate("host$index.example.com", ConfigParser.defaultRules)
                engine.evaluate("192.168.${index % 255}.9", ConfigParser.defaultRules)
            }
        }

        val dir = File.createTempFile("skynet-stress", "dir").apply { delete(); mkdirs() }
        val file = File(dir, "state.json")
        val mock = MockTunnelController()
        val store = SkynetStore(file, mock, scope = kotlinx.coroutines.CoroutineScope(Dispatchers.Unconfined))
        val storeMs = measureTimeMillis {
            repeat(400) { index ->
                store.addNode(ProxyNode(name = "N$index", protocolType = ProxyProtocol.socks5, host = "10.0.0.${index % 250}", port = 1080))
                store.toggleRule(store.state.value.rules[index % store.state.value.rules.size])
                store.evaluateRule("api.github.com")
            }
            store.connect()
            repeat(300) { store.refreshTunnel() }
            store.save()
        }

        val concurrentMs = measureTimeMillis {
            val jobs = (1..8).map { worker ->
                async(Dispatchers.Default) {
                    repeat(200) { index ->
                        store.evaluateRule("svc$worker-$index.example.net")
                        store.refreshTunnel()
                    }
                }
            }
            jobs.awaitAll()
        }

        val reloaded = SkynetStore(file, MockTunnelController())
        assertEquals(400, reloaded.state.value.nodes.size)
        assertTrue("parser stress took ${parserMs}ms", parserMs < 15_000)
        assertTrue("rule stress took ${ruleMs}ms", ruleMs < 15_000)
        assertTrue("store stress took ${storeMs}ms", storeMs < 15_000)
        assertTrue("concurrent stress took ${concurrentMs}ms", concurrentMs < 15_000)
        dir.deleteRecursively()
        Unit
    }
}
