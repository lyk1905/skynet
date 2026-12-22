import Foundation
import NetworkExtension

@MainActor
public protocol TunnelControlling {
    var state: ConnectionState { get }
    var connectedDate: Date? { get }
    var failure: TunnelFailure? { get }
    func restore() async throws
    func start(configuration: TunnelConfigurationPayload) async throws
    func stop() async throws
    func snapshot(_ completion: @escaping @MainActor (Data?) -> Void)
}

@MainActor
public final class SystemTunnelController: TunnelControlling {
    private var manager: NETunnelProviderManager?
    private var providerID: String { (Bundle.main.bundleIdentifier ?? "") + ".tunnel" }
    private var session: String? {
        let proto = manager?.protocolConfiguration as? NETunnelProviderProtocol
        return proto?.providerConfiguration?["session"] as? String
    }

    public var connectedDate: Date? { manager?.connection.connectedDate }
    public var failure: TunnelFailure? {
        guard let session else { return nil }
        return try? TunnelFiles().reason(session: session)
    }

    public var state: ConnectionState {
        switch manager?.connection.status {
        case .connected: return session == nil ? .failed : .connected
        case .connecting, .reasserting: return .connecting
        case .disconnecting: return .disconnecting
        default: return .disconnected
        }
    }

    public func restore() async throws {
        #if !targetEnvironment(simulator)
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        manager = managers.first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerID
        }
        #endif
    }

    public func start(configuration: TunnelConfigurationPayload) async throws {
        #if targetEnvironment(simulator)
        throw TunnelFailure.simulator
        #else
        try await restore()
        guard state == .disconnected else { throw TunnelFailure.startup }
        let files = try TunnelFiles()
        let profile = manager ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = providerID
        proto.serverAddress = configuration.node.addressDisplay
        proto.providerConfiguration = ["session": configuration.id.uuidString]
        proto.includeAllNetworks = true
        proto.excludeLocalNetworks = false
        profile.protocolConfiguration = proto
        profile.localizedDescription = "skynet"
        profile.isEnabled = true
        profile.isOnDemandEnabled = false
        profile.onDemandRules = []
        try await profile.saveToPreferences()
        try await profile.loadFromPreferences()
        manager = profile
        do {
            try files.save(configuration)
            try profile.connection.startVPNTunnel()
            var began = false
            for _ in 0..<125 {
                switch state {
                case .connected: return
                case .connecting: began = true
                case .disconnected where !began && failure == nil: break
                default: throw failure ?? TunnelFailure.startup
                }
                try await Task.sleep(for: .milliseconds(200))
            }
            throw failure ?? TunnelFailure.timeout
        } catch {
            profile.connection.stopVPNTunnel()
            files.clear()
            throw error
        }
        #endif
    }

    public func stop() async throws {
        manager?.connection.stopVPNTunnel()
        for _ in 0..<50 {
            if state == .disconnected {
                try? TunnelFiles().clear()
                return
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw TunnelFailure.timeout
    }

    public func snapshot(_ completion: @escaping @MainActor (Data?) -> Void) {
        guard state == .connected, let session,
              let connection = manager?.connection as? NETunnelProviderSession else {
            completion(nil)
            return
        }
        do {
            try connection.sendProviderMessage(Data(session.utf8)) { [weak self] data in
                Task { @MainActor in
                    guard self?.session == session, self?.state == .connected else { return }
                    completion(data)
                }
            }
        } catch { completion(nil) }
    }
}
