import SwiftUI
import SkyRocketCore

struct NodeEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existingNode: ProxyNode?
    let onSave: (ProxyNode) -> Void

    @State private var name: String
    @State private var protocolType: ProxyProtocol
    @State private var host: String
    @State private var portText: String
    @State private var username: String
    @State private var password: String
    @State private var uuid: String
    @State private var method: String
    @State private var alterIdText: String
    @State private var network: TransportNetwork
    @State private var tls: Bool
    @State private var sni: String
    @State private var wsPath: String
    @State private var wsHost: String
    @State private var allowInsecure: Bool
    @State private var flow: String
    @State private var groupName: String

    init(existingNode: ProxyNode? = nil, onSave: @escaping (ProxyNode) -> Void) {
        self.existingNode = existingNode
        self.onSave = onSave
        _name = State(initialValue: existingNode?.name ?? "")
        _protocolType = State(initialValue: existingNode?.protocolType ?? .vless)
        _host = State(initialValue: existingNode?.host ?? "")
        _portText = State(initialValue: String(existingNode?.port ?? 443))
        _username = State(initialValue: existingNode?.username ?? "")
        _password = State(initialValue: existingNode?.password ?? "")
        _uuid = State(initialValue: existingNode?.uuid ?? "")
        _method = State(initialValue: existingNode?.method ?? "none")
        _alterIdText = State(initialValue: String(existingNode?.alterId ?? 0))
        _network = State(initialValue: existingNode?.network ?? .tcp)
        _tls = State(initialValue: existingNode?.tls ?? true)
        _sni = State(initialValue: existingNode?.sni ?? "")
        _wsPath = State(initialValue: existingNode?.wsPath ?? "")
        _wsHost = State(initialValue: existingNode?.wsHost ?? "")
        _allowInsecure = State(initialValue: existingNode?.allowInsecure ?? false)
        _flow = State(initialValue: existingNode?.flow ?? "")
        _groupName = State(initialValue: existingNode?.groupName ?? "Default")
    }

    private var isValid: Bool {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, let port = Int(portText), (1...65535).contains(port) else {
            return false
        }
        return true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    Picker("Protocol", selection: $protocolType) {
                        ForEach(ProxyProtocol.allCases) { proto in
                            Text(proto.displayName).tag(proto)
                        }
                    }
                    .onChange(of: protocolType) { _, newValue in
                        if existingNode == nil {
                            portText = String(newValue.defaultPort)
                            tls = (newValue == .vless || newValue == .vmess || newValue == .trojan)
                            if newValue == .ss { method = "chacha20-ietf-poly1305" }
                            if newValue == .vmess { method = "auto" }
                            if newValue == .vless { method = "none" }
                        }
                    }

                    TextField("Remarks / Name", text: $name)
                    TextField("Server Host / IP", text: $host)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                    TextField("Port", text: $portText)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                }

                Section("Authentication") {
                    switch protocolType {
                    case .ss:
                        TextField("Cipher Method", text: $method)
                        SecureField("Password", text: $password)
                    case .vmess:
                        TextField("UUID", text: $uuid)
                        TextField("Security", text: $method)
                        TextField("Alter ID", text: $alterIdText)
                    case .vless:
                        TextField("UUID", text: $uuid)
                        TextField("Encryption", text: $method)
                        TextField("Flow (optional)", text: $flow)
                    case .trojan:
                        SecureField("Password", text: $password)
                    case .socks5, .http:
                        TextField("Username (optional)", text: $username)
                        SecureField("Password (optional)", text: $password)
                    }
                }

                if protocolType != .ss && protocolType != .socks5 {
                    Section("Transport & TLS") {
                        Toggle("TLS", isOn: $tls)
                        if tls {
                            TextField("SNI / Peer", text: $sni)
                            if allowInsecure { Toggle("Insecure (unsupported)", isOn: $allowInsecure) }
                        }
                        if protocolType != .http {
                            Picker("Transport", selection: $network) {
                                ForEach([TransportNetwork.tcp, .ws]) { net in
                                    Text(net.displayName).tag(net)
                                }
                            }
                            if network == .ws || network == .h2 {
                                TextField("Path (e.g. /ws)", text: $wsPath)
                                TextField("Host Header", text: $wsHost)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(existingNode == nil ? "Add Proxy Node" : "Edit Proxy Node")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
                        let port = Int(portText) ?? protocolType.defaultPort
                        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let node = ProxyNode(
                            id: existingNode?.id ?? UUID(),
                            name: trimmedName.isEmpty ? "\(trimmedHost):\(port)" : trimmedName,
                            protocolType: protocolType,
                            host: trimmedHost,
                            port: port,
                            username: username,
                            password: password,
                            uuid: uuid,
                            method: method,
                            alterId: Int(alterIdText) ?? 0,
                            network: network,
                            tls: tls,
                            sni: sni,
                            wsPath: wsPath,
                            wsHost: wsHost,
                            allowInsecure: allowInsecure,
                            flow: flow,
                            obfs: existingNode?.obfs ?? "",
                            groupName: groupName,
                            subscriptionId: existingNode?.subscriptionId,
                            latencyMs: existingNode?.latencyMs,
                            lastTestedAt: existingNode?.lastTestedAt,
                            createdAt: existingNode?.createdAt ?? Date()
                        )
                        onSave(node)
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 480)
        #endif
    }
}

struct URIImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onImport: (String) -> SubscriptionParseResult

    @State private var rawInput: String = ""
    @State private var feedbackMessage: String?

    private var previewResult: SubscriptionParseResult {
        SubscriptionParser.parse(rawInput)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("Paste one or more proxy URIs (`ss://`, `vmess://`, `vless://`, `trojan://`, `socks5://`, `http://`), a Base64 subscription body, Clash YAML, or a Shadowrocket `.conf` snippet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextEditor(text: $rawInput)
                    .font(.system(.caption, design: .monospaced))
                    .padding(8)
                    .background(SkyPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(SkyPalette.hairline, lineWidth: 1)
                    )
                    .frame(minHeight: 190)

                HStack {
                    if !rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label(
                            "\(previewResult.nodes.count) node(s) detected (\(previewResult.format.rawValue))",
                            systemImage: previewResult.nodes.isEmpty ? "exclamationmark.triangle" : "checkmark.circle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(previewResult.nodes.isEmpty ? .orange : .green)
                    }
                    Spacer()
                }

                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Spacer()
            }
            .padding(16)
            .navigationTitle("Import URI / Batch")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        let result = onImport(rawInput)
                        if result.nodes.isEmpty {
                            feedbackMessage = "No valid proxy nodes found in the pasted text."
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(previewResult.nodes.isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 380)
        #endif
    }
}

struct SubscriptionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onAdd: (String, String) async throws -> Int

    @State private var name: String = ""
    @State private var url: String = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Subscription Details") {
                    TextField("Name (e.g. Global Edge)", text: $name)
                    TextField("https://example.com/subscribe", text: $url)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        #endif
                }

                Section {
                    Text("Supports Base64 URI lists, Clash YAML (`proxies:`), and Shadowrocket `.conf` subscriptions.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Subscription")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("Fetch") {
                            Task {
                                isLoading = true
                                errorMessage = nil
                                defer { isLoading = false }
                                do {
                                    let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? "Subscription"
                                        : name.trimmingCharacters(in: .whitespacesAndNewlines)
                                    _ = try await onAdd(finalName, url.trimmingCharacters(in: .whitespacesAndNewlines))
                                    dismiss()
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        }
                        .disabled(url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 280)
        #endif
    }
}
