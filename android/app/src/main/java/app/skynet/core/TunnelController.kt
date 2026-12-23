package app.skynet.core

interface TunnelControlling {
    val state: ConnectionState
    val connectedDateMillis: Long?
    val failure: TunnelFailure?
    suspend fun restore()
    suspend fun start(configuration: TunnelConfigurationPayload)
    suspend fun stop()
    fun snapshot(): String?
}

class UnavailableTunnelController(
    private val reason: TunnelFailure = TunnelFailure.Startup
) : TunnelControlling {
    override val state: ConnectionState = ConnectionState.Disconnected
    override val connectedDateMillis: Long? = null
    override val failure: TunnelFailure = reason
    override suspend fun restore() {}
    override suspend fun start(configuration: TunnelConfigurationPayload) {
        throw IllegalStateException(reason.message)
    }
    override suspend fun stop() {}
    override fun snapshot(): String? = null
}
