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
    public private(set) var changingConnection = false
    public private(set) var hasTelemetry = false
    private var lastSample: Date?
    private var clearedThrough = 0
    private var sampleSequence = 0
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
        tunnelController: TunnelControlling? = nil,
        subscriptionFetcher: SubscriptionFetching = URLSessionSubscriptionFetcher(),
        telemetryIntervalNanos: UInt64 = 1_000_000_000
    ) {
        self.storageURL = storageURL
        self.ruleEngine = ruleEngine
        self.latencyTester = latencyTester
        self.tunnelController = tunnelController ?? SystemTunnelController()
        self.subscriptionFetcher = subscriptionFetcher
        self.telemetryIntervalNanos = telemetryIntervalNanos

        if let storageURL, let loaded = SkyRocketStore.loadSnapshot(from: storageURL) {
            let nodes = loaded.version == 1 ? loaded.nodes.filter { !$0.isLegacyExample } : loaded.nodes
            self.nodes = nodes
            self.subscriptions = loaded.subscriptions
            self.selectedNodeId = nodes.first { $0.id == loaded.selectedNodeId }?.id ?? nodes.first?.id
            self.routingMode = loaded.routingMode
            self.rules = loaded.rules.isEmpty ? ConfigParser.defaultRules : loaded.rules
            self.settings = loaded.settings
        } else {
            self.nodes = []
            self.subscriptions = []
            self.selectedNodeId = nil
            self.routingMode = .config
            self.rules = ConfigParser.defaultRules
            self.settings = AppSettings()
        }

        settings.latencyTestMethod = .tcp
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
            version: 2,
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
            #if os(iOS)
            try data.write(to: storageURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: storageURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
            #endif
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

    public func observeTunnel() async {
        guard telemetryTask == nil, !changingConnection else { return }
        changingConnection = true
        do {
            try await tunnelController.restore()
            changingConnection = false
            refreshTunnel()
            if settings.autoConnect && connectionState == .disconnected { await connect() }
        } catch {
            changingConnection = false
            lastErrorMessage = error.localizedDescription
        }
        let interval = telemetryIntervalNanos
        telemetryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                guard let self, !Task.isCancelled else { break }
                self.refreshTunnel()
            }
        }
    }

    public func toggleConnection() async {
        if connectionState.isActive { await disconnect() } else { await connect() }
    }

    public func connect() async {
        guard !changingConnection, connectionState == .disconnected || connectionState == .failed else { return }
        guard let node = selectedNode else {
            fail("Add or select a proxy node before connecting.")
            return
        }
        changingConnection = true
        defer { changingConnection = false }
        lastErrorMessage = nil
        resetStats()
        connectionState = .connecting
        do {
            try await tunnelController.start(configuration: .init(node: node, dnsConfig: settings.dnsConfig))
            guard tunnelController.state == .connected else { throw TunnelFailure.startup }
            changingConnection = false
            refreshTunnel()
        } catch { fail(error.localizedDescription) }
    }

    public func disconnect() async {
        guard !changingConnection, connectionState != .disconnected else { return }
        changingConnection = true
        connectionState = .disconnecting
        defer { changingConnection = false }
        do {
            try await tunnelController.stop()
            changingConnection = false
            refreshTunnel()
        } catch {
            lastErrorMessage = error.localizedDescription
            connectionState = tunnelController.state
        }
    }

    private func fail(_ message: String) {
        lastErrorMessage = message
        connectionState = .failed
        stopRates()
    }

    private func stopRates() {
        connectedSince = nil
        uptimeSeconds = 0
        lastSample = nil
        trafficStats.uploadBytesPerSec = 0
        trafficStats.downloadBytesPerSec = 0
        trafficStats.activeConnections = 0
    }

    private func resetStats() {
        stopRates()
        hasTelemetry = false
        trafficStats = TrafficStats()
        connectionLogs = []
        clearedThrough = 0
    }

    public func refreshTunnel() {
        guard !changingConnection else { return }
        let state = tunnelController.state
        if state == .disconnected && (connectionState == .failed || connectionState == .disconnected) { return }
        if state != .connected {
            if state == .disconnected, let error = tunnelController.failure {
                fail(error.localizedDescription)
                return
            }
            connectionState = state
            stopRates()
            return
        }
        if connectionState != .connected || connectedSince != tunnelController.connectedDate {
            resetStats()
            connectedSince = tunnelController.connectedDate
            lastErrorMessage = nil
        }
        connectionState = .connected
        uptimeSeconds = connectedSince.map { max(0, -$0.timeIntervalSinceNow) } ?? 0
        if let lastSample, -lastSample.timeIntervalSinceNow > 4 { receiveTelemetry(nil) }
        sampleSequence += 1
        let request = sampleSequence
        tunnelController.snapshot { [weak self] data in
            guard let self, self.connectionState == .connected, self.sampleSequence == request else { return }
            self.receiveTelemetry(data)
        }
    }

    // The CLI and live provider both feed this exact Data source.
    public func receiveTelemetry(_ data: Data?) {
        guard let data, let sample = try? JSONDecoder().decode(ForwardingSnapshot.self, from: data) else {
            hasTelemetry = false
            trafficStats.uploadBytesPerSec = 0
            trafficStats.downloadBytesPerSec = 0
            return
        }
        let now = Date()
        let elapsed = lastSample.map { now.timeIntervalSince($0) } ?? 0
        func rate(_ new: Int64, _ old: Int64) -> Int64 {
            elapsed > 0 ? Int64(max(0, Double(new - old) / elapsed)) : 0
        }
        trafficStats = TrafficStats(
            uploadBytesPerSec: rate(sample.up, trafficStats.totalUploadBytes),
            downloadBytesPerSec: rate(sample.down, trafficStats.totalDownloadBytes),
            totalUploadBytes: sample.up, totalDownloadBytes: sample.down,
            activeConnections: sample.active, totalRequests: sample.total, rejectedRequests: sample.blocked
        )
        lastSample = now
        hasTelemetry = true
        connectionLogs = sample.recent.filter { $0.id > clearedThrough }
    }

    public func clearLogs() {
        clearedThrough = trafficStats.totalRequests
        connectionLogs.removeAll()
    }

    public func selectNode(_ node: ProxyNode) {
        guard !changingConnection, !connectionState.isActive else { return }
        selectedNodeId = node.id
        save()
    }

    public func setRoutingMode(_ mode: RoutingMode) {
        routingMode = mode
        save()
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
    }

    public func updateRule(_ rule: RoutingRule) {
        guard let idx = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[idx] = rule
        save()
    }

    public func toggleRule(_ rule: RoutingRule) {
        guard let idx = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[idx].isEnabled.toggle()
        save()
    }

    public func deleteRules(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) {
            if rules.indices.contains(index) {
                rules.remove(at: index)
            }
        }
        save()
    }

    public func deleteRule(_ rule: RoutingRule) {
        rules.removeAll { $0.id == rule.id }
        save()
    }

    public func moveRules(from source: IndexSet, to destination: Int) {
        let moving = source.map { rules[$0] }
        for index in source.sorted(by: >) {
            rules.remove(at: index)
        }
        let adjustedDest = destination - source.filter { $0 < destination }.count
        rules.insert(contentsOf: moving, at: max(0, min(adjustedDest, rules.count)))
        save()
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
        return parsed.rules.count
    }

    public func resetRulesToDefault() {
        rules = ConfigParser.defaultRules
        save()
    }

    // MARK: - Backup Export / Import

    public func exportJSONBackup() throws -> String {
        try ConfigParser.exportJSON(snapshot: makeSnapshot())
    }

    public func importJSONBackup(_ rawJSON: String) throws {
        let snapshot = try ConfigParser.importJSON(rawJSON)
        nodes = snapshot.version == 1 ? snapshot.nodes.filter { !$0.isLegacyExample } : snapshot.nodes
        subscriptions = snapshot.subscriptions
        selectedNodeId = nodes.first { $0.id == snapshot.selectedNodeId }?.id ?? nodes.first?.id
        routingMode = snapshot.routingMode
        rules = snapshot.rules.isEmpty ? ConfigParser.defaultRules : snapshot.rules
        settings = snapshot.settings
        settings.latencyTestMethod = .tcp
        latencyStatuses = Dictionary(uniqueKeysWithValues: nodes.map {
            ($0.id, $0.latencyMs.map { .reachable(ms: $0) } ?? .untested)
        })
        save()
    }
}
