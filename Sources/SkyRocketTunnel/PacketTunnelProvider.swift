import Foundation
import NetworkExtension
import SkyRocketCore

public final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let queue = DispatchQueue(label: "skynet.tunnel.lifecycle")
    private var engine: PacketEngine?
    private var session = ""
    private var pendingStart: ((Error?) -> Void)?

    public override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        queue.async {
            guard self.engine == nil,
                  let proto = self.protocolConfiguration as? NETunnelProviderProtocol,
                  let session = proto.providerConfiguration?["session"] as? String else {
                completionHandler(TunnelFailure.startup)
                return
            }
            self.session = session
            self.pendingStart = completionHandler
            do {
                let payload = try TunnelFiles().read(session: session)
                let engine = try PacketEngine(configuration: payload)
                self.engine = engine
                self.check(engine)
            } catch {
                self.fail(error as? TunnelFailure ?? .startup)
            }
        }
    }

    private func check(_ current: PacketEngine) {
        DispatchQueue.global(qos: .utility).async {
            let ready = current.healthy()
            self.queue.async {
                guard self.engine === current else { return }
                guard ready else { self.fail(.unavailable); return }
                if self.pendingStart != nil {
                    // No routes until the proxy returned a valid DNS response.
                    self.setTunnelNetworkSettings(self.settings()) { error in
                        self.queue.async {
                            guard self.engine === current else { return }
                            guard error == nil else { self.fail(.startup); return }
                            self.readPackets(current)
                            self.writePackets(current)
                            self.finishStart(nil)
                        }
                    }
                }
                self.scheduleCheck(current)
            }
        }
    }

    private func scheduleCheck(_ current: PacketEngine) {
        queue.asyncAfter(deadline: .now() + 60) { [weak self, weak current] in
            guard let self, let current, self.engine === current else { return }
            self.check(current)
        }
    }

    private func finishStart(_ error: Error?) {
        let completion = pendingStart
        pendingStart = nil
        completion?(error)
    }

    private func fail(_ error: TunnelFailure) {
        try? TunnelFiles().report(error, session: session)
        engine?.close()
        engine = nil
        if pendingStart != nil { finishStart(error) }
        else { cancelTunnelWithError(error) }
    }

    public override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        queue.async {
            self.engine?.close()
            self.engine = nil
            self.finishStart(TunnelFailure.interrupted)
            completionHandler()
        }
    }

    public override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        queue.async {
            completionHandler?(messageData == Data(self.session.utf8) ? self.engine?.snapshot() : nil)
        }
    }

    private func settings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "198.18.0.254")
        settings.mtu = 1400
        let v4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.255.0"])
        v4.includedRoutes = [.default()]
        settings.ipv4Settings = v4
        let v6 = NEIPv6Settings(addresses: ["fd00:198:18::1"], networkPrefixLengths: [64])
        v6.includedRoutes = [.default()]
        settings.ipv6Settings = v6
        let dns = NEDNSSettings(servers: ["198.18.0.2"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns
        return settings
    }

    private func readPackets(_ current: PacketEngine) {
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            self.queue.async {
                guard self.engine === current else { return }
                for packet in packets { current.push(packet) }
                self.readPackets(current)
            }
        }
    }

    private func writePackets(_ current: PacketEngine) {
        DispatchQueue.global(qos: .userInitiated).async {
            var buffer = [UInt8](repeating: 0, count: 65535)
            while let packet = current.nextPacket(into: &buffer) {
                let family = packet[0] >> 4 == 6 ? AF_INET6 : AF_INET
                guard self.packetFlow.writePackets([packet], withProtocols: [NSNumber(value: family)]) else { break }
            }
            self.queue.async {
                if self.engine === current { self.fail(.packetIO) }
            }
        }
    }
}
