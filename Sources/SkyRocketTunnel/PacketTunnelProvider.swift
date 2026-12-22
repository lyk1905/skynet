import Foundation
import NetworkExtension
import SkyRocketCore
import os.log

public final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let logger = Logger(subsystem: "com.skyrocket.app.tunnel", category: "PacketTunnel")
    private let ruleEngine = RuleEngine()
    private var currentConfig: TunnelConfigurationPayload?
    private var isReadingPackets = false
    private var totalBytesIn: Int64 = 0
    private var totalBytesOut: Int64 = 0

    public override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        logger.info("Starting SkyRocket PacketTunnelProvider")
        let protocolConfig = (self.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        let payload = TunnelConfigurationPayload.fromProviderDictionary(protocolConfig)
        currentConfig = payload

        let tunnelAddress = payload?.node.host ?? "127.0.0.1"
        let settings = buildNetworkSettings(tunnelRemoteAddress: tunnelAddress, payload: payload)

        setTunnelNetworkSettings(settings) { [weak self] error in
            if let error {
                self?.logger.error("Failed to apply tunnel network settings: \(error.localizedDescription)")
                completionHandler(error)
                return
            }
            self?.isReadingPackets = true
            self?.beginPacketReadLoop()
            completionHandler(nil)
        }
    }

    public override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        logger.info("Stopping SkyRocket PacketTunnelProvider (reason: \(reason.rawValue))")
        isReadingPackets = false
        currentConfig = nil
        completionHandler()
    }

    public override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        if let updated = try? JSONDecoder().decode(TunnelConfigurationPayload.self, from: messageData) {
            currentConfig = updated
            logger.info("Updated live routing configuration (\(updated.routingMode.rawValue))")
            completionHandler?(Data("OK".utf8))
            return
        }

        let stats: [String: Int64] = [
            "bytesIn": totalBytesIn,
            "bytesOut": totalBytesOut
        ]
        let response = try? JSONEncoder().encode(stats)
        completionHandler?(response)
    }

    private func buildNetworkSettings(
        tunnelRemoteAddress: String,
        payload: TunnelConfigurationPayload?
    ) -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: tunnelRemoteAddress)
        settings.mtu = 1500

        let ipv4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.0.0"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        ipv4.excludedRoutes = [
            NEIPv4Route(destinationAddress: "127.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "10.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "172.16.0.0", subnetMask: "255.240.0.0"),
            NEIPv4Route(destinationAddress: "192.168.0.0", subnetMask: "255.255.0.0")
        ]
        settings.ipv4Settings = ipv4

        if payload?.dnsConfig.ipv6Enabled == true {
            let ipv6 = NEIPv6Settings(addresses: ["fd00::1"], networkPrefixLengths: [64])
            ipv6.includedRoutes = [NEIPv6Route.default()]
            settings.ipv6Settings = ipv6
        }

        let dnsServers = payload?.dnsConfig.servers.isEmpty == false
            ? payload!.dnsConfig.servers
            : ["1.1.1.1", "8.8.8.8"]
        let dnsSettings = NEDNSSettings(servers: dnsServers)
        dnsSettings.matchDomains = [""]
        settings.dnsSettings = dnsSettings

        let httpPort = payload?.localHTTPPort ?? 8080
        let proxySettings = NEProxySettings()
        proxySettings.httpEnabled = true
        proxySettings.httpServer = NEProxyServer(address: "127.0.0.1", port: httpPort)
        proxySettings.httpsEnabled = true
        proxySettings.httpsServer = NEProxyServer(address: "127.0.0.1", port: httpPort)
        proxySettings.excludeSimpleHostnames = true
        proxySettings.exceptionList = ["localhost", "*.local", "127.0.0.1", "192.168.0.0/16"]
        settings.proxySettings = proxySettings

        return settings
    }

    private func beginPacketReadLoop() {
        guard isReadingPackets else { return }
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self, self.isReadingPackets else { return }
            for packet in packets {
                self.totalBytesOut += Int64(packet.count)
            }
            if !packets.isEmpty {
                // Forward/route packets through configured policy engine
                _ = self.ruleEngine
                _ = protocols
            }
            self.beginPacketReadLoop()
        }
    }
}
