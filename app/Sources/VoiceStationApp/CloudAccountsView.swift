import AppKit
import VoiceStationClient
import VoiceStationCore
import SwiftUI

/// Settings > Cloud & accounts — ported from AI Station Alpha's multi-connection API & server panel
/// (15 standard API & local server presets, Keychain secret storage, live `/models` discovery,
/// custom headers/extra body/timeout/retries, ChatGPT plan, built-in fallback, and `models.dev` cache).
struct CloudAccountsView: View {
    @ObservedObject var state: AppState
    @ViewState private var editingConnection: ProviderConnection?
    @ViewState private var isNewConnection = false
    @ViewState private var selectedModels: [String: String] = [:]
    @ViewState private var keyDraft = KeychainDraft()
    @ViewState private var keyAccount = "OPENAI_API_KEY"
    @ViewState private var showLegacyKeys = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            activePlannerCard
            connectedAccountsCard
            addConnectionPresetsCard
            brainAndChatGPTCard
            modelsDevCard
            legacyKeysCard
        }
        .sheet(item: $editingConnection) { conn in
            ConnectionEditorSheet(
                initial: conn,
                isNew: isNewConnection,
                hasExistingKey: !isNewConnection && state.keyIsSaved(conn.keychainAccount),
                onSave: { updated, apiKey, clearKey in
                    state.saveConnection(updated, apiKey: apiKey, clearKey: clearKey)
                    editingConnection = nil
                },
                onCancel: {
                    editingConnection = nil
                }
            )
        }
    }

    // MARK: - Active Planner Banner

    var activePlannerCard: some View {
        StationGroupCard(title: "Active planner") {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(state.activePlannerSummary)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        StatusTag(
                            text: state.activePlannerIsLocal ? "Local" : "Cloud",
                            tone: state.activePlannerIsLocal ? .good : .accent,
                            showDot: true
                        )
                    }
                    Text("Spec: \(state.providerSpec)")
                        .font(T.mono)
                        .foregroundStyle(P.ink3)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if state.activePlanner != .builtin {
                    Button("Switch to built-in") {
                        state.activePlanner = .builtin
                        state.brainSettingsChanged()
                    }
                    .buttonStyle(SecondaryButton())
                }
            }
            .padding(.vertical, 12)
        }
    }

    // MARK: - Connected APIs & Local Servers

    var connectedAccountsCard: some View {
        StationGroupCard(title: "Connected APIs & servers") {
            if state.connections.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No API or local server connections added yet.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(P.ink2)
                    Text("Pick any provider preset below (Anthropic, OpenAI, Gemini, OpenRouter, DeepSeek, Groq, Mistral, xAI, Together, Ollama, LM Studio, vLLM, or any OpenAI-compatible URL).")
                        .font(T.callout)
                        .foregroundStyle(P.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 14)
            } else {
                ForEach(Array(state.connections.enumerated()), id: \.1.id) { idx, conn in
                    connectionRow(conn, divider: idx < state.connections.count - 1)
                }
            }
        }
    }

    func connectionRow(_ conn: ProviderConnection, divider: Bool) -> some View {
        let isRefreshing = state.refreshingConnectionIDs.contains(conn.id)
        let activeModelID: String? = {
            if case .connection(let cid, let mid) = state.activePlanner, cid == conn.id { return mid }
            return nil
        }()
        let allModels = conn.allModels
        let currentPick = selectedModels[conn.id] ?? activeModelID ?? allModels.first?.id ?? ""
        let keySaved = conn.keyless || state.keyIsSaved(conn.keychainAccount)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(conn.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        StatusTag(text: conn.effectiveKind.label, tone: .neutral)
                        if conn.isLoopback {
                            StatusTag(text: "Local server", tone: .good)
                        }
                        if activeModelID != nil {
                            StatusTag(text: "Active", tone: .accent, showDot: true)
                        }
                        if !keySaved {
                            StatusTag(text: "Key needed", tone: .warn)
                        }
                    }
                    Text(conn.baseUrl)
                        .font(T.mono)
                        .foregroundStyle(P.ink3)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Button {
                        state.refreshConnectionModels(id: conn.id)
                    } label: {
                        if isRefreshing {
                            ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                        } else {
                            Text("Refresh")
                        }
                    }
                    .buttonStyle(SecondaryButton())
                    .disabled(isRefreshing)

                    Button("Edit") {
                        isNewConnection = false
                        editingConnection = conn
                    }
                    .buttonStyle(SecondaryButton())

                    Button("Remove") {
                        state.removeConnection(id: conn.id)
                    }
                    .buttonStyle(LinkButton(color: P.danger))
                    .padding(.leading, 4)
                }
            }

            if let err = conn.lastError, !err.isEmpty {
                Text(err)
                    .font(T.callout)
                    .foregroundStyle(P.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                TextField("Model ID", text: Binding(
                    get: { currentPick },
                    set: { selectedModels[conn.id] = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .font(T.mono)
                .frame(maxWidth: 270)
                .help("Enter any model ID accepted by this server.")
                if !allModels.isEmpty {
                    Menu("Models") {
                        ForEach(allModels) { m in
                            let ctxNote = m.contextLength.map { " · \($0 / 1000)k" } ?? ""
                            let visNote = m.vision == true ? " · Vision" : ""
                            Button("\(m.displayName)\(ctxNote)\(visNote)") { selectedModels[conn.id] = m.id }
                        }
                    }.fixedSize()
                }

                let isUsingThis = activeModelID == currentPick && !currentPick.isEmpty
                Button(isUsingThis ? "In use" : "Use model") {
                    state.selectConnectionModel(connectionID: conn.id, modelID: currentPick)
                }
                .buttonStyle(PrimaryButton())
                .disabled(currentPick.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isUsingThis)

                Spacer(minLength: 0)
                if !conn.models.isEmpty {
                    Text("\(conn.models.count) model\(conn.models.count == 1 ? "" : "s")")
                        .font(T.caption)
                        .foregroundStyle(P.ink3)
                }
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            if divider { Divider().overlay(P.hairline) }
        }
    }

    // MARK: - Add a Connection Presets Grid

    var addConnectionPresetsCard: some View {
        let cols = [GridItem(.adaptive(minimum: 150), spacing: 8)]
        return StationGroupCard(title: "Add a connection") {
            VStack(alignment: .leading, spacing: 10) {
                Text("API keys are stored in your login Keychain. Voice Station uses them to list models and send requests to the selected service.")
                    .font(T.callout)
                    .foregroundStyle(P.ink3)
                LazyVGrid(columns: cols, alignment: .leading, spacing: 8) {
                    ForEach(ProviderPreset.all) { preset in
                        Button {
                            isNewConnection = true
                            editingConnection = ProviderConnection.from(preset: preset)
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(preset.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(P.ink)
                                        .lineLimit(1)
                                    Text(preset.isLocalServer ? "Local / OpenAI API" : preset.kind.label)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(P.ink3)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(P.action)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.surface))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).stroke(P.hairlineStrong, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 12)
        }
    }

    // MARK: - Brain & ChatGPT Plan

    var brainAndChatGPTCard: some View {
        StationGroupCard(title: "Brain, ChatGPT plan & quick built-in") {
            StationFieldRow(label: "Brain URL", help: state.brainNote ?? "Loopback WebSocket address for the Voice Station brain.") {
                HStack(spacing: 8) {
                    TextField("", text: $state.brainURL)
                        .font(T.mono)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 9).frame(width: 210, height: 30)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.surface))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).stroke(P.hairlineStrong, lineWidth: 1))
                    if case .unreachable = state.status {
                        Button("Retry") { state.connect() }.buttonStyle(SecondaryButton())
                    }
                }
            }
            StationFieldRow(label: "Start the brain automatically",
                            help: "When nothing answers at a local brain URL, Voice Station starts one with your active model and keys.") {
                Toggle("", isOn: $state.autoStartBrain).labelsHidden().accessibilityLabel("Start the brain automatically")
            }
            StationFieldRow(label: "Built-in provider", help: "Quick preset or Demo mode when no custom connection or local model is selected.") {
                HStack(spacing: 8) {
                    Picker("", selection: Binding(get: { state.provider }, set: { name in
                        state.useBuiltinProvider(name)
                    })) {
                        ForEach(BrainLaunch.providers, id: \.name) { Text($0.name).tag($0.name) }
                    }
                    .labelsHidden().frame(width: 120)
                    TextField("", text: $state.model)
                        .font(T.mono)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 9).frame(width: 150, height: 30)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.surface))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).stroke(P.hairlineStrong, lineWidth: 1))
                        .onSubmit {
                            state.activePlanner = .builtin
                            state.brainSettingsChanged()
                        }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                ModelPicksNote(provider: state.provider, model: state.model)
                ChatGPTPlanRow(state: state)
            }
            .padding(.vertical, 12)
        }
    }

    // MARK: - Model Catalogue (models.dev)

    var modelsDevCard: some View {
        let subtitle: String = {
            if let meta = state.modelsDevMeta {
                let rel = RelativeDateTimeFormatter()
                rel.unitsStyle = .short
                let ago = rel.localizedString(for: meta.fetchedAt, relativeTo: Date())
                return "\(meta.modelCount) models cached (\(ago)). Enriches context windows and vision flags."
            }
            return "Optional metadata catalogue (context windows & vision flags) fetched from models.dev."
        }()
        return StationGroupCard(title: "Model catalogue (models.dev)") {
            StationFieldRow(label: "Use models.dev metadata", help: subtitle, divider: state.modelsDevError != nil) {
                HStack(spacing: 8) {
                    Button(state.modelsDevLoading ? "Refreshing…" : "Refresh") {
                        state.refreshModelsDevCatalog()
                    }
                    .buttonStyle(SecondaryButton())
                    .disabled(state.modelsDevLoading || !state.modelsDevEnabled)
                    Toggle("", isOn: $state.modelsDevEnabled).labelsHidden()
                        .fixedSize()
                        .accessibilityLabel("Use models.dev metadata")
                }
            }
            if let err = state.modelsDevError {
                Text(err).font(T.callout).foregroundStyle(P.danger).padding(.vertical, 8)
            }
        }
    }

    // MARK: - Legacy Keychain Keys (OpenAI voice/safety & built-in providers)

    var legacyKeysCard: some View {
        StationGroupCard(title: "Built-in & voice API keys (Keychain)") {
            StationFieldRow(label: "Key account", help: "Used by built-in providers, OpenAI cloud speech-to-text, and OpenAI spoken replies.") {
                Picker("", selection: $keyAccount) {
                    ForEach(BrainLaunch.keyAccounts, id: \.self) { Text($0).font(T.mono) }
                }
                .labelsHidden().frame(width: 210)
                .onChange(of: keyAccount) { _, _ in keyDraft = KeychainDraft() }
            }
            if KeychainStore.has(account: keyAccount) && !keyDraft.replacing {
                StationFieldRow(label: "Saved in Keychain", help: "Stored encrypted in your macOS login Keychain.", divider: false) {
                    HStack(spacing: 8) {
                        StatusTag(text: "Saved", tone: .good)
                        Button("Replace") { keyDraft.beginReplacement() }.buttonStyle(SecondaryButton())
                    }
                }
            } else {
                StationFieldRow(label: "API key", help: "Handed only to the local brain as an environment variable.", divider: false) {
                    HStack(spacing: 8) {
                        SecureField("Paste the key", text: $keyDraft.value)
                            .textFieldStyle(.plain)
                            .font(T.mono)
                            .padding(.horizontal, 9).frame(width: 200, height: 30)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.surface))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).stroke(P.hairlineStrong, lineWidth: 1))
                        Button("Save") {
                            if keyDraft.save(using: { KeychainStore.save($0, account: keyAccount) }) {
                                state.keySaved(account: keyAccount)
                            }
                        }
                        .buttonStyle(PrimaryButton())
                        .disabled(!keyDraft.canSave)
                    }
                }
            }
            if keyDraft.saveFailed {
                Text("Could not save to Keychain. Try again.").font(T.callout).foregroundStyle(P.danger)
                    .padding(.vertical, 8)
            }
        }
    }
}

// MARK: - Connection Editor Sheet

struct ConnectionEditorSheet: View {
    let initial: ProviderConnection
    let isNew: Bool
    let hasExistingKey: Bool
    let onSave: (ProviderConnection, String?, Bool) -> Void
    let onCancel: () -> Void

    @ViewState private var name: String
    @ViewState private var baseUrl: String
    @ViewState private var apiKey = ""
    @ViewState private var clearKey = false
    @ViewState private var keyless: Bool
    @ViewState private var wireProtocol: ProviderWireProtocol
    @ViewState private var customModelsText: String
    @ViewState private var headersText: String
    @ViewState private var extraBodyText: String
    @ViewState private var timeoutText: String
    @ViewState private var retriesText: String
    @ViewState private var showAdvanced = false
    @ViewState private var errorMessage: String?

    init(initial: ProviderConnection, isNew: Bool, hasExistingKey: Bool,
         onSave: @escaping (ProviderConnection, String?, Bool) -> Void,
         onCancel: @escaping () -> Void) {
        self.initial = initial
        self.isNew = isNew
        self.hasExistingKey = hasExistingKey
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: initial.name)
        let custom = initial.preset == "custom" && isNew
        _baseUrl = State(initialValue: custom ? "" : initial.baseUrl)
        _keyless = State(initialValue: custom ? false : initial.keyless)
        _wireProtocol = State(initialValue: initial.preset == "custom" && initial.wireProtocol == .auto
            ? .chatCompletions : initial.wireProtocol)
        _customModelsText = State(initialValue: initial.customModelIds.joined(separator: "\n"))
        _headersText = State(initialValue: ProviderValidation.formatHeaderLines(initial.headers))
        _extraBodyText = State(initialValue: initial.extraBodyJSON)
        _timeoutText = State(initialValue: initial.timeoutSeconds.map(String.init) ?? "")
        _retriesText = State(initialValue: initial.retries.map(String.init) ?? "")
        _showAdvanced = State(initialValue: !initial.headers.isEmpty || !initial.extraBodyJSON.isEmpty || initial.timeoutSeconds != nil || initial.retries != nil || initial.wireProtocol != .auto)
    }

    var presetMeta: ProviderPreset? { ProviderPreset.named(initial.preset) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "Connect \(initial.name)" : "Edit \(initial.name)")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(P.ink)
                    if let note = presetMeta?.note {
                        Text(note).font(T.callout).foregroundStyle(P.ink3)
                    }
                }
                Spacer()
                if let keyUrl = presetMeta?.keyUrl, let url = URL(string: keyUrl) {
                    Button("Get API key ↗") { NSWorkspace.shared.open(url) }
                        .buttonStyle(LinkButton(color: P.action))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(P.surfaceChrome)
            Divider().overlay(P.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    labeledField("Name") {
                        TextField("Connection name", text: $name)
                            .textFieldStyle(.plain)
                            .font(T.body)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSubtle))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                    }

                    if initial.preset == "custom" {
                        labeledField("API format") {
                            Picker("API format", selection: $wireProtocol) {
                                ForEach(ProviderWireProtocol.allCases.filter { $0 != .auto }) { p in
                                    Text(p.title).tag(p)
                                }
                            }.labelsHidden()
                        }
                    }
                    labeledField("Base URL", help: "Use the API root, including its version path. HTTPS is required outside localhost.") {
                        TextField("https://api.example.com/v1", text: $baseUrl)
                            .textFieldStyle(.plain)
                            .font(T.mono)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSubtle))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                    }

                    if wireProtocol == .chatCompletions || (wireProtocol == .auto && initial.kind == .openaiCompat) {
                        Toggle("No API key required", isOn: $keyless)
                            .toggleStyle(CanopySwitch())
                    }

                    if !keyless {
                        labeledField("API key (stored in macOS Keychain)",
                                     help: hasExistingKey && !clearKey ? "A key is already saved in Keychain. Leave blank to keep it, or paste a new key to replace it." : "Encrypted in your login Keychain; never written to files.") {
                            HStack(spacing: 8) {
                                SecureField(hasExistingKey && !clearKey ? "Saved in Keychain (paste to replace)" : "sk-…", text: $apiKey)
                                    .textFieldStyle(.plain)
                                    .font(T.mono)
                                    .padding(.horizontal, 10).frame(height: 30)
                                    .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSubtle))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                                if hasExistingKey && !clearKey {
                                    Button("Clear") { clearKey = true; apiKey = "" }
                                        .buttonStyle(SecondaryButton())
                                }
                            }
                        }
                    }

                    labeledField("Custom model IDs (optional, one per line)",
                                 help: "Added alongside models returned by /models, or used when a server doesn't list models.") {
                        TextEditor(text: $customModelsText)
                            .font(T.mono)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 60)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSubtle))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                    }

                    DisclosureGroup("Advanced request options (protocol, headers, extra JSON, retries)", isExpanded: $showAdvanced) {
                        VStack(alignment: .leading, spacing: 12) {
                            if initial.kind != .anthropic && initial.preset != "custom" {
                                labeledField("Wire protocol") {
                                    Picker("", selection: $wireProtocol) {
                                        ForEach(ProviderWireProtocol.allCases) { p in
                                            Text(p.title).tag(p)
                                        }
                                    }
                                    .labelsHidden()
                                }
                            }

                            labeledField("Custom HTTP headers (one `Name: value` per line)",
                                         help: "Auth headers (Authorization, x-api-key, api-key) are blocked here — use the API key field.") {
                                TextEditor(text: $headersText)
                                    .font(T.mono)
                                    .scrollContentBackground(.hidden)
                                    .padding(6)
                                    .frame(height: 58)
                                    .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSubtle))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                            }

                            labeledField("Extra JSON body fields",
                                         help: "Merged into each request (cannot override model, messages, input, tools, stream, contents).") {
                                TextEditor(text: $extraBodyText)
                                    .font(T.mono)
                                    .scrollContentBackground(.hidden)
                                    .padding(6)
                                    .frame(height: 58)
                                    .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSubtle))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                            }

                            HStack(spacing: 12) {
                                labeledField("Timeout (seconds)") {
                                    TextField("30", text: $timeoutText)
                                        .textFieldStyle(.plain)
                                        .font(T.mono)
                                        .padding(.horizontal, 10).frame(height: 28)
                                        .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSubtle))
                                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                                }
                                labeledField("Retries (0–5)") {
                                    TextField("0", text: $retriesText)
                                        .textFieldStyle(.plain)
                                        .font(T.mono)
                                        .padding(.horizontal, 10).frame(height: 28)
                                        .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSubtle))
                                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(P.ink2)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(T.callout)
                            .foregroundStyle(P.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }
            .background(P.surface)

            Divider().overlay(P.hairline)
            HStack {
                Button("Cancel", action: onCancel).buttonStyle(SecondaryButton())
                Spacer()
                Button(isNew ? "Save & fetch models" : "Save changes") { validateAndSave() }
                    .buttonStyle(PrimaryButton())
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(P.surfaceChrome)
        }
        .frame(width: 520, height: 520)
        .onChange(of: wireProtocol) { _, protocolChoice in
            if protocolChoice != .chatCompletions && protocolChoice != .auto { keyless = false }
        }
    }

    func labeledField<Content: View>(_ label: String, help: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(P.ink)
            content()
            if let help {
                Text(help).font(T.caption).foregroundStyle(P.ink3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func validateAndSave() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            errorMessage = "Enter a name for this connection."
            return
        }
        if let urlErr = ProviderValidation.validateBaseURL(baseUrl) {
            errorMessage = urlErr
            return
        }
        let parsedHeaders = ProviderValidation.parseHeaderLines(headersText)
        if let hErr = parsedHeaders.error {
            errorMessage = hErr
            return
        }
        if let bErr = ProviderValidation.validateExtraBody(extraBodyText) {
            errorMessage = bErr
            return
        }
        let trimmedTimeout = timeoutText.trimmingCharacters(in: .whitespacesAndNewlines)
        var timeoutVal: Int? = nil
        if !trimmedTimeout.isEmpty {
            guard let t = Int(trimmedTimeout), t >= 5, t <= 600 else {
                errorMessage = "Timeout must be between 5 and 600 seconds."
                return
            }
            timeoutVal = t
        }
        let trimmedRetries = retriesText.trimmingCharacters(in: .whitespacesAndNewlines)
        var retriesVal: Int? = nil
        if !trimmedRetries.isEmpty {
            guard let r = Int(trimmedRetries), r >= 0, r <= 5 else {
                errorMessage = "Retries must be between 0 and 5."
                return
            }
            retriesVal = r
        }

        let customIDs = customModelsText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var updated = initial
        updated.name = cleanName
        updated.baseUrl = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.keyless = keyless
        updated.wireProtocol = wireProtocol
        updated.customModelIds = customIDs
        updated.headers = parsedHeaders.headers
        updated.extraBodyJSON = extraBodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.timeoutSeconds = timeoutVal
        updated.retries = retriesVal
        updated.lastError = nil
        let changedEndpoint = updated.baseUrl != initial.baseUrl || updated.effectiveKind != initial.effectiveKind
        if changedEndpoint { updated.models = [] }
        let newKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !keyless && newKey.isEmpty && (changedEndpoint || !hasExistingKey || clearKey) {
            errorMessage = changedEndpoint && hasExistingKey
                ? "Enter a key for the new endpoint. The previous key stays with the original endpoint."
                : "Enter an API key or choose a server that requires no key."
            return
        }
        onSave(updated, newKey.isEmpty ? nil : newKey, keyless)
    }
}
