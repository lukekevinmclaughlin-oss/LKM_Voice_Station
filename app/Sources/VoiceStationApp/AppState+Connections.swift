import AppKit
import Foundation
import VoiceStationClient
import VoiceStationCore

/// Cloud & server API connections, in-place local model scanning, direct local LLM loading,
/// `models.dev` metadata cache, and Hugging Face downloads on `AppState`.
extension AppState {
    // MARK: - Active Planner Summary & Brain Env

    /// Human-readable active planner title shown in the popover and Settings header.
    var activePlannerSummary: String {
        switch activePlanner {
        case .builtin:
            let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if provider == "Demo" { return "Demo (scripted)" }
            if provider == ChatGPTPlan.providerName { return ChatGPTPlan.providerName }
            let eff = m.isEmpty ? BrainLaunch.provider(named: provider).defaultModel : m
            return "\(provider) · \(eff)"
        case .connection(let cid, let mid):
            if let conn = connections.first(where: { $0.id == cid }) {
                return "\(conn.name) · \(mid)"
            }
            return mid
        case .localModel(let id, let name):
            if let loaded = localEngine.loaded, loaded.model.id == id {
                return "Local (\(loaded.engineLabel)) · \(loaded.model.displayName)"
            }
            return "Local · \(name) (not loaded)"
        }
    }

    var directModelID: String? {
        if case .localModel(let id, _) = activePlanner { return id }
        return nil
    }

    var localLoading: Bool {
        if case .loading = localEngine.state { return true }
        return false
    }

    func openModelsFolder() {
        let dir = URL(fileURLWithPath: localSettings.downloadDir, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            localLoadError = NSWorkspace.shared.open(dir) ? nil : "Finder could not open the models folder."
        } catch { localLoadError = error.localizedDescription }
    }

    var activePlannerIsLocal: Bool {
        switch activePlanner {
        case .localModel: return true
        case .connection(let cid, _):
            return connections.first(where: { $0.id == cid })?.isLoopback ?? false
        case .builtin:
            return provider == "Local" || provider == "Demo"
        }
    }

    /// Extra environment variables handed ONLY to the locally managed brain process (never over the network).
    func brainExtraEnvironment() -> [String: String] {
        guard !firstLook else { return [:] }
        switch activePlanner {
        case .builtin:
            return [:]
        case .connection(let cid, let mid):
            guard let conn = connections.first(where: { $0.id == cid }) else { return [:] }
            let key = conn.keyless ? nil : KeychainStore.read(account: conn.keychainAccount)
            return conn.brainLaunch(modelId: mid, apiKey: key).env
        case .localModel:
            guard let loaded = localEngine.loaded, loaded.model.id == directModelID else { return [:] }
            localEngine.touchActivity()
            return loaded.brainLaunch.env
        }
    }

    // MARK: - API & Server Connections (Cloud & accounts)

    func saveConnection(_ connection: ProviderConnection, apiKey: String?, clearKey: Bool,
                        autoRefresh: Bool = true) {
        if clearKey {
            KeychainStore.delete(account: connection.keychainAccount)
            AppState.keyPresence.clear()
        } else if let raw = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            KeychainStore.save(raw, account: connection.keychainAccount)
            AppState.keyPresence.clear()
        }
        if let idx = connections.firstIndex(where: { $0.id == connection.id }) {
            if live, case .connection(let id, _) = activePlanner, id == connection.id {
                endLive(notify: true)
            }
            connections[idx] = connection
        } else {
            connections.append(connection)
        }
        if case .connection(let cid, _) = activePlanner, cid == connection.id {
            brainSettingsChanged()
        }
        if autoRefresh {
            refreshConnectionModels(id: connection.id)
        }
    }

    func removeConnection(id: String) {
        if let conn = connections.first(where: { $0.id == id }) {
            KeychainStore.delete(account: conn.keychainAccount)
            AppState.keyPresence.clear()
        }
        connections.removeAll { $0.id == id }
        specialistSlots.removeConnection(id: id)
        if case .connection(let cid, _) = activePlanner, cid == id {
            activePlanner = .builtin
            brainSettingsChanged()
        }
    }

    func refreshConnectionModels(id: String) {
        guard let conn = connections.first(where: { $0.id == id }) else { return }
        refreshingConnectionIDs.insert(id)
        let key = conn.keyless ? nil : KeychainStore.read(account: conn.keychainAccount)
        ProviderClient.fetchModels(connection: conn, apiKey: key) { [weak self] result in
            guard let self else { return }
            self.refreshingConnectionIDs.remove(id)
            guard let idx = self.connections.firstIndex(where: { $0.id == id }),
                  self.connections[idx].baseUrl == conn.baseUrl,
                  self.connections[idx].effectiveKind == conn.effectiveKind else { return }
            switch result {
            case .success(var models):
                // Enrich context/vision metadata from models.dev cache if enabled (preserving dynamic workflows).
                if self.modelsDevEnabled, let meta = self.modelsDevMeta {
                    for i in models.indices {
                        if let entry = meta.models[models[i].id] {
                            if models[i].contextLength == nil { models[i].contextLength = entry.contextLength }
                            if models[i].vision == nil { models[i].vision = entry.vision }
                            if models[i].name == nil { models[i].name = entry.name }
                        }
                    }
                }
                self.connections[idx].applyRefreshedModels(models)
                self.connections[idx].lastError = nil
            case .failure(let err):
                self.connections[idx].lastError = err.localizedDescription
            }
        }
    }

    func setConnectionModelEnabled(connectionID: String, modelID: String, enabled: Bool) {
        guard let idx = connections.firstIndex(where: { $0.id == connectionID }) else { return }
        connections[idx].setModelEnabled(modelID, enabled: enabled)
    }

    func enableAllConnectionModels(id: String) {
        guard let idx = connections.firstIndex(where: { $0.id == id }) else { return }
        connections[idx].enableAllAvailableModels()
    }

    func selectSpecialistSlot(_ slot: SpecialistSlotKind, connectionID: String, modelID: String) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = connections.firstIndex(where: { $0.id == connectionID }) else { return }
        if slot == .speech && !connections[idx].supportsSpeechExecution { return }
        if !connections[idx].isModelEnabled(trimmed) {
            connections[idx].setModelEnabled(trimmed, enabled: true)
        }
        specialistSlots[slot] = SpecialistSlotChoice(connectionID: connectionID, modelID: trimmed)
        if slot == .speech { speechChanged() }
    }

    func clearSpecialistSlot(_ slot: SpecialistSlotKind) {
        specialistSlots[slot] = nil
        if slot == .speech { speechChanged() }
    }

    func availableSpecialistChoices(for slot: SpecialistSlotKind) -> [(connection: ProviderConnection, model: ProviderModelInfo)] {
        var out: [(connection: ProviderConnection, model: ProviderModelInfo)] = []
        for conn in connections where conn.enabled {
            for m in conn.enabledModels(for: slot) {
                out.append((connection: conn, model: m))
            }
        }
        return out
    }

    func selectConnectionModel(connectionID: String, modelID: String) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, connections.contains(where: { $0.id == connectionID }) else { return }
        providerPickedForMe = false
        activePlanner = .connection(connectionID: connectionID, modelID: trimmed)
        brainSettingsChanged()
    }

    func useBuiltinProvider(_ name: String, model chosenModel: String? = nil) {
        providerPickedForMe = false
        activePlanner = .builtin
        provider = name
        model = chosenModel ?? ModelChoice.preselectedModel(provider: name)
        brainSettingsChanged()
    }

    func refreshModelsDevCatalog() {
        guard !modelsDevLoading else { return }
        modelsDevLoading = true
        modelsDevError = nil
        ModelsDevCatalog.refresh { [weak self] result in
            guard let self else { return }
            self.modelsDevLoading = false
            switch result {
            case .success(let meta):
                self.modelsDevMeta = meta
            case .failure(let err):
                self.modelsDevError = err.localizedDescription
            }
        }
    }

    // MARK: - Local Model Discovery, User Folders & Direct Engine Loading

    func rescanLocalModels(completion: ((LocalModelScanner.ScanResult) -> Void)? = nil) {
        let settings = localSettings
        scanningLocal = true
        localEngine.refreshRuntimes()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = LocalModelScanner.scan(settings: settings)
            DispatchQueue.main.async {
                guard let self else { return }
                self.localScan = result
                self.scanningLocal = false
                completion?(result)
            }
        }
    }

    /// Add a user-selected folder (either a library folder or a single MLX/GGUF model folder) and scan it in place.
    /// If `autoLoadIfSingle` is true and the folder yields exactly one model, loads it into Voice Station immediately.
    func addLocalFolder(_ rawPath: String, autoLoadIfSingle: Bool = false,
                        onFolderModels: (([LocalModelEntry]) -> Void)? = nil) {
        let norm = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: norm, isDirectory: &isDir), isDir.boolValue else { return }
        if !localSettings.extraFolders.contains(norm) && localSettings.downloadDir != norm {
            localSettings.extraFolders.append(norm)
        }
        rescanLocalModels { [weak self] result in
            guard let self else { return }
            let realNorm = URL(fileURLWithPath: norm).resolvingSymlinksInPath().path
            let prefix = realNorm.hasSuffix("/") ? realNorm : realNorm + "/"
            let matched = result.models.filter { entry in
                let entryPath = URL(fileURLWithPath: entry.path).resolvingSymlinksInPath().path
                let entryFolder = URL(fileURLWithPath: entry.folderPath).resolvingSymlinksInPath().path
                return entryPath == realNorm || entryFolder == realNorm || entryPath.hasPrefix(prefix)
            }
            onFolderModels?(matched)
            if autoLoadIfSingle, matched.count == 1, let single = matched.first {
                self.loadAndUseLocalModel(single)
            }
        }
    }

    func removeLocalFolder(_ path: String) {
        let norm = URL(fileURLWithPath: path).standardizedFileURL.path
        localSettings.extraFolders.removeAll { URL(fileURLWithPath: $0).standardizedFileURL.path == norm }
        rescanLocalModels()
    }

    func setLocalSourceEnabled(_ source: LocalModelSource, enabled: Bool) {
        if enabled {
            localSettings.disabledSources.removeAll { $0 == source.rawValue }
        } else if !localSettings.disabledSources.contains(source.rawValue) {
            localSettings.disabledSources.append(source.rawValue)
        }
        rescanLocalModels()
    }

    func setDownloadDirectory(_ path: String) {
        let norm = URL(fileURLWithPath: path).standardizedFileURL.path
        localSettings.downloadDir = norm
        rescanLocalModels()
    }

    /// Spawn `llama-server` or Apple Silicon MLX for `entry` on loopback and switch Voice Station's planner to it.
    func loadAndUseLocalModel(_ entry: LocalModelEntry) {
        localLoadError = nil
        let previous = activePlanner
        localEngine.load(model: entry, settings: localSettings) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let loaded):
                guard self.activePlanner == previous else { self.localEngine.unload(); return }
                self.providerPickedForMe = false
                self.activePlanner = .localModel(modelID: loaded.model.id, displayName: loaded.model.displayName)
                self.localLoadError = nil
                if self.live { self.endLive(notify: true) }
                if self.onboarded && self.session == nil && self.disclosureAccepted {
                    self.connect()
                } else {
                    self.brainSettingsChanged()
                }
            case .failure(let err):
                if case LocalEngineSupervisor.EngineError.cancelled = err { return }
                self.localLoadError = err.localizedDescription
            }
        }
    }

    /// Keep the local choice after unloading. Never silently switch to a saved cloud provider.
    func unloadLocalModel() {
        localEngine.unload()
        localLoadError = nil
        if directModelID != nil { closeLocalSession() }
    }

    // MARK: - Finder Folder Pickers

    static func pickFolder(title: String, prompt: String, startingAt: String? = nil) -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if let startingAt, FileManager.default.fileExists(atPath: startingAt) {
            panel.directoryURL = URL(fileURLWithPath: startingAt)
        }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    static func revealInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
