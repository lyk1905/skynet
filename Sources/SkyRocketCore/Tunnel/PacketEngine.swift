import Foundation
internal import SkyEngine

public enum TunnelFailure: String, Error, LocalizedError, Codable {
    case simulator = "Packet Tunnel is unavailable on Simulator. Use a signed device."
    case group = "Shared storage unavailable. Check App Groups on the app and extension."
    case unsupported = "Invalid or unsupported proxy. Check credentials, TLS, cipher and transport."
    case unavailable = "Proxy or DNS over HTTPS check failed. Check the node and resolver."
    case startup = "VPN failed to start. Check Packet Tunnel signing, the node and DNS."
    case timeout = "Timed out waiting for the system VPN."
    case interrupted = "VPN stopped unexpectedly."
    case packetIO = "The tunnel could not deliver return packets."

    public var errorDescription: String? { rawValue }
}

public struct TunnelConfigurationPayload: Codable, Sendable {
    public let id: UUID
    public let node: ProxyNode
    public let dnsConfig: DNSConfig

    public init(node: ProxyNode, dnsConfig: DNSConfig) {
        id = UUID()
        self.node = node
        self.dnsConfig = dnsConfig
    }
}

// Keep node secrets out of VPN preferences and provider messages. The shared
// file is scoped to one configured session; older profiles cannot start it.
public struct TunnelFiles: Sendable {
    private var root: URL

    public init() throws {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SkyAppGroup") as? String,
              let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw TunnelFailure.group }
        root = directory
    }

    private var configuration: URL { root.appendingPathComponent("tunnel.json") }
    private var failure: URL { root.appendingPathComponent("failure.json") }

    func save(_ payload: TunnelConfigurationPayload) throws {
        try? FileManager.default.removeItem(at: failure)
        var url = configuration
        let data = try JSONEncoder().encode(payload)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    public func read(session: String) throws -> TunnelConfigurationPayload {
        let payload = try JSONDecoder().decode(TunnelConfigurationPayload.self, from: Data(contentsOf: configuration))
        guard payload.id.uuidString == session else { throw TunnelFailure.startup }
        return payload
    }

    func clear() { try? FileManager.default.removeItem(at: configuration) }

    public func report(_ reason: TunnelFailure, session: String) {
        try? JSONEncoder().encode([session: reason]).write(to: failure, options: .atomic)
    }

    func reason(session: String) -> TunnelFailure? {
        try? JSONDecoder().decode([String: TunnelFailure].self, from: Data(contentsOf: failure))[session]
    }
}

public final class PacketEngine: Sendable {
    private let handle: Int64

    public init(configuration: TunnelConfigurationPayload) throws {
        let data = try JSONEncoder().encode(configuration)
        handle = String(decoding: data, as: UTF8.self).withCString { SkyOpen($0) }
        guard handle != 0 else { throw TunnelFailure.unsupported }
    }

    deinit { close() }
    public func close() { SkyClose(handle) }
    public func healthy() -> Bool { SkyHealthy(handle) == 1 }

    public func push(_ packet: Data) {
        packet.withUnsafeBytes { SkyPush(handle, $0.baseAddress, Int32($0.count)) }
    }

    public func nextPacket(into buffer: inout [UInt8]) -> Data? {
        let size = buffer.withUnsafeMutableBytes { SkyPull(handle, $0.baseAddress, Int32($0.count)) }
        return size > 0 ? Data(buffer.prefix(Int(size))) : nil
    }

    public func snapshot() -> Data? {
        guard let raw = SkyData(handle) else { return nil }
        defer { free(raw) }
        return Data(bytes: raw, count: strlen(raw))
    }

    #if os(macOS)
    public func diagnose(url: String) -> String? {
        guard let raw = url.withCString({ SkyCheck(handle, $0) }) else { return nil }
        defer { free(raw) }
        return String(cString: raw)
    }
    #endif
}
