package app.skynet.core

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TunnelAndTelemetryTest {
    private class MockTunnelController : TunnelControlling {
        override var state: ConnectionState = ConnectionState.Disconnected
        override var connectedDateMillis: Long? = 1_700_000_000_000
        override var failure: TunnelFailure? = null
        var data: String? = null
        var startSucceeds = false
        override suspend fun restore() {}
        override suspend fun start(configuration: TunnelConfigurationPayload) {
            if (startSucceeds) state = ConnectionState.Connected
        }
        override suspend fun stop() { state = ConnectionState.Disconnected }
        override fun snapshot(): String? = data
    }

    @Test
    fun startReturnIsNotConnectionAndOnlyProviderDataIsDisplayed() = runBlocking {
        val mock = MockTunnelController()
        val store = SkynetStore(null, mock)
        store.addNode(ProxyNode(name = "Local", protocolType = ProxyProtocol.socks5, host = "127.0.0.1", port = 1080))
        store.connect()
        assertEquals(ConnectionState.Failed, store.state.value.connectionState)
        mock.startSucceeds = true
        mock.state = ConnectionState.Disconnected
        store.connect()
        assertEquals(ConnectionState.Connected, store.state.value.connectionState)
        store.evaluateRule("example.org")
        assertEquals(TrafficStats(), store.state.value.trafficStats)
        assertTrue(store.state.value.connectionLogs.isEmpty())
        mock.data = """
            {"Active":0,"Total":1,"Blocked":0,"Up":42,"Down":200,
            "Recent":[{"ID":1,"Transport":"TCP","Port":443,"Started":123,"Up":42,"Down":200}]}
        """.trimIndent()
        store.refreshTunnel()
        assertEquals(200, store.state.value.connectionLogs.first().down)
        store.clearLogs()
        store.refreshTunnel()
        assertTrue(store.state.value.connectionLogs.isEmpty())
        assertEquals(42, store.state.value.trafficStats.totalUploadBytes)
        mock.state = ConnectionState.Disconnected
        mock.failure = TunnelFailure.Unavailable
        store.refreshTunnel()
        assertEquals(ConnectionState.Failed, store.state.value.connectionState)
        mock.failure = null
        mock.state = ConnectionState.Connected
        store.refreshTunnel()
        store.disconnect()
        assertEquals(ConnectionState.Disconnected, store.state.value.connectionState)
        assertNull(store.state.value.connectedSinceMillis)
    }

    @Test
    fun idleRefreshDoesNotFabricateRequests() = runBlocking {
        val mock = MockTunnelController()
        mock.startSucceeds = true
        val store = SkynetStore(null, mock)
        store.addNode(ProxyNode(name = "Local", protocolType = ProxyProtocol.socks5, host = "127.0.0.1", port = 1080))
        store.connect()
        mock.data = """{"Active":0,"Total":0,"Blocked":0,"Up":0,"Down":0,"Recent":[]}"""
        store.refreshTunnel()
        store.refreshTunnel()
        assertEquals(0, store.state.value.trafficStats.totalRequests)
        assertTrue(store.state.value.connectionLogs.isEmpty())
        mock.state = ConnectionState.Disconnected
        mock.failure = null
        store.refreshTunnel()
        assertFalse(store.state.value.hasTelemetry && store.state.value.connectionLogs.isNotEmpty())
        assertTrue(store.state.value.connectionLogs.isEmpty())
    }

    @Test
    fun connectFailsGracefullyWithoutNodes() = runBlocking {
        val store = SkynetStore(null, MockTunnelController())
        store.connect()
        assertEquals(ConnectionState.Failed, store.state.value.connectionState)
        assertTrue(store.state.value.lastErrorMessage != null)
    }
}
