import Foundation
import NetworkExtension

public struct TunnelConfigurationPayload: Codable, Equatable, Sendable {
    public var node: ProxyNode
    public var routingMode: RoutingMode
    public var activeScene: ScenePreset
    public var rules: [RoutingRule]
    public var dnsConfig: DNSConfig
    public var localHTTPPort: Int
    public var localSOCKS5Port: Int
    public var onDemandEnabled: Bool

    public init(
        node: ProxyNode,
        routingMode: RoutingMode,
        activeScene: ScenePreset,
        rules: [RoutingRule],
        dnsConfig: DNSConfig,
        localHTTPPort: Int,
        localSOCKS5Port: Int,
        onDemandEnabled: Bool
    ) {
        self.node = node
        self.routingMode = routingMode
        self.activeScene = activeScene
        self.rules = rules
        self.dnsConfig = dnsConfig
        self.localHTTPPort = localHTTPPort
        self.localSOCKS5Port = localSOCKS5Port
        self.onDemandEnabled = onDemandEnabled
    }

    public func toProviderDictionary() -> [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return ["skyrocket_payload": data]
    }

    public static func fromProviderDictionary(_ dict: [String: Any]?) -> TunnelConfigurationPayload? {
        guard let data = dict?["skyrocket_payload"] as? Data else { return nil }
        return try? JSONDecoder().decode(TunnelConfigurationPayload.self, from: data)
    }
}

public protocol TunnelControlling: Sendable {
    func start(configuration: TunnelConfigurationPayload) async throws -> TunnelEngineMode
    func stop() async
    func updateConfiguration(_ configuration: TunnelConfigurationPayload) async
}

/// Attempts real `NETunnelProviderManager` when signed with NetworkExtension entitlements,
/// and seamlessly falls back to local/simulated tunnel control on iOS Simulator or unsigned macOS builds.
public actor HybridTunnelController: TunnelControlling {
    private let tunnelBundleIdentifier: String
    private let preferSystemExtension: Bool
    private var activeSystemManager: NETunnelProviderManager?
    private var activeMode: TunnelEngineMode = .localSimulated
    private var currentConfiguration: TunnelConfigurationPayload?

    public init(
        tunnelBundleIdentifier: String = "com.skyrocket.app.tunnel",
        preferSystemExtension: Bool = true
    ) {
        self.tunnelBundleIdentifier = tunnelBundleIdentifier
        self.preferSystemExtension = preferSystemExtension
    }

    public func start(configuration: TunnelConfigurationPayload) async throws -> TunnelEngineMode {
        currentConfiguration = configuration

        #if targetEnvironment(simulator)
        // iOS Simulator cannot host NEPacketTunnelProvider; fall back immediately.
        activeMode = .localSimulated
        return .localSimulated
        #else
        if preferSystemExtension {
            do {
                let manager = try await loadOrCreateManager(configuration: configuration)
                try manager.connection.startVPNTunnel()
                activeSystemManager = manager
                activeMode = .systemPacketTunnel
                return .systemPacketTunnel
            } catch {
                // Unsigned/ad-hoc macOS or missing NetworkExtension entitlement -> graceful local fallback
                activeSystemManager = nil
                activeMode = .localSimulated
                return .localSimulated
            }
        } else {
            activeMode = .localSimulated
            return .localSimulated
        }
        #endif
    }

    public func stop() async {
        if let manager = activeSystemManager {
            manager.connection.stopVPNTunnel()
            activeSystemManager = nil
        }
        currentConfiguration = nil
    }

    public func updateConfiguration(_ configuration: TunnelConfigurationPayload) async {
        currentConfiguration = configuration
        if let manager = activeSystemManager,
           let session = manager.connection as? NETunnelProviderSession,
           let data = try? JSONEncoder().encode(configuration) {
            try? session.sendProviderMessage(data) { _ in }
        }
    }

    #if !targetEnvironment(simulator)
    private func loadOrCreateManager(configuration: TunnelConfigurationPayload) async throws -> NETunnelProviderManager {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        let manager = managers.first(where: {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == tunnelBundleIdentifier
        }) ?? NETunnelProviderManager()

        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = tunnelBundleIdentifier
        proto.serverAddress = configuration.node.addressDisplay
        proto.providerConfiguration = configuration.toProviderDictionary()

        manager.localizedDescription = "skynet"
        manager.protocolConfiguration = proto
        manager.isEnabled = true
        manager.isOnDemandEnabled = configuration.onDemandEnabled
        if configuration.onDemandEnabled {
            let connectRule = NEOnDemandRuleConnect()
            connectRule.interfaceTypeMatch = .any
            manager.onDemandRules = [connectRule]
        } else {
            manager.onDemandRules = []
        }

        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
        return manager
    }
    #endif
}
