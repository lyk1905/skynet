import SwiftUI
import SkyRocketCore

struct DataView: View {
    @Bindable var store: SkyRocketStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(store.connectionState == .connected ? "Current session" : "Last session")
                    .font(.headline)
                if store.hasTelemetry {
                    let stats = store.trafficStats
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        tile("Upload", ByteFormatter.formatBytes(stats.totalUploadBytes),
                             ByteFormatter.formatRate(stats.uploadBytesPerSec))
                        tile("Download", ByteFormatter.formatBytes(stats.totalDownloadBytes),
                             ByteFormatter.formatRate(stats.downloadBytesPerSec))
                        tile("Flows", String(stats.totalRequests), "\(stats.activeConnections) active")
                        tile("Blocked", String(stats.rejectedRequests), "UDP or flow limit")
                    }
                    Text("Payload bytes at the proxy bridge. One flow can carry many requests. Health checks are excluded.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !store.hasTelemetry || store.connectionLogs.isEmpty {
                    ContentUnavailableView(
                        store.hasTelemetry ? "No recent flows" : "No tunnel data",
                        systemImage: "waveform.path.ecg",
                        description: Text(store.connectionState == .connected
                            ? "Only measured tunnel activity appears here."
                            : "Connect to a working proxy to see traffic.")
                    )
                } else {
                    SkyCard(padding: 16) {
                        VStack(spacing: 12) {
                            ForEach(store.connectionLogs) { entry in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text("\(entry.transport) · port \(entry.port)")
                                        Text(Date(timeIntervalSince1970: entry.started), style: .time)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("↑ \(ByteFormatter.formatBytes(entry.up))  ↓ \(ByteFormatter.formatBytes(entry.down))")
                                        .font(.caption.monospacedDigit())
                                }
                                if entry.id != store.connectionLogs.last?.id { Divider() }
                            }
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(SkyPalette.canvas)
        .navigationTitle("Data")
        .toolbar {
            Button(role: .destructive) { store.clearLogs() } label: {
                Label("Clear recent flows", systemImage: "trash")
            }
            .disabled(store.connectionLogs.isEmpty)
        }
    }

    private func tile(_ title: String, _ value: String, _ detail: String) -> some View {
        SkyCard(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.headline.monospacedDigit())
                Text(detail).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
