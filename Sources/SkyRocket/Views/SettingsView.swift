import SwiftUI
import SkyRocketCore

struct SettingsView: View {
    @Bindable var store: SkyRocketStore

    @State private var exportSheetPayload: ExportPayload?
    @State private var showingImportSheet = false
    @State private var importMode: TransferFormat = .json
    @State private var importDraft: String = ""
    @State private var feedbackMessage: String?

    enum TransferFormat: String, CaseIterable, Identifiable {
        case json = "JSON Backup"
        case conf = "Shadowrocket .conf"
        var id: String { rawValue }
    }

    struct ExportPayload: Identifiable {
        let id = UUID()
        let title: String
        let content: String
    }

    var body: some View {
        Form {
            Section("Connection") {
                Toggle("Connect On-Demand", isOn: $store.settings.onDemandEnabled)
                    .onChange(of: store.settings.onDemandEnabled) { _, _ in store.save() }

                Toggle("Auto-Connect on Launch", isOn: $store.settings.autoConnect)
                    .onChange(of: store.settings.autoConnect) { _, _ in store.save() }

                Picker("Default Scene", selection: $store.settings.activeScene) {
                    ForEach(ScenePreset.allCases) { preset in
                        Text(preset.rawValue).tag(preset)
                    }
                }
                .onChange(of: store.settings.activeScene) { _, _ in store.save() }
            }

            Section("Local Proxy Ports") {
                HStack {
                    Text("HTTP Proxy Port")
                    Spacer()
                    TextField("8080", value: $store.settings.localHTTPPort, format: .number.grouping(.never))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                        .font(.body.monospacedDigit())
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .onChange(of: store.settings.localHTTPPort) { _, newValue in
                            if (1024...65535).contains(newValue) { store.save() }
                        }
                }

                HStack {
                    Text("SOCKS5 Proxy Port")
                    Spacer()
                    TextField("1080", value: $store.settings.localSOCKS5Port, format: .number.grouping(.never))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                        .font(.body.monospacedDigit())
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .onChange(of: store.settings.localSOCKS5Port) { _, newValue in
                            if (1024...65535).contains(newValue) { store.save() }
                        }
                }
            }

            Section("Latency Testing") {
                Picker("Method", selection: $store.settings.latencyTestMethod) {
                    ForEach(LatencyTestMethod.allCases) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: store.settings.latencyTestMethod) { _, _ in store.save() }

                TextField("HTTP Test URL", text: $store.settings.latencyTestURL)
                    .font(.caption.monospaced())
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                    .onChange(of: store.settings.latencyTestURL) { _, _ in store.save() }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Timeout")
                        Spacer()
                        Text(String(format: "%.1f s", store.settings.latencyTimeoutSeconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $store.settings.latencyTimeoutSeconds, in: 1.0...10.0, step: 0.5)
                        .onChange(of: store.settings.latencyTimeoutSeconds) { _, _ in store.save() }
                }

                TextField("User-Agent", text: $store.settings.userAgent)
                    .font(.caption.monospaced())
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                    .onChange(of: store.settings.userAgent) { _, _ in store.save() }
            }

            Section("Backup & Transfer") {
                Button {
                    if let json = try? store.exportJSONBackup() {
                        exportSheetPayload = ExportPayload(title: "JSON Backup", content: json)
                    }
                } label: {
                    Label("Export JSON Backup", systemImage: "square.and.arrow.up")
                }

                Button {
                    exportSheetPayload = ExportPayload(title: "Shadowrocket .conf", content: store.rawConfigText)
                } label: {
                    Label("Export Shadowrocket .conf", systemImage: "doc.text")
                }

                Button {
                    importDraft = ""
                    showingImportSheet = true
                } label: {
                    Label("Import JSON or .conf", systemImage: "square.and.arrow.down")
                }

                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            Section("About") {
                HStack(spacing: 10) {
                    SkynetBrandIcon(size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("skynet")
                            .font(.subheadline.weight(.semibold))
                        Text("Minimalist multiplatform proxy client")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("v1.0.0")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Tunnel Engine", value: store.engineMode.rawValue)
                LabeledContent("Nodes / Rules", value: "\(store.nodes.count) nodes · \(store.rules.count) rules")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .sheet(item: $exportSheetPayload) { payload in
            NavigationStack {
                ScrollView {
                    Text(payload.content)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                .background(SkyPalette.canvas)
                .navigationTitle(payload.title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { exportSheetPayload = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Copy All") {
                            ClipboardHelper.copy(payload.content)
                            feedbackMessage = "Copied \(payload.title) to clipboard"
                            exportSheetPayload = nil
                        }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 520, minHeight: 420)
            #endif
        }
        .sheet(isPresented: $showingImportSheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Format", selection: $importMode) {
                        ForEach(TransferFormat.allCases) { fmt in
                            Text(fmt.rawValue).tag(fmt)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextEditor(text: $importDraft)
                        .font(.system(.caption, design: .monospaced))
                        .padding(8)
                        .background(SkyPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SkyPalette.hairline, lineWidth: 1))
                        .frame(minHeight: 220)

                    Spacer()
                }
                .padding(16)
                .navigationTitle("Import Configuration")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingImportSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import") {
                            do {
                                switch importMode {
                                case .json:
                                    try store.importJSONBackup(importDraft)
                                    feedbackMessage = "Imported JSON backup (\(store.nodes.count) nodes)"
                                case .conf:
                                    let count = store.applyRawConfig(importDraft)
                                    feedbackMessage = "Imported .conf (\(count) rules)"
                                }
                                showingImportSheet = false
                            } catch {
                                feedbackMessage = "Import failed: \(error.localizedDescription)"
                            }
                        }
                        .disabled(importDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 500, minHeight: 380)
            #endif
        }
    }
}
