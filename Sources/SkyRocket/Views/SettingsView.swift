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
                Toggle("Auto-Connect on Launch", isOn: $store.settings.autoConnect)
                    .onChange(of: store.settings.autoConnect) { _, _ in store.save() }

                Text("DNS over HTTPS via the selected proxy. Changes take effect on reconnect.")
                    .font(.caption)
                TextField("HTTPS resolver URL", text: $store.settings.dnsConfig.dohURL)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: store.settings.dnsConfig.dohURL) { _, _ in store.save() }
            }

            Section("TCP latency to proxy · not a forwarding check") {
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
                .disabled(store.connectionState.isActive || store.changingConnection)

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
                    Text("v1.1.0")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Tunnel Engine", value: "System Packet Tunnel")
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
