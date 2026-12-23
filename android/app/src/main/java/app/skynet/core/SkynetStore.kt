package app.skynet.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.util.concurrent.atomic.AtomicInteger

data class NodeGroup(
    val title: String,
    val subscription: Subscription?,
    val nodes: List<ProxyNode>
)

data class StoreState(
    val nodes: List<ProxyNode> = emptyList(),
    val subscriptions: List<Subscription> = emptyList(),
    val selectedNodeId: String? = null,
    val routingMode: RoutingMode = RoutingMode.Config,
    val rules: List<RoutingRule> = ConfigParser.defaultRules,
    val settings: AppSettings = AppSettings(),
    val connectionState: ConnectionState = ConnectionState.Disconnected,
    val changingConnection: Boolean = false,
    val hasTelemetry: Boolean = false,
    val connectedSinceMillis: Long? = null,
    val uptimeSeconds: Long = 0,
    val trafficStats: TrafficStats = TrafficStats(),
    val connectionLogs: List<ConnectionLogEntry> = emptyList(),
    val latencyStatuses: Map<String, LatencyStatus> = emptyMap(),
    val isTestingAllLatency: Boolean = false,
    val lastErrorMessage: String? = null
) {
    val selectedNode: ProxyNode?
        get() = nodes.firstOrNull { it.id == selectedNodeId } ?: nodes.firstOrNull()

    val groupedNodes: List<NodeGroup>
        get() {
            val result = mutableListOf<NodeGroup>()
            val grouped = nodes.groupBy { it.subscriptionId }
            val defaultNodes = grouped[null].orEmpty()
            if (defaultNodes.isNotEmpty() || subscriptions.isEmpty()) {
                result += NodeGroup("Default", null, defaultNodes)
            }
            for (sub in subscriptions) {
                result += NodeGroup(sub.name, sub, grouped[sub.id].orEmpty())
            }
            return result
        }

    val rawConfigText: String
        get() = ConfigParser.serialize(rules, settings.dnsConfig)
}

class SkynetStore(
    private val storageFile: File?,
    private val tunnelController: TunnelControlling,
    private val latencyTester: LatencyTesting = NetworkLatencyTester(),
    private val subscriptionFetcher: SubscriptionFetching = HttpSubscriptionFetcher(),
    private val scope: CoroutineScope = CoroutineScope(Dispatchers.Main.immediate),
    private val telemetryIntervalMs: Long = 1_000
) {
    private val ruleEngine = RuleEngine()
    private val _state = MutableStateFlow(StoreState())
    val state: StateFlow<StoreState> = _state

    private var lastSampleMillis: Long? = null
    private var clearedThrough = 0
    private val tunnelMutex = Mutex()
    private var telemetryJob: Job? = null
    private var persistJob: Job? = null
    private val persistGeneration = AtomicInteger()
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    init {
        val loaded = storageFile?.takeIf { it.exists() }?.let {
            runCatching { ConfigParser.importJSON(it.readText()) }.getOrNull()
        }
        if (loaded != null) {
            val nodes = if (loaded.version == 1) loaded.nodes.filter { !it.isLegacyExample } else loaded.nodes
            _state.value = StoreState(
                nodes = nodes,
                subscriptions = loaded.subscriptions,
                selectedNodeId = nodes.firstOrNull { it.id == loaded.selectedNodeId }?.id ?: nodes.firstOrNull()?.id,
                routingMode = loaded.routingMode,
                rules = loaded.rules.ifEmpty { ConfigParser.defaultRules },
                settings = loaded.settings.copy(latencyTestMethod = LatencyTestMethod.TCP),
                latencyStatuses = nodes.associate { it.id to (it.latencyMs?.let { ms -> LatencyStatus.Reachable(ms) } ?: LatencyStatus.Untested) }
            )
        }
    }

    fun snapshot(): SkynetSnapshot {
        val s = _state.value
        return SkynetSnapshot(
            version = 2,
            nodes = s.nodes,
            subscriptions = s.subscriptions,
            selectedNodeId = s.selectedNodeId,
            routingMode = s.routingMode,
            rules = s.rules,
            settings = s.settings
        )
    }

    fun save() {
        persistGeneration.incrementAndGet()
        persistJob?.cancel()
        writeSnapshot()
    }

    fun persist() {
        val generation = persistGeneration.incrementAndGet()
        persistJob?.cancel()
        persistJob = ioScope.launch {
            delay(180)
            if (generation == persistGeneration.get()) writeSnapshot()
        }
    }

    private fun writeSnapshot() {
        val file = storageFile ?: return
        try {
            file.parentFile?.mkdirs()
            val payload = ConfigParser.json.encodeToString(snapshot())
            file.writeText(payload)
        } catch (e: Exception) {
            _state.update { it.copy(lastErrorMessage = "Failed to save state: ${e.message}") }
        }
    }

    // A refresh can enter both Binder and JNI. Serialize it with connection changes
    // without ever making the activity wait synchronously for that work.
    private suspend fun onTunnelWorker(block: suspend () -> Unit) = withContext(Dispatchers.IO) {
        tunnelMutex.withLock { block() }
    }

    suspend fun observeTunnel() = onTunnelWorker {
        if (telemetryJob != null) return@onTunnelWorker
        _state.update { it.copy(changingConnection = true) }
        try {
            tunnelController.restore()
            _state.update { it.copy(changingConnection = false) }
            refreshLocked()
            if (_state.value.settings.autoConnect && _state.value.connectionState == ConnectionState.Disconnected) {
                connectLocked()
            }
        } catch (e: Exception) {
            _state.update { it.copy(changingConnection = false, lastErrorMessage = e.message) }
        }
        telemetryJob = scope.launch {
            while (true) {
                delay(telemetryIntervalMs)
                refreshTunnel()
            }
        }
    }

    suspend fun toggleConnection() {
        if (_state.value.connectionState.isActive) disconnect() else connect()
    }

    suspend fun connect() = onTunnelWorker { connectLocked() }

    private suspend fun connectLocked() {
        val current = _state.value
        if (current.changingConnection) return
        if (current.connectionState != ConnectionState.Disconnected && current.connectionState != ConnectionState.Failed) return
        val node = current.selectedNode
        if (node == null) {
            fail("Add or select a proxy node before connecting.")
            return
        }
        _state.update { it.copy(changingConnection = true, lastErrorMessage = null, connectionState = ConnectionState.Connecting) }
        resetStats()
        try {
            tunnelController.start(TunnelConfigurationPayload(node = node, dnsConfig = current.settings.dnsConfig))
            if (tunnelController.state != ConnectionState.Connected) {
                throw IllegalStateException(tunnelController.failure?.message ?: TunnelFailure.Startup.message)
            }
            _state.update { it.copy(changingConnection = false) }
            refreshLocked()
        } catch (e: Exception) {
            _state.update { it.copy(changingConnection = false) }
            fail(e.message ?: TunnelFailure.Startup.message)
        }
    }

    suspend fun disconnect() = onTunnelWorker {
        val current = _state.value
        if (current.changingConnection || current.connectionState == ConnectionState.Disconnected) return@onTunnelWorker
        _state.update { it.copy(changingConnection = true, connectionState = ConnectionState.Disconnecting) }
        try {
            tunnelController.stop()
            _state.update { it.copy(changingConnection = false) }
            refreshLocked()
        } catch (e: Exception) {
            _state.update {
                it.copy(
                    changingConnection = false,
                    lastErrorMessage = e.message,
                    connectionState = tunnelController.state
                )
            }
        }
    }

    private fun fail(message: String) {
        _state.update {
            it.copy(
                lastErrorMessage = message,
                connectionState = ConnectionState.Failed,
                connectedSinceMillis = null,
                uptimeSeconds = 0,
                trafficStats = it.trafficStats.copy(uploadBytesPerSec = 0, downloadBytesPerSec = 0, activeConnections = 0)
            )
        }
        lastSampleMillis = null
    }

    private fun resetStats() {
        lastSampleMillis = null
        clearedThrough = 0
        _state.update {
            it.copy(
                hasTelemetry = false,
                connectedSinceMillis = null,
                uptimeSeconds = 0,
                trafficStats = TrafficStats(),
                connectionLogs = emptyList()
            )
        }
    }

    suspend fun refreshTunnel() = onTunnelWorker { refreshLocked() }

    private fun refreshLocked() {
        if (_state.value.changingConnection) return
        val tunnelState = tunnelController.state
        val current = _state.value.connectionState
        if (tunnelState == ConnectionState.Disconnected &&
            (current == ConnectionState.Failed || current == ConnectionState.Disconnected)
        ) return
        if (tunnelState != ConnectionState.Connected) {
            if (tunnelState == ConnectionState.Disconnected) {
                val error = tunnelController.failure
                if (error != null) {
                    fail(error.message)
                    return
                }
            }
            _state.update {
                it.copy(
                    connectionState = tunnelState,
                    connectedSinceMillis = null,
                    uptimeSeconds = 0,
                    trafficStats = it.trafficStats.copy(uploadBytesPerSec = 0, downloadBytesPerSec = 0, activeConnections = 0)
                )
            }
            lastSampleMillis = null
            return
        }
        val connectedSince = tunnelController.connectedDateMillis
        if (current != ConnectionState.Connected || _state.value.connectedSinceMillis != connectedSince) {
            resetStats()
            _state.update { it.copy(connectedSinceMillis = connectedSince, lastErrorMessage = null) }
        }
        val uptime = connectedSince?.let { maxOf(0, (System.currentTimeMillis() - it) / 1000) } ?: 0
        _state.update { it.copy(connectionState = ConnectionState.Connected, uptimeSeconds = uptime) }
        if (lastSampleMillis != null && System.currentTimeMillis() - lastSampleMillis!! > 4_000) {
            receiveTelemetry(null)
        }
        receiveTelemetry(tunnelController.snapshot())
    }

    fun receiveTelemetry(raw: String?) {
        if (raw.isNullOrBlank()) {
            _state.update {
                it.copy(
                    hasTelemetry = false,
                    trafficStats = it.trafficStats.copy(uploadBytesPerSec = 0, downloadBytesPerSec = 0)
                )
            }
            return
        }
        val sample = runCatching { ConfigParser.json.decodeFromString<ForwardingSnapshot>(raw) }.getOrNull()
        if (sample == null) {
            receiveTelemetry(null)
            return
        }
        val now = System.currentTimeMillis()
        val elapsed = lastSampleMillis?.let { (now - it) / 1000.0 } ?: 0.0
        fun rate(new: Long, old: Long) = if (elapsed > 0) maxOf(0, ((new - old) / elapsed).toLong()) else 0
        val previous = _state.value.trafficStats
        _state.update {
            it.copy(
                trafficStats = TrafficStats(
                    uploadBytesPerSec = rate(sample.up, previous.totalUploadBytes),
                    downloadBytesPerSec = rate(sample.down, previous.totalDownloadBytes),
                    totalUploadBytes = sample.up,
                    totalDownloadBytes = sample.down,
                    activeConnections = sample.active,
                    totalRequests = sample.total,
                    rejectedRequests = sample.blocked
                ),
                hasTelemetry = true,
                connectionLogs = sample.recent.filter { entry -> entry.id > clearedThrough }
            )
        }
        lastSampleMillis = now
    }

    fun clearLogs() {
        clearedThrough = _state.value.trafficStats.totalRequests
        _state.update { it.copy(connectionLogs = emptyList()) }
    }

    fun selectNode(node: ProxyNode) {
        val s = _state.value
        if (s.changingConnection || s.connectionState.isActive) return
        _state.update { it.copy(selectedNodeId = node.id) }
        persist()
    }

    fun setRoutingMode(mode: RoutingMode) {
        _state.update { it.copy(routingMode = mode) }
        persist()
    }

    fun updateSettings(transform: (AppSettings) -> AppSettings) {
        _state.update { it.copy(settings = transform(it.settings).copy(latencyTestMethod = LatencyTestMethod.TCP)) }
        persist()
    }

    fun addNode(node: ProxyNode) {
        _state.update {
            it.copy(
                nodes = it.nodes + node,
                selectedNodeId = it.selectedNodeId ?: node.id,
                latencyStatuses = it.latencyStatuses + (node.id to (node.latencyMs?.let { ms -> LatencyStatus.Reachable(ms) } ?: LatencyStatus.Untested))
            )
        }
        persist()
    }

    fun updateNode(updated: ProxyNode) {
        _state.update { it.copy(nodes = it.nodes.map { node -> if (node.id == updated.id) updated else node }) }
        persist()
    }

    fun deleteNode(node: ProxyNode) {
        _state.update {
            val nodes = it.nodes.filter { n -> n.id != node.id }
            it.copy(
                nodes = nodes,
                selectedNodeId = if (it.selectedNodeId == node.id) nodes.firstOrNull()?.id else it.selectedNodeId,
                latencyStatuses = it.latencyStatuses - node.id
            )
        }
        persist()
    }

    suspend fun importNodes(rawText: String, groupName: String = "Default"): SubscriptionParseResult = withContext(Dispatchers.Default) {
        val parsed = SubscriptionParser.parse(rawText, groupName)
        if (parsed.nodes.isEmpty()) return@withContext parsed
        _state.update {
            val nodes = it.nodes + parsed.nodes
            it.copy(
                nodes = nodes,
                selectedNodeId = it.selectedNodeId ?: nodes.firstOrNull()?.id,
                latencyStatuses = it.latencyStatuses + parsed.nodes.associate { node ->
                    node.id to (node.latencyMs?.let { ms -> LatencyStatus.Reachable(ms) } ?: LatencyStatus.Untested)
                }
            )
        }
        persist()
        parsed
    }

    suspend fun addSubscription(name: String, url: String): Int = withContext(Dispatchers.Default) {
        val content = subscriptionFetcher.fetch(url, _state.value.settings.userAgent)
        val sub = Subscription(name = name, url = url, lastUpdated = Instant.now().toString())
        val parsed = SubscriptionParser.parse(content, name, sub.id)
        _state.update {
            val nodes = it.nodes + parsed.nodes
            it.copy(
                subscriptions = it.subscriptions + sub.copy(nodeCount = parsed.nodes.size),
                nodes = nodes,
                selectedNodeId = it.selectedNodeId ?: nodes.firstOrNull()?.id,
                latencyStatuses = it.latencyStatuses + parsed.nodes.associate { node -> node.id to LatencyStatus.Untested }
            )
        }
        persist()
        parsed.nodes.size
    }

    suspend fun refreshSubscription(subscription: Subscription): Int = withContext(Dispatchers.Default) {
        val content = subscriptionFetcher.fetch(subscription.url, _state.value.settings.userAgent)
        val parsed = SubscriptionParser.parse(content, subscription.name, subscription.id)
        _state.update {
            val kept = it.nodes.filter { node -> node.subscriptionId != subscription.id }
            val nodes = kept + parsed.nodes
            it.copy(
                nodes = nodes,
                subscriptions = it.subscriptions.map { sub ->
                    if (sub.id == subscription.id) sub.copy(lastUpdated = Instant.now().toString(), nodeCount = parsed.nodes.size) else sub
                },
                selectedNodeId = if (nodes.any { node -> node.id == it.selectedNodeId }) it.selectedNodeId else nodes.firstOrNull()?.id
            )
        }
        persist()
        parsed.nodes.size
    }

    fun deleteSubscription(subscription: Subscription) {
        _state.update {
            val nodes = it.nodes.filter { node -> node.subscriptionId != subscription.id }
            it.copy(
                subscriptions = it.subscriptions.filter { sub -> sub.id != subscription.id },
                nodes = nodes,
                selectedNodeId = if (nodes.any { node -> node.id == it.selectedNodeId }) it.selectedNodeId else nodes.firstOrNull()?.id
            )
        }
        persist()
    }

    suspend fun testLatency(node: ProxyNode) = withContext(Dispatchers.IO) {
        _state.update { it.copy(latencyStatuses = it.latencyStatuses + (node.id to LatencyStatus.Testing)) }
        val result = latencyTester.test(node, LatencyTestMethod.TCP, _state.value.settings.latencyTestURL, _state.value.settings.latencyTimeoutSeconds)
        _state.update {
            it.copy(
                latencyStatuses = it.latencyStatuses + (node.id to result),
                nodes = it.nodes.map { n ->
                    if (n.id == node.id) n.copy(latencyMs = result.latencyMs, lastTestedAt = Instant.now().toString()) else n
                }
            )
        }
        persist()
    }

    suspend fun testAllLatency() {
        if (_state.value.isTestingAllLatency) return
        _state.update { it.copy(isTestingAllLatency = true) }
        try {
            for (node in _state.value.nodes) testLatency(node)
        } finally {
            _state.update { it.copy(isTestingAllLatency = false) }
        }
    }

    fun evaluateRule(target: String): RuleMatchResult {
        val s = _state.value
        return ruleEngine.evaluate(target, s.rules, s.routingMode, s.settings.activeScene)
    }

    fun addRule(rule: RoutingRule) {
        _state.update {
            val rules = it.rules.toMutableList()
            val finalIdx = rules.indexOfFirst { r -> r.type == RuleType.Final }
            if (finalIdx >= 0 && rule.type != RuleType.Final) rules.add(finalIdx, rule) else rules.add(rule)
            it.copy(rules = rules)
        }
        persist()
    }

    fun updateRule(rule: RoutingRule) {
        _state.update { it.copy(rules = it.rules.map { r -> if (r.id == rule.id) rule else r }) }
        persist()
    }

    fun toggleRule(rule: RoutingRule) {
        _state.update { it.copy(rules = it.rules.map { r -> if (r.id == rule.id) r.copy(isEnabled = !r.isEnabled) else r }) }
        persist()
    }

    fun deleteRule(rule: RoutingRule) {
        _state.update { it.copy(rules = it.rules.filter { r -> r.id != rule.id }) }
        persist()
    }

    fun applyRawConfig(rawText: String): Int {
        val parsed = ConfigParser.parse(rawText)
        _state.update {
            it.copy(
                rules = parsed.rules.ifEmpty { it.rules },
                settings = it.settings.copy(
                    dnsConfig = it.settings.dnsConfig.copy(
                        servers = parsed.dnsServers.ifEmpty { it.settings.dnsConfig.servers },
                        ipv6Enabled = parsed.ipv6Enabled ?: it.settings.dnsConfig.ipv6Enabled
                    )
                )
            )
        }
        persist()
        return parsed.rules.size
    }

    fun resetRulesToDefault() {
        _state.update { it.copy(rules = ConfigParser.defaultRules) }
        persist()
    }

    fun exportJSONBackup(): String = ConfigParser.exportJSON(snapshot())

    fun importJSONBackup(rawJSON: String) {
        val snapshot = ConfigParser.importJSON(rawJSON)
        val nodes = if (snapshot.version == 1) snapshot.nodes.filter { !it.isLegacyExample } else snapshot.nodes
        _state.update {
            it.copy(
                nodes = nodes,
                subscriptions = snapshot.subscriptions,
                selectedNodeId = nodes.firstOrNull { n -> n.id == snapshot.selectedNodeId }?.id ?: nodes.firstOrNull()?.id,
                routingMode = snapshot.routingMode,
                rules = snapshot.rules.ifEmpty { ConfigParser.defaultRules },
                settings = snapshot.settings.copy(latencyTestMethod = LatencyTestMethod.TCP),
                latencyStatuses = nodes.associate { n -> n.id to (n.latencyMs?.let { ms -> LatencyStatus.Reachable(ms) } ?: LatencyStatus.Untested) }
            )
        }
        persist()
    }
}

class HttpSubscriptionFetcher : SubscriptionFetching {
    override suspend fun fetch(urlString: String, userAgent: String): String = withContext(Dispatchers.IO) {
        val url = URL(urlString.trim())
        val connection = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 15_000
            setRequestProperty("User-Agent", userAgent)
        }
        try {
            val code = connection.responseCode
            if (code !in 200..299) throw ProxyURIError("HTTP $code")
            connection.inputStream.bufferedReader().readText()
        } finally {
            connection.disconnect()
        }
    }
}
