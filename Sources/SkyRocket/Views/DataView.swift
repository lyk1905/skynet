import SwiftUI
import SkyRocketCore

struct DataView: View {
    @Bindable var store: SkyRocketStore

    @State private var searchText: String = ""
    @State private var selectedPolicyFilter: RulePolicy? = nil
    @State private var dnsServersInput: String = ""
    @State private var probeHost: String = ""
    @State private var showingProbeSheet = false

    private var filteredLogs: [ConnectionLogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.connectionLogs.filter { entry in
            if let policyFilter = selectedPolicyFilter, entry.policy != policyFilter {
                return false
            }
            if query.isEmpty { return true }
            return entry.targetHost.lowercased().contains(query)
                || entry.matchedRule.lowercased().contains(query)
                || entry.nodeName.lowercased().contains(query)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                trafficSummaryGrid
                dnsConfigurationCard
                connectionLogsSection
            }
            #if os(iOS)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
            #else
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            #endif
            .frame(maxWidth: 880)
            .frame(maxWidth: .infinity)
        }
        .background(SkyPalette.canvas)
        .navigationTitle("Data")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showingProbeSheet = true
                } label: {
                    Label("Probe Host", systemImage: "paperplane")
                }
                Button(role: .destructive) {
                    store.clearLogs()
                } label: {
                    Label("Clear Logs", systemImage: "trash")
                }
                .disabled(store.connectionLogs.isEmpty)
            }
        }
        .onAppear {
            dnsServersInput = store.settings.dnsConfig.servers.joined(separator: ", ")
        }
        .alert("Evaluate & Log Target", isPresented: $showingProbeSheet) {
            TextField("Host (e.g. api.github.com)", text: $probeHost)
            Button("Log Request") {
                let target = probeHost.trimmingCharacters(in: .whitespacesAndNewlines)
                if !target.isEmpty {
                    store.recordEvaluatedConnection(host: target)
                }
                probeHost = ""
            }
            Button("Cancel", role: .cancel) { probeHost = "" }
        } message: {
            Text("Evaluates the host against active routing rules and records it in the live connection log.")
        }
    }

    // MARK: - Traffic Summary

    private var trafficSummaryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            statTile(
                title: "Upload",
                value: ByteFormatter.formatBytes(store.trafficStats.totalUploadBytes),
                subtitle: ByteFormatter.formatRate(store.trafficStats.uploadBytesPerSec),
                icon: "arrow.up.circle.fill",
                tint: .blue
            )
            statTile(
                title: "Download",
                value: ByteFormatter.formatBytes(store.trafficStats.totalDownloadBytes),
                subtitle: ByteFormatter.formatRate(store.trafficStats.downloadBytesPerSec),
                icon: "arrow.down.circle.fill",
                tint: .green
            )
            statTile(
                title: "Requests",
                value: "\(store.trafficStats.totalRequests)",
                subtitle: "\(store.trafficStats.activeConnections) active",
                icon: "arrow.left.arrow.right.circle.fill",
                tint: .indigo
            )
            statTile(
                title: "Rejected",
                value: "\(store.trafficStats.rejectedRequests)",
                subtitle: "Blocked by rules",
                icon: "hand.raised.circle.fill",
                tint: .red
            )
        }
    }

    private func statTile(title: String, value: String, subtitle: String, icon: String, tint: Color) -> some View {
        SkyCard(padding: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(value)
                        .font(.headline.monospacedDigit())
                    Text(subtitle)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    // MARK: - DNS Config Card

    private var dnsConfigurationCard: some View {
        SkyCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("DNS & DoH", systemImage: "network")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Toggle("IPv6", isOn: $store.settings.dnsConfig.ipv6Enabled)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .onChange(of: store.settings.dnsConfig.ipv6Enabled) { _, _ in store.save() }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Upstream DNS Servers (comma-separated)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("1.1.1.1, 8.8.8.8", text: $dnsServersInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            #endif
                        Button("Save") {
                            let servers = dnsServersInput
                                .split(separator: ",")
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                            if !servers.isEmpty {
                                store.settings.dnsConfig.servers = servers
                                store.save()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        dnsPresetButton("Cloudflare", servers: ["1.1.1.1", "1.0.0.1"], doh: "https://cloudflare-dns.com/dns-query")
                        dnsPresetButton("Google", servers: ["8.8.8.8", "8.8.4.4"], doh: "https://dns.google/dns-query")
                        dnsPresetButton("Quad9", servers: ["9.9.9.9", "149.112.112.112"], doh: "https://dns.quad9.net/dns-query")
                        dnsPresetButton("AliDNS", servers: ["223.5.5.5", "223.6.6.6"], doh: "https://dns.alidns.com/dns-query")
                    }
                }

                Divider().opacity(0.6)

                Toggle("DNS over HTTPS (DoH)", isOn: $store.settings.dnsConfig.dohEnabled)
                    .font(.subheadline)
                    .onChange(of: store.settings.dnsConfig.dohEnabled) { _, _ in store.save() }

                if store.settings.dnsConfig.dohEnabled {
                    TextField("DoH Endpoint URL", text: $store.settings.dnsConfig.dohURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                        .onChange(of: store.settings.dnsConfig.dohURL) { _, _ in store.save() }
                }
            }
        }
    }

    private func dnsPresetButton(_ label: String, servers: [String], doh: String) -> some View {
        Button(label) {
            store.settings.dnsConfig.servers = servers
            store.settings.dnsConfig.dohURL = doh
            dnsServersInput = servers.joined(separator: ", ")
            store.save()
        }
        .font(.caption2)
        .buttonStyle(.bordered)
        .controlSize(.mini)
    }

    // MARK: - Connection Logs

    private var connectionLogsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CONNECTION LOGS")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(filteredLogs.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(SkyPalette.subtleFill, in: Capsule())
                Spacer()
            }
            .padding(.horizontal, 4)

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Search host, rule, node...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(SkyPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SkyPalette.hairline, lineWidth: 1))

                filterPill("All", policy: nil)
                filterPill("PROXY", policy: .proxy)
                filterPill("DIRECT", policy: .direct)
                filterPill("REJECT", policy: .reject)
            }

            SkyCard(padding: 0) {
                if filteredLogs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        Text(store.connectionLogs.isEmpty
                             ? "Connect or tap Probe Host to inspect live routed requests."
                             : "No log entries match your filter.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(filteredLogs.prefix(100).enumerated()), id: \.element.id) { idx, entry in
                            logRow(entry)
                            if idx < min(filteredLogs.count, 100) - 1 {
                                Divider()
                                    .padding(.leading, 14)
                                    .opacity(0.6)
                            }
                        }
                    }
                }
            }
        }
    }

    private func filterPill(_ title: String, policy: RulePolicy?) -> some View {
        let active = selectedPolicyFilter == policy
        return Button(title) {
            selectedPolicyFilter = policy
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(active ? Color.accentColor.opacity(0.16) : SkyPalette.card, in: Capsule())
        .foregroundStyle(active ? Color.accentColor : .secondary)
        .overlay(Capsule().strokeBorder(active ? Color.accentColor.opacity(0.35) : SkyPalette.hairline, lineWidth: 1))
        .buttonStyle(.plain)
    }

    private func logRow(_ entry: ConnectionLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                Text("\(entry.targetHost):\(entry.targetPort)")
                    .font(.subheadline.monospaced().weight(.medium))
                    .lineLimit(1)
                Spacer()
                PolicyBadge(policy: entry.policy)
                Text("\(entry.latencyMs) ms")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Text(Self.timeFormatter.string(from: entry.timestamp))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(entry.matchedRule)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("↑\(ByteFormatter.formatBytes(entry.bytesUp)) ↓\(ByteFormatter.formatBytes(entry.bytesDown))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}
