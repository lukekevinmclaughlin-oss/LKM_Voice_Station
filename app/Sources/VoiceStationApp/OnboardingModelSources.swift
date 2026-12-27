import AppKit
import SwiftUI
import VoiceStationClient
import VoiceStationCore

/// Both choices use the same local library and saved connections as Settings.
struct OnboardingModelSources: View {
    @ObservedObject var state: AppState
    @Environment(\.onboardingStatic) private var isStatic
    @ViewState private var selectedFile: String?
    @ViewState private var selectedAPI: String?
    @ViewState private var modelID = ""
    @ViewState private var editor: ProviderConnection?
    @ViewState private var folderNote: String?

    private var file: LocalModelEntry? {
        let models = state.localScan.models
        return models.first { $0.id == (selectedFile ?? state.directModelID) } ?? models.first
    }

    private var connection: ProviderConnection? {
        if let selectedAPI { return state.connections.first { $0.id == selectedAPI } }
        if case .connection(let id, _) = state.activePlanner {
            return state.connections.first { $0.id == id }
        }
        return state.connections.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            local
            Divider()
            api
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(OB.card))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(OB.line, lineWidth: 1))
        .onAppear {
            if case .connection(_, let id) = state.activePlanner { modelID = id }
            if !isStatic, state.defaults === UserDefaults.standard, state.localScan.roots.isEmpty, !state.scanningLocal {
                state.rescanLocalModels()
            }
        }
        .sheet(item: $editor) { draft in
            let isNew = !state.connections.contains { $0.id == draft.id }
            ConnectionEditorSheet(initial: draft, isNew: isNew,
                                  hasExistingKey: !isNew && state.keyIsSaved(draft.keychainAccount),
                                  onSave: { saved, key, clear in
                state.saveConnection(saved, apiKey: key, clearKey: clear)
                selectedAPI = saved.id
                modelID = saved.customModelIds.first ?? ""
                editor = nil
            }, onCancel: { editor = nil })
        }
    }

    @ViewBuilder private var local: some View {
        HStack(spacing: 10) {
            Label("Local model", systemImage: "desktopcomputer").font(.headline).foregroundStyle(OB.ink)
            Spacer()
            Button("Open models folder") { state.openModelsFolder() }
                .help(state.localSettings.downloadDir)
                .obControl("Open models folder", hint: "Opens Voice Station’s local model folder in Finder")
            Button("Add folder…") {
                if let path = AppState.pickFolder(title: "Choose a GGUF or MLX folder", prompt: "Add folder") {
                    state.addLocalFolder(path) { found in
                        selectedFile = found.first?.id
                        folderNote = found.isEmpty ? "No complete GGUF or MLX model found in this folder." : nil
                    }
                }
            }
            .obControl("Add folder…", hint: "Scans a GGUF or MLX folder in place without copying its files")
            Button(state.scanningLocal ? "Scanning…" : "Rescan") {
                folderNote = nil
                state.localLoadError = nil
                state.rescanLocalModels()
            }.disabled(state.scanningLocal)
                .obControl("Rescan", hint: "Checks for new and changed models in your folders")
        }.buttonStyle(OBTextButton(accent: true))
        Text("Copy a GGUF file or MLX folder into the models folder, then rescan. No Ollama or API key needed.")
            .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
        if case .loading(let item, let message) = state.localEngine.state {
            HStack {
                ProgressView().controlSize(.small)
                Text(message + " " + item.displayName).lineLimit(1)
                Spacer()
                Button("Cancel") { state.unloadLocalModel() }.buttonStyle(OBTextButton())
            }
        } else if let file {
            let active = state.directModelID == file.id && state.localEngine.loaded?.model.id == file.id
            HStack(spacing: 10) {
                if isStatic {
                    OBFieldLook(text: "\(file.displayName) · \(file.source.title)", menu: true)
                } else {
                    Picker("Local model", selection: Binding(get: { file.id }, set: {
                        selectedFile = $0
                        state.localLoadError = nil
                        folderNote = nil
                    })) {
                        ForEach(state.localScan.models) { entry in
                            Text("\(entry.displayName) · \(entry.source.title)").tag(entry.id)
                        }
                    }.labelsHidden().help(file.path)
                        .obControl("Local model", hint: "Select a model, then choose Load and use", value: file.displayName)
                }
                Button(active ? "In use" : "Load & use") { state.loadAndUseLocalModel(file) }
                    .buttonStyle(OBSecondaryButton()).disabled(active)
                    .obControl(active ? "In use" : "Load & use", hint: "Starts this model on this Mac and selects it for planning")
            }
            let fit = LocalMemoryFit.estimate(weightsBytes: file.sizeBytes, contextLimit: state.localSettings.contextLimit)
            let runtime = file.format == .gguf ? "GGUF via llama.cpp" : "MLX"
            Text("\(runtime)  ·  \(LocalMemoryFit.formatBytes(file.sizeBytes))  ·  \(fit.verdict.rawValue)  ·  \(file.isVision ? "Vision" : "Text only")")
                .font(.callout).foregroundStyle(OB.ink2)
            let engines = state.localEngine.runtimes
            if !isStatic && !state.scanningLocal && file.format == .gguf && !engines.hasLlamaServer {
                Text("Install llama.cpp to load GGUF files, then rescan.").font(.callout).foregroundStyle(OB.ink2)
            } else if !isStatic && !state.scanningLocal && file.format == .mlx && (!engines.hasMLX || (file.isVision && !engines.mlxHasVLM)) {
                Text(file.isVision ? "Install mlx-vlm to load this vision model." : "Install mlx-lm to load this model.")
                    .font(.callout).foregroundStyle(OB.ink2)
            }
            if !file.isVision {
                Text(file.format == .gguf ? "Screen tasks need a vision model and its matching mmproj file." :
                     "Choose a vision model for tasks that need to see your screen.")
                    .font(.callout).foregroundStyle(OB.ink2)
            }
        }
        if let error = state.localLoadError ?? folderNote {
            Text(error).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var api: some View {
        HStack {
            Label("Custom API", systemImage: "network").font(.headline).foregroundStyle(OB.ink)
            Spacer()
            if let connection {
                Button("Edit") { editor = connection }.buttonStyle(OBTextButton(accent: true))
            }
            Button("Add custom server…") {
                if let preset = ProviderPreset.named("custom") { editor = ProviderConnection.from(preset: preset) }
            }.buttonStyle(OBTextButton(accent: true))
                .obControl("Add custom server…", hint: "Choose an API format and enter your server’s URL, credentials and model IDs")
        }
        if let connection {
            let id = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            let active = state.activePlanner == .connection(connectionID: connection.id, modelID: id)
            HStack(spacing: 8) {
                Picker("Server", selection: Binding(get: { connection.id }, set: {
                    selectedAPI = $0
                    modelID = ""
                })) {
                    ForEach(state.connections) { Text($0.name).tag($0.id) }
                }.labelsHidden().frame(maxWidth: 175).help(connection.baseUrl)
                TextField("Model ID", text: $modelID).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("API model ID")
                    .accessibilityHint("Enter the model ID used by this server or choose one from Models")
                let chatChoices = connection.enabledChatModels
                let menuChoices = chatChoices.isEmpty ? connection.enabledModels : chatChoices
                if !menuChoices.isEmpty {
                    Menu("Models") {
                        ForEach(menuChoices) { m in
                            let suffix = m.capabilityBadges.isEmpty ? "" : " [\(m.capabilityBadges.joined(separator: ", "))]"
                            Button("\(m.displayName)\(suffix)") { modelID = m.id }
                        }
                    }.fixedSize()
                }
                Button(active ? "In use" : "Use model") {
                    state.selectConnectionModel(connectionID: connection.id, modelID: id)
                }.buttonStyle(OBSecondaryButton()).disabled(active || id.isEmpty)
            }
            if state.refreshingConnectionIDs.contains(connection.id) {
                Text("Fetching models…").font(.callout).foregroundStyle(OB.ink2)
            } else if let error = connection.lastError {
                Text("Couldn’t list models. Enter a model ID manually. \(error)").font(.callout)
                    .foregroundStyle(OB.ink2).lineLimit(3).help(error)
            }
        } else {
            Text("Connect a compatible endpoint with its base URL and model ID. API keys are saved in Keychain.")
                .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }
}
