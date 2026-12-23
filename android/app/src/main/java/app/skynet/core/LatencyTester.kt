package app.skynet.core

import java.net.InetSocketAddress
import java.net.Socket

fun interface LatencyTesting {
    suspend fun test(node: ProxyNode, method: LatencyTestMethod, testURL: String, timeout: Double): LatencyStatus
}

class NetworkLatencyTester : LatencyTesting {
    override suspend fun test(
        node: ProxyNode,
        method: LatencyTestMethod,
        testURL: String,
        timeout: Double
    ): LatencyStatus {
        val clamped = timeout.coerceIn(0.2, 15.0)
        if (method != LatencyTestMethod.TCP) return LatencyStatus.Failed("Only TCP reachability is supported")
        return testTCPHandshake(node.host, node.port, clamped)
    }

    fun testTCPHandshake(host: String, port: Int, timeout: Double): LatencyStatus {
        if (host.isEmpty() || port !in 1..65535) return LatencyStatus.Failed("Invalid host or port")
        val start = System.nanoTime()
        return try {
            Socket().use { socket ->
                socket.connect(InetSocketAddress(host, port), (timeout * 1000).toInt())
            }
            val ms = maxOf(1, ((System.nanoTime() - start) / 1_000_000).toInt())
            LatencyStatus.Reachable(ms)
        } catch (e: java.net.SocketTimeoutException) {
            LatencyStatus.Timeout
        } catch (e: Exception) {
            LatencyStatus.Failed(e.message ?: "failed")
        }
    }
}
