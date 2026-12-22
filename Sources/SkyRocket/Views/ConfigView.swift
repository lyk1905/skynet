import SwiftUI
import SkyRocketCore

struct ConfigView: View {
    @Bindable var store: SkyRocketStore

    enum SubTab: String, CaseIterable, Identifiable {
        case rules = "Rules"
        case raw = "Raw Config"
        var id: String { rawValue }
    }

    @State private var subTab: SubTab = .rules
    @State private var testInput: String = "api.github.com"
    @State private var searchText: String = ""
    @State private var rawDraft: String = ""
    @State private var showingAddRule = false
    @State private var editingRule: RoutingRule?
    @State private var statusBanner: String?

    private var testMatchResult: RuleMatchResult? {
        let trimmed = testInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return store.evaluateRule(for: trimmed)
    }

    private var filteredRules: [RoutingRule] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return store.rules }
        return store.rules.filter {
            $0.formattedLine.lowercased().contains(query) || $0.comment.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Picker("Preview only · VPN uses global proxy", selection: Binding(
                    get: { store.routingMode }, set: { store.setRoutingMode($0) }
                )) {
                    ForEach(RoutingMode.allCases) { Text($0.rawValue).tag($0) }
                }
                ruleMatcherCard

                Picker("View", selection: $subTab) {
                    ForEach(SubTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            #if os(iOS)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
            #else
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 10)
            #endif
            .frame(maxWidth: 880)

            if subTab == .rules {
                rulesEditorSection
            } else {
                rawConfigSection
            }
        }
        .background(SkyPalette.canvas)
        .navigationTitle("Config")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if subTab == .rules {
                    Button {
                        showingAddRule = true
                    } label: {
                        Label("Add Rule", systemImage: "plus")
                    }
                }
                Menu {
                    Button("Reset Default Rules") {
                        store.resetRulesToDefault()
                        rawDraft = store.rawConfigText
                        showBanner("Restored built-in default rules")
                    }
                    Button("Copy Raw Config") {
                        ClipboardHelper.copy(store.rawConfigText)
                        showBanner("Copied .conf to clipboard")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            rawDraft = store.rawConfigText
        }
        .onChange(of: subTab) { _, newValue in
            if newValue == .raw {
                rawDraft = store.rawConfigText
            }
        }
        .sheet(isPresented: $showingAddRule) {
            RuleEditorSheet { newRule in
                store.addRule(newRule)
                showBanner("Added \(newRule.formattedLine)")
            }
        }
        .sheet(item: $editingRule) { rule in
            RuleEditorSheet(existingRule: rule) { updated in
                store.updateRule(updated)
                showBanner("Updated rule")
            }
        }
    }

    // MARK: - Live Rule Match Tester

    private var ruleMatcherCard: some View {
        SkyCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Offline rule preview", systemImage: "magnifyingglass.circle")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if let result = testMatchResult {
                        HStack(spacing: 6) {
                            PolicyBadge(policy: result.policy)
                            Text("\(result.evaluationMicros) µs")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Enter domain or IP (e.g. api.github.com, 192.168.1.1)", text: $testInput)
                        .textFieldStyle(.roundedBorder)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif

                    if !testInput.isEmpty {
                        Button {
                            testInput = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["api.github.com", "192.168.1.1", "ads.doubleclick.net", "www.baidu.com", "223.5.5.5"], id: \.self) { sample in
                            Button(sample) {
                                testInput = sample
                            }
                            .font(.caption2.monospaced())
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }

                if let result = testMatchResult {
                    HStack(spacing: 8) {
                        Text(result.ruleSummary)
                            .font(.caption.monospaced())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        Text(result.reason)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(SkyPalette.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    // MARK: - Rules List Editor

    private var rulesEditorSection: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(.secondary)
                TextField("Filter \(store.rules.count) rules...", text: $searchText)
                    .textFieldStyle(.plain)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(SkyPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SkyPalette.hairline, lineWidth: 1))
            .padding(.horizontal, 16)
            .frame(maxWidth: 920)

            List {
                ForEach(filteredRules) { rule in
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { rule.isEnabled },
                            set: { _ in store.toggleRule(rule) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(rule.type.rawValue)
                                    .font(.caption2.monospaced().weight(.semibold))
                                    .foregroundStyle(.secondary)
                                if !rule.value.isEmpty {
                                    Text(rule.value)
                                        .font(.subheadline.monospaced())
                                        .lineLimit(1)
                                }
                            }
                            if !rule.comment.isEmpty {
                                Text(rule.comment)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .opacity(rule.isEnabled ? 1.0 : 0.45)

                        Spacer()

                        PolicyBadge(policy: rule.policy)
                            .opacity(rule.isEnabled ? 1.0 : 0.45)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        editingRule = rule
                    }
                    .contextMenu {
                        Button("Edit Rule") { editingRule = rule }
                        Button(rule.isEnabled ? "Disable" : "Enable") { store.toggleRule(rule) }
                        Divider()
                        Button("Delete", role: .destructive) { store.deleteRule(rule) }
                    }
                }
                .onDelete { offsets in
                    if searchText.isEmpty {
                        store.deleteRules(at: offsets)
                    } else {
                        for idx in offsets {
                            store.deleteRule(filteredRules[idx])
                        }
                    }
                }
                .onMove { source, destination in
                    if searchText.isEmpty {
                        store.moveRules(from: source, to: destination)
                    }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #else
            .listStyle(.inset)
            #endif
        }
    }

    // MARK: - Raw Config Editor

    private var rawConfigSection: some View {
        VStack(spacing: 10) {
            TextEditor(text: $rawDraft)
                .font(.system(.caption, design: .monospaced))
                .padding(10)
                .background(SkyPalette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SkyPalette.hairline, lineWidth: 1))

            HStack {
                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                Spacer()
                Button("Revert") {
                    rawDraft = store.rawConfigText
                    showBanner("Reverted changes")
                }
                .buttonStyle(.bordered)

                Button("Apply Config") {
                    let count = store.applyRawConfig(rawDraft)
                    rawDraft = store.rawConfigText
                    showBanner("Applied \(count) rule(s)")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: 920)
    }

    private func showBanner(_ text: String) {
        statusBanner = text
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if statusBanner == text { statusBanner = nil }
        }
    }
}

struct RuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existingRule: RoutingRule?
    let onSave: (RoutingRule) -> Void

    @State private var type: RuleType
    @State private var value: String
    @State private var policy: RulePolicy
    @State private var isEnabled: Bool
    @State private var noResolve: Bool
    @State private var comment: String

    init(existingRule: RoutingRule? = nil, onSave: @escaping (RoutingRule) -> Void) {
        self.existingRule = existingRule
        self.onSave = onSave
        _type = State(initialValue: existingRule?.type ?? .domainSuffix)
        _value = State(initialValue: existingRule?.value ?? "")
        _policy = State(initialValue: existingRule?.policy ?? .proxy)
        _isEnabled = State(initialValue: existingRule?.isEnabled ?? true)
        _noResolve = State(initialValue: existingRule?.noResolve ?? false)
        _comment = State(initialValue: existingRule?.comment ?? "")
    }

    private var isValid: Bool {
        !type.requiresValue || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Rule Definition") {
                    Picker("Type", selection: $type) {
                        ForEach(RuleType.allCases) { ruleType in
                            Text(ruleType.rawValue).tag(ruleType)
                        }
                    }

                    if type.requiresValue {
                        TextField(type.placeholder, text: $value)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            #endif
                    }

                    Picker("Policy", selection: $policy) {
                        ForEach(RulePolicy.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Options") {
                    Toggle("Enabled", isOn: $isEnabled)
                    if type == .ipCidr || type == .ipCidr6 || type == .geoIP {
                        Toggle("No-Resolve", isOn: $noResolve)
                    }
                    TextField("Comment (optional)", text: $comment)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(existingRule == nil ? "Add Rule" : "Edit Rule")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let rule = RoutingRule(
                            id: existingRule?.id ?? UUID(),
                            type: type,
                            value: type.requiresValue ? value.trimmingCharacters(in: .whitespacesAndNewlines) : "",
                            policy: policy,
                            isEnabled: isEnabled,
                            noResolve: noResolve,
                            comment: comment.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        onSave(rule)
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 340)
        #endif
    }
}
