import SwiftUI
import SkyRocketCore

struct HomeView: View {
    @Bindable var store: SkyRocketStore

    @State private var showingAddManual = false
    @State private var showingImportURI = false
    @State private var showingAddSubscription = false
    @State private var editingNode: ProxyNode?
    @State private var refreshingSubId: UUID?
    @State private var hoveredNodeId: UUID?
    @State private var toastMessage: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                #if os(iOS)
                iosCompactHeader
                #endif
                connectionCard
                routingModeCard
                nodeSections
            }
            #if os(iOS)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 28)
            #else
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            #endif
            .frame(maxWidth: 880)
            .frame(maxWidth: .infinity)
        }
        .background(SkyPalette.canvas)
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #else
        .navigationTitle("skynet")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await store.testAllLatency() }
                } label: {
                    if store.isTestingAllLatency {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Test Latency", systemImage: "gauge.with.dots.needle.67percent")
                    }
                }
                .disabled(store.isTestingAllLatency || store.nodes.isEmpty)
                .help("Test latency for all proxy nodes")

                Menu {
                    Button {
                        showingAddManual = true
                    } label: {
                        Label("Add Node Manually", systemImage: "server.rack")
                    }
                    Button {
                        showingImportURI = true
                    } label: {
                        Label("Import URI / Batch Paste", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        showingAddSubscription = true
                    } label: {
                        Label("Add Subscription URL", systemImage: "link.badge.plus")
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        }
        #endif
        .overlay(alignment: .bottom) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(SkyPalette.hairline, lineWidth: 1))
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showingAddManual) {
            NodeEditorSheet { newNode in
                store.addNode(newNode)
                showToast("Added \(newNode.name)")
            }
        }
        .sheet(item: $editingNode) { node in
            NodeEditorSheet(existingNode: node) { updated in
                store.updateNode(updated)
                showToast("Updated \(updated.name)")
            }
        }
        .sheet(isPresented: $showingImportURI) {
            URIImportSheet { rawText in
                let result = store.importNodes(from: rawText)
                if !result.nodes.isEmpty {
                    showToast("Imported \(result.nodes.count) node(s)")
                }
                return result
            }
        }
        .sheet(isPresented: $showingAddSubscription) {
            SubscriptionSheet { name, url in
                let count = try await store.addSubscription(name: name, url: url)
                showToast("Subscribed: \(count) node(s)")
                return count
            }
        }
    }

    // MARK: - Compact iOS Brand Header

    #if os(iOS)
    private var iosCompactHeader: some View {
        HStack(spacing: 10) {
            SkynetBrandIcon(size: 28)
            Text("skynet")
                .font(.title2.weight(.bold))
                .tracking(-0.3)

            Spacer()

            HStack(spacing: 8) {
                Button {
                    Task { await store.testAllLatency() }
                } label: {
                    Group {
                        if store.isTestingAllLatency {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "gauge.with.dots.needle.67percent")
                                .font(.system(size: 15, weight: .medium))
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(SkyPalette.card, in: Circle())
                    .overlay(Circle().strokeBorder(SkyPalette.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(store.isTestingAllLatency || store.nodes.isEmpty)
                .accessibilityLabel("Test Latency")

                Menu {
                    Button {
                        showingAddManual = true
                    } label: {
                        Label("Add Node Manually", systemImage: "server.rack")
                    }
                    Button {
                        showingImportURI = true
                    } label: {
                        Label("Import URI / Batch Paste", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        showingAddSubscription = true
                    } label: {
                        Label("Add Subscription URL", systemImage: "link.badge.plus")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(SkyPalette.card, in: Circle())
                        .overlay(Circle().strokeBorder(SkyPalette.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Node")
            }
        }
        .padding(.vertical, 2)
    }
    #endif

    // MARK: - Top Connection Card

    private var connectionCard: some View {
        SkyCard(padding: 16) {
            VStack(spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(connectionAccentColor.opacity(0.14))
                            .frame(width: 42, height: 42)
                        Image(systemName: store.connectionState == .connected ? "bolt.shield.fill" : "bolt.shield")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(connectionAccentColor)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.connectionState.rawValue)
                            .font(.headline)
                            .lineLimit(1)

                        if let node = store.selectedNode {
                            HStack(spacing: 6) {
                                Text(node.name)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                ProtocolBadge(protocolType: node.protocolType)
                            }
                        } else {
                            Text("No proxy node selected")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    Toggle("", isOn: Binding(
                        get: { store.connectionState.isActive },
                        set: { _ in Task { await store.toggleConnection() } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(.accentColor)
                }

                Divider()
                    .opacity(0.55)

                HStack(alignment: .top, spacing: 10) {
                    metricCell(
                        title: "Uptime",
                        primary: ByteFormatter.formatDuration(store.uptimeSeconds),
                        secondary: store.connectionState == .connected
                            ? "Port \(store.settings.localHTTPPort)"
                            : store.engineMode.rawValue
                    )
                    Divider().frame(height: 36).opacity(0.45)
                    metricCell(
                        title: "Upload",
                        primary: ByteFormatter.formatRate(store.trafficStats.uploadBytesPerSec),
                        secondary: ByteFormatter.formatBytes(store.trafficStats.totalUploadBytes)
                    )
                    Divider().frame(height: 36).opacity(0.45)
                    metricCell(
                        title: "Download",
                        primary: ByteFormatter.formatRate(store.trafficStats.downloadBytesPerSec),
                        secondary: ByteFormatter.formatBytes(store.trafficStats.totalDownloadBytes)
                    )
                }

                if let error = store.lastErrorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
        }
    }

    private func metricCell(title: String, primary: String, secondary: String) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(primary)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(secondary)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var connectionAccentColor: Color {
        switch store.connectionState {
        case .connected: return .green
        case .connecting, .disconnecting: return .orange
        case .disconnected: return .secondary
        case .failed: return .red
        }
    }

    // MARK: - Routing Mode Card

    private var routingModeCard: some View {
        SkyCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Global Routing")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(store.routingMode.descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Picker("Global Routing", selection: Binding(
                    get: { store.routingMode },
                    set: { store.setRoutingMode($0) }
                )) {
                    ForEach(RoutingMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: .infinity)

                if store.routingMode == .scene {
                    HStack {
                        Text("Active Scene")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Scene", selection: $store.settings.activeScene) {
                            ForEach(ScenePreset.allCases) { preset in
                                Text(preset.rawValue).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .onChange(of: store.settings.activeScene) { _, _ in
                            store.save()
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    // MARK: - Node Sections

    private var nodeSections: some View {
        VStack(spacing: 12) {
            ForEach(store.groupedNodes, id: \.title) { group in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Text(group.title.uppercased())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("\(group.nodes.count)")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(SkyPalette.subtleFill, in: Capsule())

                        Spacer()

                        if let sub = group.subscription {
                            Button {
                                Task {
                                    refreshingSubId = sub.id
                                    defer { refreshingSubId = nil }
                                    do {
                                        let count = try await store.refreshSubscription(sub)
                                        showToast("Updated \(sub.name): \(count) node(s)")
                                    } catch {
                                        showToast("Refresh failed: \(error.localizedDescription)")
                                    }
                                }
                            } label: {
                                if refreshingSubId == sub.id {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.caption)
                                }
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)

                            Button(role: .destructive) {
                                store.deleteSubscription(sub)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 4)

                    SkyCard(padding: 0) {
                        if group.nodes.isEmpty {
                            VStack(spacing: 8) {
                                Text("No servers in this group")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Button("Add Proxy Node") {
                                    showingAddManual = true
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(group.nodes.enumerated()), id: \.element.id) { idx, node in
                                    nodeRow(node)
                                    if idx < group.nodes.count - 1 {
                                        Divider()
                                            .padding(.leading, 44)
                                            .opacity(0.55)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func nodeRow(_ node: ProxyNode) -> some View {
        let isSelected = store.selectedNode?.id == node.id
        let isHovered = hoveredNodeId == node.id
        let latencyStatus = store.latencyStatuses[node.id] ?? .untested

        return HStack(spacing: 11) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.body)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.45))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(node.name)
                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .layoutPriority(1)

                    Spacer(minLength: 6)

                    Button {
                        Task { await store.testLatency(for: node) }
                    } label: {
                        LatencyPill(status: latencyStatus)
                    }
                    .buttonStyle(.plain)
                    .help("Ping \(node.name)")
                }

                HStack(spacing: 6) {
                    ProtocolBadge(protocolType: node.protocolType)
                    Text(node.addressDisplay)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if node.tls {
                        Text("TLS")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(SkyPalette.subtleFill, in: Capsule())
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .background(
            isSelected
                ? Color.accentColor.opacity(0.07)
                : (isHovered ? Color.primary.opacity(0.03) : Color.clear)
        )
        #if os(macOS)
        .onHover { hovering in
            hoveredNodeId = hovering ? node.id : (hoveredNodeId == node.id ? nil : hoveredNodeId)
        }
        #endif
        .onTapGesture {
            store.selectNode(node)
        }
        .contextMenu {
            Button {
                store.selectNode(node)
            } label: {
                Label("Select Node", systemImage: "checkmark.circle")
            }
            Button {
                Task { await store.testLatency(for: node) }
            } label: {
                Label("Test Latency", systemImage: "gauge.with.dots.needle.67percent")
            }
            Button {
                editingNode = node
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button {
                ClipboardHelper.copy(ProxyURIParser.serialize(node))
                showToast("Copied URI for \(node.name)")
            } label: {
                Label("Copy Share URI", systemImage: "doc.on.doc")
            }
            Divider()
            Button(role: .destructive) {
                store.deleteNode(node)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            toastMessage = text
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation(.easeInOut(duration: 0.2)) {
                if toastMessage == text { toastMessage = nil }
            }
        }
    }
}
