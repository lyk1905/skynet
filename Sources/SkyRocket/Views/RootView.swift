import SwiftUI
import SkyRocketCore

enum AppTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case config = "Config"
    case data = "Data"
    case settings = "Settings"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .home: return "bolt.horizontal.circle"
        case .config: return "slider.horizontal.3"
        case .data: return "waveform.path.ecg"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @Bindable var store: SkyRocketStore
    @State private var selectedTab: AppTab = .home

    var body: some View {
        #if os(macOS)
        NavigationSplitView {
            VStack(spacing: 0) {
                sidebarBrandHeader
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 8)

                List(AppTab.allCases, selection: $selectedTab) { tab in
                    Label(tab.rawValue, systemImage: tab.systemImage)
                        .tag(tab)
                }
                .listStyle(.sidebar)

                Divider()
                    .opacity(0.6)

                sidebarStatusFooter
                    .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 250)
        } detail: {
            detailView(for: selectedTab)
                .frame(minWidth: 600, minHeight: 520)
        }
        #else
        TabView(selection: $selectedTab) {
            NavigationStack {
                HomeView(store: store)
            }
            .tabItem {
                Label(AppTab.home.rawValue, systemImage: AppTab.home.systemImage)
            }
            .tag(AppTab.home)

            NavigationStack {
                ConfigView(store: store)
            }
            .tabItem {
                Label(AppTab.config.rawValue, systemImage: AppTab.config.systemImage)
            }
            .tag(AppTab.config)

            NavigationStack {
                DataView(store: store)
            }
            .tabItem {
                Label(AppTab.data.rawValue, systemImage: AppTab.data.systemImage)
            }
            .tag(AppTab.data)

            NavigationStack {
                SettingsView(store: store)
            }
            .tabItem {
                Label(AppTab.settings.rawValue, systemImage: AppTab.settings.systemImage)
            }
            .tag(AppTab.settings)
        }
        #endif
    }

    @ViewBuilder
    private func detailView(for tab: AppTab) -> some View {
        switch tab {
        case .home:
            NavigationStack { HomeView(store: store) }
        case .config:
            NavigationStack { ConfigView(store: store) }
        case .data:
            NavigationStack { DataView(store: store) }
        case .settings:
            NavigationStack { SettingsView(store: store) }
        }
    }

    #if os(macOS)
    private var sidebarBrandHeader: some View {
        HStack(spacing: 10) {
            SkynetBrandIcon(size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("skynet")
                    .font(.headline.weight(.bold))
                Text(store.engineMode.rawValue)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
    }

    private var sidebarStatusFooter: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.connectionState.rawValue)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(store.selectedNode?.name ?? "No Node")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                Task { await store.toggleConnection() }
            } label: {
                Image(systemName: store.connectionState.isActive ? "stop.fill" : "play.fill")
                    .font(.caption2)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(store.connectionState.isActive ? "Disconnect" : "Connect")
        }
    }

    private var statusColor: Color {
        switch store.connectionState {
        case .connected: return .green
        case .connecting, .disconnecting: return .orange
        case .disconnected: return .secondary
        case .failed: return .red
        }
    }
    #endif
}
