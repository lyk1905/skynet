package app.skynet.vpn

object EngineNative {
    @Volatile
    var loaded: Boolean = false
        private set

    init {
        loaded = try {
            System.loadLibrary("skyengine")
            System.loadLibrary("skynetjni")
            true
        } catch (_: Throwable) {
            false
        }
    }

    external fun open(payload: String): Long
    external fun healthy(handle: Long): Int
    external fun push(handle: Long, packet: ByteArray)
    external fun pull(handle: Long): ByteArray?
    external fun snapshot(handle: Long): String?
    external fun close(handle: Long)
}
