import SwiftUI
import SkyRocketCore
import NetworkExtension

@main
struct SkyRocketApp: App {
    @State private var store = SkyRocketStore()
    @Environment(\.scenePhase) private var phase

    #if os(macOS)
    init() {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "--check-proxy" {
            Self.checkProxy(args[2])
        }
    }

    // A route-free, one-shot diagnostic. Read the node from stdin, not argv.
    private static func checkProxy(_ target: String) -> Never {
        do {
            let node = try ProxyURIParser.parse(readLine() ?? "")
            let engine = try PacketEngine(configuration: .init(node: node, dnsConfig: DNSConfig()))
            let data = SkyRocketStore(storageURL: nil)
            func report(_ phase: String) {
                data.receiveTelemetry(engine.snapshot())
                let stats = data.trafficStats
                print("\(phase): Data flows=\(stats.totalRequests) up=\(stats.totalUploadBytes) down=\(stats.totalDownloadBytes) active=\(stats.activeConnections)")
                for flow in data.connectionLogs {
                    print("  \(flow.transport) port=\(flow.port) up=\(flow.up) down=\(flow.down)")
                }
            }
            report("Start")
            Thread.sleep(forTimeInterval: 2)
            report("Idle")
            let reply = engine.diagnose(url: target)
            print(reply ?? "Forwarding failed")
            report("Request")
            Thread.sleep(forTimeInterval: 2)
            report("Idle")
            engine.close()
            guard engine.snapshot() == nil, engine.diagnose(url: target) == nil else { exit(2) }
            print("Stopped: engine closed, request refused")
            exit(reply == nil ? 1 : 0)
        } catch {
            print("Invalid or unsupported node.")
            exit(1)
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
                .task { await store.observeTunnel() }
                .onChange(of: phase) { _, value in
                    if value == .active { store.refreshTunnel() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
                    store.refreshTunnel()
                }
        }
        #if os(macOS)
        .defaultSize(width: 1020, height: 700)
        .windowResizability(.contentMinSize)
        #endif
    }
}
