package app.skynet.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import app.skynet.MainActivity
import app.skynet.R
import app.skynet.core.ConnectionState
import app.skynet.core.TunnelFailure
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

class SkynetVpnService : VpnService() {
    private var tun: ParcelFileDescriptor? = null
    private var handle: Long = 0
    private val running = AtomicBoolean(false)
    private var reader: Thread? = null
    private var writer: Thread? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopTunnel(TunnelFailure.Interrupted, failed = false)
                stopSelf()
                return START_NOT_STICKY
            }
            else -> startTunnel()
        }
        return START_STICKY
    }

    override fun onRevoke() {
        stopTunnel(TunnelFailure.Interrupted, failed = true)
        super.onRevoke()
    }

    override fun onDestroy() {
        stopTunnel(TunnelFailure.Interrupted, failed = VpnRuntime.systemVpnUp.not() && VpnRuntime.state == ConnectionState.Connected)
        super.onDestroy()
    }

    private fun startTunnel() {
        if (running.get()) return
        VpnRuntime.state = ConnectionState.Connecting
        VpnRuntime.failure = null
        startForeground(NOTIFICATION_ID, notification(connecting = true))
        thread(name = "skynet-vpn-start") {
            try {
                if (!EngineNative.loaded) throw IllegalStateException(TunnelFailure.Engine.message)
                val payload = VpnRuntime.pendingPayload ?: throw IllegalStateException(TunnelFailure.Startup.message)
                handle = EngineNative.open(payload)
                if (handle == 0L) throw IllegalStateException(TunnelFailure.Unsupported.message)
                if (EngineNative.healthy(handle) != 1) throw IllegalStateException(TunnelFailure.Unavailable.message)
                val builder = Builder()
                    .setSession("skynet")
                    .setMtu(1400)
                    .addAddress("198.18.0.1", 24)
                    .addRoute("0.0.0.0", 0)
                    .addAddress("fd00:198:18::1", 64)
                    .addRoute("::", 0)
                    .addDnsServer("198.18.0.2")
                    .setBlocking(true)
                try {
                    builder.addDisallowedApplication(packageName)
                } catch (_: Exception) {
                }
                val established = builder.establish() ?: throw IllegalStateException(TunnelFailure.Startup.message)
                tun = established
                running.set(true)
                VpnRuntime.handle = handle
                VpnRuntime.connectedAtMillis = System.currentTimeMillis()
                VpnRuntime.state = ConnectionState.Connected
                VpnRuntime.systemVpnUp = true
                startForeground(NOTIFICATION_ID, notification(connecting = false))
                startPacketLoop(established)
                startHealthLoop()
            } catch (e: Exception) {
                val failure = when (e.message) {
                    TunnelFailure.Unsupported.message -> TunnelFailure.Unsupported
                    TunnelFailure.Unavailable.message -> TunnelFailure.Unavailable
                    TunnelFailure.Engine.message -> TunnelFailure.Engine
                    else -> TunnelFailure.Startup
                }
                stopTunnel(failure, failed = true)
                stopSelf()
            }
        }
    }

    private fun startPacketLoop(pfd: ParcelFileDescriptor) {
        val input = FileInputStream(pfd.fileDescriptor)
        val output = FileOutputStream(pfd.fileDescriptor)
        reader = thread(name = "skynet-vpn-read") {
            val buffer = ByteArray(32767)
            try {
                while (running.get()) {
                    val n = input.read(buffer)
                    if (n > 0) EngineNative.push(handle, buffer.copyOf(n))
                    else if (n < 0) break
                }
            } catch (_: Exception) {
            } finally {
                if (running.get()) stopTunnel(TunnelFailure.PacketIO, failed = true)
            }
        }
        writer = thread(name = "skynet-vpn-write") {
            try {
                while (running.get()) {
                    val packet = EngineNative.pull(handle)
                    if (packet != null && packet.isNotEmpty()) {
                        output.write(packet)
                    } else if (running.get()) {
                        Thread.sleep(8)
                    }
                }
            } catch (_: Exception) {
                if (running.get()) stopTunnel(TunnelFailure.PacketIO, failed = true)
            }
        }
    }

    private fun startHealthLoop() {
        thread(name = "skynet-vpn-health") {
            while (running.get()) {
                try {
                    Thread.sleep(60_000)
                } catch (_: InterruptedException) {
                    break
                }
                if (!running.get()) break
                if (handle == 0L || EngineNative.healthy(handle) != 1) {
                    stopTunnel(TunnelFailure.Unavailable, failed = true)
                    stopSelf()
                    break
                }
            }
        }
    }

    private fun stopTunnel(reason: TunnelFailure, failed: Boolean) {
        running.set(false)
        VpnRuntime.systemVpnUp = false
        try { tun?.close() } catch (_: Exception) {}
        tun = null
        val closingHandle = handle
        handle = 0
        if (closingHandle != 0L) {
            // onStartCommand and onDestroy share the activity's main looper.
            // The generation-specific handle remains safe across a reconnect.
            thread(name = "skynet-vpn-close") {
                try { EngineNative.close(closingHandle) } catch (_: Exception) {}
            }
        }
        VpnRuntime.handle = 0
        VpnRuntime.connectedAtMillis = null
        VpnRuntime.pendingPayload = null
        if (failed) {
            VpnRuntime.failure = reason
            VpnRuntime.state = ConnectionState.Failed
        } else {
            VpnRuntime.failure = null
            VpnRuntime.state = ConnectionState.Disconnected
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    private fun notification(connecting: Boolean): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, getString(R.string.vpn_channel), NotificationManager.IMPORTANCE_LOW)
            )
        }
        val pending = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        return builder
            .setContentTitle("skynet")
            .setContentText(getString(if (connecting) R.string.vpn_connecting else R.string.vpn_connected))
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(pending)
            .setOngoing(true)
            .build()
    }

    companion object {
        const val ACTION_STOP = "app.skynet.STOP"
        private const val CHANNEL = "skynet.vpn"
        private const val NOTIFICATION_ID = 18
    }
}

object VpnRuntime {
    @Volatile var state: ConnectionState = ConnectionState.Disconnected
    @Volatile var failure: TunnelFailure? = null
    @Volatile var connectedAtMillis: Long? = null
    @Volatile var pendingPayload: String? = null
    @Volatile var handle: Long = 0
    @Volatile var systemVpnUp: Boolean = false
}
