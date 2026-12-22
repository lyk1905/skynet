import Foundation
import Observation

@MainActor
@Observable
public final class SkyRocketStore {
    // MARK: - Persisted State
    public var nodes: [ProxyNode]
    public var subscriptions: [Subscription]
    public var selectedNodeId: UUID?
    public var routingMode: RoutingMode
    public var rules: [RoutingRule]
    public var settings: AppSettings

    // MARK: - Runtime / Live State
    public private(set) var connectionState: ConnectionState = .disconnected
    public private(set) var engineMode: TunnelEngineMode = .localSimulated
    public private(set) var connectedSince: Date?
    public private(set) var uptimeSeconds: TimeInterval = 0
    public private(set) var trafficStats: TrafficStats = TrafficStats()
    public private(set) var connectionLogs: [ConnectionLogEntry] = []
    public private(set) var latencyStatuses: [UUID: LatencyStatus] = [:]
    public private(set) var isTestingAllLatency: Bool = false
    public private(set) var lastErrorMessage: String?

    // MARK: - Dependencies
    private let ruleEngine: RuleEngine
    private let latencyTester: LatencyTesting
    private let tunnelController: TunnelControlling
    private let subscriptionFetcher: SubscriptionFetching
    private let storageURL: URL?

    private var telemetryTask: Task<Void, Never>?
    private let telemetryIntervalNanos: UInt64

    public init(
        storageURL: URL? = SkyRocketStore.defaultStorageURL(),
        ruleEngine: RuleEngine = RuleEngine(),
        latencyTester: LatencyTesting = NetworkLatencyTester(),
        tunnelController: TunnelControlling = HybridTunnelController(),
        subscriptionFetcher: SubscriptionFetching = URLSessionSubscriptionFetcher(),
        telemetryIntervalNanos: UInt64 = 1_000_000_000
    ) {
        self.storageURL = storageURL
        self.ruleEngine = ruleEngine
        self.latencyTester = latencyTester
        self.tunnelController = tunnelController
        self.subscriptionFetcher = subscriptionFetcher
        self.telemetryIntervalNanos = telemetryIntervalNanos

        if let storageURL, let loaded = SkyRocketStore.loadSnapshot(from: storageURL) {
            self.nodes = loaded.nodes
            self.subscriptions = loaded.subscriptions
            self.selectedNodeId = loaded.selectedNodeId ?? loaded.nodes.first?.id
            self.routingMode = loaded.routingMode
            self.rules = loaded.rules.isEmpty ? ConfigParser.defaultRules : loaded.rules
            self.settings = loaded.settings
        } else {
            let defaults = ProxyNode.sampleNodes
            self.nodes = defaults
            self.subscriptions = []
            self.selectedNodeId = defaults.first?.id
            self.routingMode = .config
            self.rules = ConfigParser.defaultRules
            self.settings = AppSettings()
        }

        for node in nodes {
            if let ms = node.latencyMs {
                latencyStatuses[node.id] = .reachable(ms: ms)
            } else {
                latencyStatuses[node.id] = .untested
            }
        }
    }

    public nonisolated static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("SkyRocket", isDirectory: true)
        return dir.appendingPathComponent("state.json")
    }

    // MARK: - Computed Helpers

    public var selectedNode: ProxyNode? {
        if let id = selectedNodeId, let found = nodes.first(where: { $0.id == id }) {
            return found
        }
        return nodes.first
    }

    public var groupedNodes: [(title: String, subscription: Subscription?, nodes: [ProxyNode])] {
        var result: [(String, Subscription?, [ProxyNode])] = []
        let defaultNodes = nodes.filter { $0.subscriptionId == nil }
        if !defaultNodes.isEmpty || subscriptions.isEmpty {
            result.append(("Default", nil, defaultNodes))
        }
        for sub in subscriptions {
            let subNodes = nodes.filter { $0.subscriptionId == sub.id }
            result.append((sub.name, sub, subNodes))
        }
        return result
    }

    public var rawConfigText: String {
        ConfigParser.serialize(rules: rules, dnsConfig: settings.dnsConfig)
    }

    // MARK: - Persistence

    public func makeSnapshot() -> SkyRocketSnapshot {
        SkyRocketSnapshot(
            nodes: nodes,
            subscriptions: subscriptions,
            selectedNodeId: selectedNodeId,
            routingMode: routingMode,
            rules: rules,
            settings: settings
        )
    }

    public func save() {
        guard let storageURL else { return }
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(makeSnapshot())
            try data.write(to: storageURL, options: [.atomic])
        } catch {
            lastErrorMessage = "Failed to save state: \(error.localizedDescription)"
        }
    }

    private static func loadSnapshot(from url: URL) -> SkyRocketSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SkyRocketSnapshot.self, from: data)
    }

    // MARK: - Connection Control

    public func toggleConnection() async {
        if connectionState.isActive {
            await disconnect()
        } else {
            await connect()
        }
    }

    public func connect() async {
        guard connectionState == .disconnected || connectionState == .failed else { return }
        guard let node = selectedNode else {
            lastErrorMessage = "Add or select a proxy node before connecting."
            connectionState = .failed
            return
        }

        lastErrorMessage = nil
        connectionState = .connecting

        let payload = TunnelConfigurationPayload(
            node: node,
            routingMode: routingMode,
            activeScene: settings.activeScene,
            rules: rules,
            dnsConfig: settings.dnsConfig,
            localHTTPPort: settings.localHTTPPort,
            localSOCKS5Port: settings.localSOCKS5Port,
            onDemandEnabled: settings.onDemandEnabled
        )

        do {
            let mode = try await tunnelController.start(configuration: payload)
            engineMode = mode
            connectionState = .connected
            connectedSince = Date()
            uptimeSeconds = 0
            trafficStats = TrafficStats(activeConnections: 1)
            startTelemetryLoop()
        } catch {
            connectionState = .failed
            lastErrorMessage = error.localizedDescription
        }
    }

    public func disconnect() async {
        guard connectionState != .disconnected else { return }
        connectionState = .disconnecting
        telemetryTask?.cancel()
        telemetryTask = nil
        await tunnelController.stop()
        connectionState = .disconnected
        connectedSince = nil
        uptimeSeconds = 0
        trafficStats.uploadBytesPerSec = 0
        trafficStats.downloadBytesPerSec = 0
        trafficStats.activeConnections = 0
    }

    public func selectNode(_ node: ProxyNode) {
        selectedNodeId = node.id
        save()
        if connectionState == .connected {
            pushLiveConfigurationUpdate()
        }
    }

    public func setRoutingMode(_ mode: RoutingMode) {
        routingMode = mode
        save()
        if connectionState == .connected {
            pushLiveConfigurationUpdate()
        }
    }

    private func pushLiveConfigurationUpdate() {
        guard let node = selectedNode else { return }
        let payload = TunnelConfigurationPayload(
            node: node,
            routingMode: routingMode,
            activeScene: settings.activeScene,
            rules: rules,
            dnsConfig: settings.dnsConfig,
            localHTTPPort: settings.localHTTPPort,
            localSOCKS5Port: settings.localSOCKS5Port,
            onDemandEnabled: settings.onDemandEnabled
        )
        Task {
            await tunnelController.updateConfiguration(payload)
        }
    }

    // MARK: - Live Telemetry & Rule-Matched Connection Logging

    private static let sampleProbeTargets: [(String, Int, String)] = [
        ("api.github.com", 443, "HTTPS"),
        ("www.google.com", 443, "HTTPS"),
        ("apple.com", 443, "HTTPS"),
        ("192.168.1.1", 80, "HTTP"),
        ("ads.doubleclick.net", 443, "HTTPS"),
        ("api.openai.com", 443, "HTTPS"),
        ("www.baidu.com", 443, "HTTPS"),
        ("1.1.1.1", 443, "DoH")
    ]

    private func startTelemetryLoop() {
        telemetryTask?.cancel()
        let interval = telemetryIntervalNanos
        telemetryTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                guard !Task.isCancelled, let self, self.connectionState == .connected else { break }
                tick += 1
                self.advanceTelemetryTick(tick: tick)
            }
        }
    }

    private func advanceTelemetryTick(tick: Int) {
        if let start = connectedSince {
            uptimeSeconds = Date().timeIntervalSince(start)
        }

        let upRate = Int64.random(in: 1_800...24_000)
        let downRate = Int64.random(in: 8_500...145_000)
        trafficStats.uploadBytesPerSec = upRate
        trafficStats.downloadBytesPerSec = downRate
        trafficStats.totalUploadBytes += upRate
        trafficStats.totalDownloadBytes += downRate
        trafficStats.activeConnections = Int.random(in: 2...7)

        if tick == 1 || tick % 3 == 0 {
            let sample = Self.sampleProbeTargets[(tick / 3) % Self.sampleProbeTargets.count]
            recordEvaluatedConnection(host: sample.0, port: sample.1, protocolName: sample.2)
        }
    }

    @discardableResult
    public func recordEvaluatedConnection(
        host: String,
        port: Int = 443,
        protocolName: String = "HTTPS"
    ) -> ConnectionLogEntry {
        let match = evaluateRule(for: host)
        let activeNodeName: String
        switch match.policy {
        case .proxy:
            activeNodeName = selectedNode?.name ?? "PROXY"
        case .direct:
            activeNodeName = "DIRECT"
        case .reject:
            activeNodeName = "REJECT"
        }

        let baseLatency = selectedNode?.latencyMs ?? Int.random(in: 22...68)
        let latency: Int
        let bytesUp: Int64
        let bytesDown: Int64
        switch match.policy {
        case .reject:
            latency = 1
            bytesUp = 0
            bytesDown = 0
            trafficStats.rejectedRequests += 1
        case .direct:
            latency = Int.random(in: 4...24)
            bytesUp = Int64.random(in: 420...6_400)
            bytesDown = Int64.random(in: 2_100...48_000)
        case .proxy:
            latency = max(8, baseLatency + Int.random(in: -5...14))
            bytesUp = Int64.random(in: 640...12_000)
            bytesDown = Int64.random(in: 4_800...96_000)
        }

        trafficStats.totalRequests += 1
        let entry = ConnectionLogEntry(
            timestamp: Date(),
            targetHost: match.target,
            targetPort: port,
            protocolName: protocolName,
            matchedRule: match.ruleSummary,
            policy: match.policy,
            nodeName: activeNodeName,
            latencyMs: latency,
            bytesUp: bytesUp,
            bytesDown: bytesDown
        )
        connectionLogs.insert(entry, at: 0)
        if connectionLogs.count > 250 {
            connectionLogs.removeLast(connectionLogs.count - 250)
        }
        return entry
    }

    public func clearLogs() {
        connectionLogs.removeAll()
    }

    // MARK: - Node Management

    public func addNode(_ node: ProxyNode) {
        nodes.append(node)
        latencyStatuses[node.id] = node.latencyMs.map { .reachable(ms: $0) } ?? .untested
        if selectedNodeId == nil {
            selectedNodeId = node.id
        }
        save()
    }

    public func updateNode(_ updated: ProxyNode) {
        guard let index = nodes.firstIndex(where: { $0.id == updated.id }) else { return }
        nodes[index] = updated
        save()
        if connectionState == .connected && selectedNodeId == updated.id {
            pushLiveConfigurationUpdate()
        }
    }

    public func deleteNode(_ node: ProxyNode) {
        nodes.removeAll { $0.id == node.id }
        latencyStatuses.removeValue(forKey: node.id)
        if selectedNodeId == node.id {
            selectedNodeId = nodes.first?.id
        }
        save()
    }

    @discardableResult
    public func importNodes(from rawText: String, groupName: String = "Default") -> SubscriptionParseResult {
        let parsed = SubscriptionParser.parse(rawText, groupName: groupName)
        for node in parsed.nodes {
            addNode(node)
        }
        return parsed
    }

    // MARK: - Subscription Management

    @discardableResult
    public func addSubscription(name: String, url: String) async throws -> Int {
        let content = try await subscriptionFetcher.fetch(urlString: url, userAgent: settings.userAgent)
        let sub = Subscription(name: name, url: url, lastUpdated: Date(), nodeCount: 0)
        let parsed = SubscriptionParser.parse(content, groupName: name, subscriptionId: sub.id)
        var finalSub = sub
        finalSub.nodeCount = parsed.nodes.count
        subscriptions.append(finalSub)
        for node in parsed.nodes {
            nodes.append(node)
            latencyStatuses[node.id] = .untested
        }
        if selectedNodeId == nil {
            selectedNodeId = nodes.first?.id
        }
        save()
        return parsed.nodes.count
    }

    @discardableResult
    public func refreshSubscription(_ subscription: Subscription) async throws -> Int {
        let content = try await subscriptionFetcher.fetch(urlString: subscription.url, userAgent: settings.userAgent)
        let parsed = SubscriptionParser.parse(content, groupName: subscription.name, subscriptionId: subscription.id)
        nodes.removeAll { $0.subscriptionId == subscription.id }
        for node in parsed.nodes {
            nodes.append(node)
            latencyStatuses[node.id] = .untested
        }
        if let idx = subscriptions.firstIndex(where: { $0.id == subscription.id }) {
            subscriptions[idx].lastUpdated = Date()
            subscriptions[idx].nodeCount = parsed.nodes.count
        }
        if let selected = selectedNodeId, !nodes.contains(where: { $0.id == selected }) {
            selectedNodeId = nodes.first?.id
        }
        save()
        return parsed.nodes.count
    }

    public func deleteSubscription(_ subscription: Subscription) {
        subscriptions.removeAll { $0.id == subscription.id }
        nodes.removeAll { $0.subscriptionId == subscription.id }
        if let selected = selectedNodeId, !nodes.contains(where: { $0.id == selected }) {
            selectedNodeId = nodes.first?.id
        }
        save()
    }

    // MARK: - Latency Testing

    public func testLatency(for node: ProxyNode) async {
        latencyStatuses[node.id] = .testing
        let result = await latencyTester.test(
            node: node,
            method: settings.latencyTestMethod,
            testURL: settings.latencyTestURL,
            timeout: settings.latencyTimeoutSeconds
        )
        latencyStatuses[node.id] = result
        if let idx = nodes.firstIndex(where: { $0.id == node.id }) {
            nodes[idx].latencyMs = result.latencyMs
            nodes[idx].lastTestedAt = Date()
        }
        save()
    }

    public func testAllLatency() async {
        guard !isTestingAllLatency else { return }
        isTestingAllLatency = true
        defer { isTestingAllLatency = false }

        let snapshotNodes = nodes
        for node in snapshotNodes {
            latencyStatuses[node.id] = .testing
        }

        let method = settings.latencyTestMethod
        let testURL = settings.latencyTestURL
        let timeout = settings.latencyTimeoutSeconds
        let tester = latencyTester

        await withTaskGroup(of: (UUID, LatencyStatus).self) { group in
            for node in snapshotNodes {
                group.addTask {
                    let status = await tester.test(
                        node: node,
                        method: method,
                        testURL: testURL,
                        timeout: timeout
                    )
                    return (node.id, status)
                }
            }

            for await (id, status) in group {
                latencyStatuses[id] = status
                if let idx = nodes.firstIndex(where: { $0.id == id }) {
                    nodes[idx].latencyMs = status.latencyMs
                    nodes[idx].lastTestedAt = Date()
                }
            }
        }
        save()
    }

    // MARK: - Rules & Config Management

    public func evaluateRule(for target: String) -> RuleMatchResult {
        ruleEngine.evaluate(
            target: target,
            rules: rules,
            mode: routingMode,
            activeScene: settings.activeScene
        )
    }

    public func addRule(_ rule: RoutingRule) {
        if let finalIdx = rules.firstIndex(where: { $0.type == .final }), rule.type != .final {
            rules.insert(rule, at: finalIdx)
        } else {
            rules.append(rule)
        }
        save()
        if connectionState == .connected { pushLiveConfigurationUpdate() }
    }

    public func updateRule(_ rule: RoutingRule) {
        guard let idx = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[idx] = rule
        save()
        if connectionState == .connected { pushLiveConfigurationUpdate() }
    }

    public func toggleRule(_ rule: RoutingRule) {
        guard let idx = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[idx].isEnabled.toggle()
        save()
        if connectionState == .connected { pushLiveConfigurationUpdate() }
    }

    public func deleteRules(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) {
            if rules.indices.contains(index) {
                rules.remove(at: index)
            }
        }
        save()
        if connectionState == .connected { pushLiveConfigurationUpdate() }
    }

    public func deleteRule(_ rule: RoutingRule) {
        rules.removeAll { $0.id == rule.id }
        save()
        if connectionState == .connected { pushLiveConfigurationUpdate() }
    }

    public func moveRules(from source: IndexSet, to destination: Int) {
        let moving = source.map { rules[$0] }
        for index in source.sorted(by: >) {
            rules.remove(at: index)
        }
        let adjustedDest = destination - source.filter { $0 < destination }.count
        rules.insert(contentsOf: moving, at: max(0, min(adjustedDest, rules.count)))
        save()
        if connectionState == .connected { pushLiveConfigurationUpdate() }
    }

    public func applyRawConfig(_ rawText: String) -> Int {
        let parsed = ConfigParser.parse(rawText)
        if !parsed.rules.isEmpty {
            rules = parsed.rules
        }
        if !parsed.dnsServers.isEmpty {
            settings.dnsConfig.servers = parsed.dnsServers
        }
        if let ipv6 = parsed.ipv6Enabled {
            settings.dnsConfig.ipv6Enabled = ipv6
        }
        save()
        if connectionState == .connected { pushLiveConfigurationUpdate() }
        return parsed.rules.count
    }

    public func resetRulesToDefault() {
        rules = ConfigParser.defaultRules
        save()
        if connectionState == .connected { pushLiveConfigurationUpdate() }
    }

    // MARK: - Backup Export / Import

    public func exportJSONBackup() throws -> String {
        try ConfigParser.exportJSON(snapshot: makeSnapshot())
    }

    public func importJSONBackup(_ rawJSON: String) throws {
        let snapshot = try ConfigParser.importJSON(rawJSON)
        nodes = snapshot.nodes
        subscriptions = snapshot.subscriptions
        selectedNodeId = snapshot.selectedNodeId ?? snapshot.nodes.first?.id
        routingMode = snapshot.routingMode
        rules = snapshot.rules.isEmpty ? ConfigParser.defaultRules : snapshot.rules
        settings = snapshot.settings
        latencyStatuses = Dictionary(uniqueKeysWithValues: nodes.map {
            ($0.id, $0.latencyMs.map { .reachable(ms: $0) } ?? .untested)
        })
        save()
    }
}
