package app.skynet.vpn

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import app.skynet.core.ConnectionState
import app.skynet.core.TunnelConfigurationPayload
import app.skynet.core.TunnelControlling
import app.skynet.core.TunnelFailure
import kotlinx.coroutines.delay

class SystemVpnController(private val context: Context) : TunnelControlling {
    @Volatile private var cachedVpnActive = false
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)

    init {
        val request = NetworkRequest.Builder()
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .addTransportType(NetworkCapabilities.TRANSPORT_VPN)
            .build()
        connectivity?.registerNetworkCallback(request, object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) { cachedVpnActive = true }
            override fun onLost(network: Network) { refreshVpnCache() }
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) cachedVpnActive = true
            }
        })
        refreshVpnCache()
    }

    override val connectedDateMillis: Long?
        get() = if (state == ConnectionState.Connected) VpnRuntime.connectedAtMillis else null

    override val failure: TunnelFailure?
        get() = VpnRuntime.failure

    override val state: ConnectionState
        get() {
            val vpnUp = cachedVpnActive
            VpnRuntime.systemVpnUp = vpnUp
            return when {
                vpnUp && VpnRuntime.state == ConnectionState.Connected && VpnRuntime.handle != 0L -> ConnectionState.Connected
                VpnRuntime.state == ConnectionState.Connecting -> ConnectionState.Connecting
                VpnRuntime.state == ConnectionState.Disconnecting -> ConnectionState.Disconnecting
                VpnRuntime.state == ConnectionState.Failed -> ConnectionState.Failed
                vpnUp && VpnRuntime.handle == 0L -> ConnectionState.Failed
                else -> ConnectionState.Disconnected
            }
        }

    override suspend fun restore() {
        refreshVpnCache()
        if (!cachedVpnActive && VpnRuntime.state == ConnectionState.Connected) {
            VpnRuntime.state = ConnectionState.Disconnected
            VpnRuntime.handle = 0
        }
    }

    override suspend fun start(configuration: TunnelConfigurationPayload) {
        val prepare = VpnService.prepare(context)
        if (prepare != null) {
            VpnRuntime.failure = TunnelFailure.Permission
            VpnRuntime.state = ConnectionState.Failed
            throw IllegalStateException(TunnelFailure.Permission.message)
        }
        VpnRuntime.pendingPayload = EnginePayload.encode(configuration)
        VpnRuntime.failure = null
        VpnRuntime.state = ConnectionState.Connecting
        val intent = Intent(context, SkynetVpnService::class.java)
        context.startForegroundService(intent)
        repeat(125) {
            // The system's network callback can trail Builder.establish().
            if (VpnRuntime.state == ConnectionState.Connected && !cachedVpnActive) {
                refreshVpnCache()
                if (!cachedVpnActive) {
                    delay(200)
                    return@repeat
                }
            }
            when (state) {
                ConnectionState.Connected -> return
                ConnectionState.Connecting -> Unit
                else -> throw IllegalStateException(failure?.message ?: TunnelFailure.Startup.message)
            }
            delay(200)
        }
        throw IllegalStateException(failure?.message ?: TunnelFailure.Timeout.message)
    }

    override suspend fun stop() {
        VpnRuntime.state = ConnectionState.Disconnecting
        context.startService(Intent(context, SkynetVpnService::class.java).setAction(SkynetVpnService.ACTION_STOP))
        repeat(50) {
            if (!cachedVpnActive && VpnRuntime.handle == 0L) {
                if (VpnRuntime.state != ConnectionState.Failed) {
                    VpnRuntime.state = ConnectionState.Disconnected
                }
                return
            }
            delay(200)
        }
        throw IllegalStateException(TunnelFailure.Timeout.message)
    }

    override fun snapshot(): String? {
        if (state != ConnectionState.Connected || VpnRuntime.handle == 0L || !EngineNative.loaded) return null
        return EngineNative.snapshot(VpnRuntime.handle)
    }

    private fun refreshVpnCache() {
        val manager = connectivity ?: return
        cachedVpnActive = manager.allNetworks.any { network ->
            manager.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        }
    }
}
