import AppKit
import VoiceStationClient
import VoiceStationCore
import SwiftUI

/// Settings > Models & folders — ported from AI Station Alpha's Local Models panel.
/// Lets the user select any local LLM folder (either a single MLX/GGUF model directory or a library folder),
/// scan models in place (including AI Station Alpha, LM Studio, Ollama, HF cache, Jan, GPT4All),
/// download from Hugging Face, and spawn & supervise `llama-server` / Apple Silicon MLX directly on loopback.
struct LocalModelsView: View {
    @ObservedObject var state: AppState

    @ViewState private var searchQuery = ""
    @ViewState private var folderFilterNote: String?
    @ViewState private var showEngineLogs = false
    @ViewState private var hfRepoInput = ""
    @ViewState private var hfTokenInput = ""
    @ViewState private var hfTokenSaved = KeychainStore.has(account: HuggingFaceClient.hfTokenAccount)
    @ViewState private var selectedGGUFPath = ""
    @ViewState private var includeProjector = true

    static let contextOptions: [(Int, String)] = [
        (4096, "4,096 tokens"),
        (8192, "8,192 tokens"),
        (16384, "16,384 tokens"),
        (32768, "32,768 tokens"),
        (65536, "65,536 tokens"),
        (131072, "131,072 tokens"),
    ]

    static let ttlOptions: [(Int, String)] = [
        (5, "5 minutes"),
        (10, "10 minutes"),
        (30, "30 minutes"),
        (60, "1 hour"),
        (240, "4 hours"),
        (0, "Never unload"),
    ]

    var filteredModels: [LocalModelEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return state.localScan.models }
        return state.localScan.models.filter { m in
            m.displayName.lowercased().contains(q)
                || m.source.title.lowercased().contains(q)
                || m.format.badge.lowercased().contains(q)
                || (m.quantization?.lowercased().contains(q) ?? false)
                || m.folderPath.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            activeEngineBanner
            localModelsCard
            modelFoldersCard
            huggingFaceCard
            runtimesAndLoadingCard
        }
        .onAppear {
            hfTokenSaved = KeychainStore.has(account: HuggingFaceClient.hfTokenAccount)
            if state.localScan.roots.isEmpty && !state.scanningLocal {
                state.rescanLocalModels()
            }
        }
    }

    // MARK: - Active / Loaded Local Engine Banner

    @ViewBuilder
    var activeEngineBanner: some View {
        switch state.localEngine.state {
        case .idle:
            EmptyView()
        case .loading(let model, let msg):
            StationGroupCard(title: "Local engine") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Loading \(model.displayName)…")
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(P.ink)
                            Text(msg).font(T.callout).foregroundStyle(P.ink3)
                        }
                        Spacer()
                        Button("Cancel") { state.unloadLocalModel() }.buttonStyle(SecondaryButton())
                    }
                    engineLogDisclosure
                }
                .padding(.vertical, 12)
            }
        case .running(let loaded):
            let isActivePlanner: Bool = {
                if case .localModel = state.activePlanner { return true }
                return false
            }()
            StationGroupCard(title: "Running local LLM") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(loaded.model.displayName)
                                    .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.ink)
                                StatusTag(text: loaded.engineLabel, tone: .good, showDot: true)
                                if loaded.model.isVision {
                                    StatusTag(text: "Vision", tone: .accent)
                                }
                                if isActivePlanner {
                                    StatusTag(text: "Active planner", tone: .accent)
                                }
                            }
                            Text("Listening on 127.0.0.1:\(loaded.port) · \(loaded.contextLimit) ctx · \(LocalMemoryFit.formatBytes(loaded.model.sizeBytes))")
                                .font(T.mono)
                                .foregroundStyle(P.ink3)
                        }
                        Spacer(minLength: 8)
                        HStack(spacing: 6) {
                            if !isActivePlanner {
                                Button("Use as planner") {
                                    state.activePlanner = .localModel(modelID: loaded.model.id, displayName: loaded.model.displayName)
                                    state.brainSettingsChanged()
                                }
                                .buttonStyle(PrimaryButton())
                            }
                            Button("Unload") { state.unloadLocalModel() }.buttonStyle(SecondaryButton())
                        }
                    }
                    if isActivePlanner {
                        Divider().overlay(P.hairline)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Local Live").font(.system(size: 13, weight: .medium)).foregroundStyle(P.ink)
                                Text(loaded.model.isVision
                                     ? "\(state.localSpeechLabel) · Pause between requests. Use ⌘D in the bar to mute or resume."
                                     : "Screen tasks need a vision model. Check the vision files before starting.")
                                    .font(T.callout).foregroundStyle(P.ink3).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            Button(state.live ? "End Local Live" : "Start Local Live") { state.setLive(!state.live) }
                                .buttonStyle(SecondaryButton())
                        }
                    }
                    engineLogDisclosure
                }
                .padding(.vertical, 12)
            }
        case .failed(let model, let msg):
            StationGroupCard(title: "Local engine error") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(P.danger)
                        VStack(alignment: .leading, spacing: 3) {
                            if let model {
                                Text("Could not load \(model.displayName)")
                                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(P.ink)
                            }
                            Text(msg).font(T.callout).foregroundStyle(P.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("Dismiss") { state.unloadLocalModel() }.buttonStyle(SecondaryButton())
                    }
                    engineLogDisclosure
                }
                .padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder
    var engineLogDisclosure: some View {
        if !state.localEngine.recentLogs.isEmpty {
            DisclosureGroup("Engine log (\(state.localEngine.recentLogs.count) lines)", isExpanded: $showEngineLogs) {
                ScrollView {
                    Text(state.localEngine.recentLogs.joined(separator: "\n"))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(P.ink2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 110)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surface))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairline, lineWidth: 1))
            }
            .font(T.caption)
            .foregroundStyle(P.ink3)
        }
    }

    // MARK: - Local Models Ledger & Direct Folder Selection

    var localModelsCard: some View {
        StationGroupCard(title: "Local LLMs on this Mac") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Copy a GGUF file or a complete MLX folder here, then rescan. Keep each vision model with its matching mmproj file.")
                    .font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(abbreviateHome(state.localSettings.downloadDir)).font(T.mono).foregroundStyle(P.ink2)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(state.localSettings.downloadDir)
                    Spacer()
                    Button("Open models folder") { state.openModelsFolder() }.buttonStyle(SecondaryButton())
                }
                if let error = state.localLoadError, case .idle = state.localEngine.state {
                    Text(error).font(T.callout).foregroundStyle(P.danger)
                }
                HStack(spacing: 8) {
                    Button {
                        if let path = AppState.pickFolder(
                            title: "Select a local LLM folder",
                            prompt: "Load Folder"
                        ) {
                            folderFilterNote = nil
                            state.addLocalFolder(path, autoLoadIfSingle: true) { matched in
                                if matched.isEmpty {
                                    folderFilterNote = "No .gguf or MLX model files were found in \(URL(fileURLWithPath: path).lastPathComponent)."
                                } else if matched.count > 1 {
                                    folderFilterNote = "Found \(matched.count) models in \(URL(fileURLWithPath: path).lastPathComponent). Click Load & use on the one you want."
                                    searchQuery = URL(fileURLWithPath: path).lastPathComponent
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.badge.plus").font(.system(size: 11.5, weight: .semibold))
                            Text("Load folder…")
                        }
                    }
                    .buttonStyle(PrimaryButton())
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Pick a folder containing an MLX model or .gguf file to scan and load directly into Voice Station.")

                    Button("Add folder…") {
                        if let path = AppState.pickFolder(
                            title: "Add a local models folder",
                            prompt: "Add Folder"
                        ) {
                            folderFilterNote = nil
                            state.addLocalFolder(path, autoLoadIfSingle: false)
                        }
                    }
                    .buttonStyle(SecondaryButton())
                    .fixedSize(horizontal: true, vertical: false)

                    Button(state.scanningLocal ? "Scanning…" : "Rescan") {
                        folderFilterNote = nil
                        state.rescanLocalModels()
                    }
                    .buttonStyle(SecondaryButton())
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(state.scanningLocal)

                    Spacer(minLength: 4)

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(P.ink3)
                        TextField("Filter…", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .frame(minWidth: 70, maxWidth: 130)
                        if !searchQuery.isEmpty {
                            Button { searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 10.5)).foregroundStyle(P.ink3)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(Capsule().fill(P.surface))
                    .overlay(Capsule().stroke(P.hairlineStrong, lineWidth: 1))
                }

                Text("Pick any folder with your local LLM (GGUF or Apple Silicon MLX). Models stay in place — nothing is copied. Vision-capable models (VL) work best for Voice Station's screen actions.")
                    .font(T.callout)
                    .foregroundStyle(P.ink3)
                    .fixedSize(horizontal: false, vertical: true)

                if let note = folderFilterNote {
                    Text(note)
                        .font(T.callout)
                        .foregroundStyle(P.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let err = state.localLoadError, case .idle = state.localEngine.state {
                    Text(err)
                        .font(T.callout)
                        .foregroundStyle(P.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 12)

            Divider().overlay(P.hairline)

            if filteredModels.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(state.scanningLocal ? "Scanning folders for local models…" : "No local models found yet.")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(P.ink2)
                    Text("Click \"Load model folder…\" above to select a folder containing a .gguf or MLX model, or download one from Hugging Face below.")
                        .font(T.callout).foregroundStyle(P.ink3)
                }
                .padding(.vertical, 14)
            } else {
                ForEach(Array(filteredModels.enumerated()), id: \.1.id) { idx, entry in
                    localModelRow(entry, divider: idx < filteredModels.count - 1)
                }
            }
        }
    }

    func localModelRow(_ entry: LocalModelEntry, divider: Bool) -> some View {
        let fit = LocalMemoryFit.estimate(weightsBytes: entry.sizeBytes, contextLimit: state.localSettings.contextLimit)
        let isLoaded = state.localEngine.loaded?.model.id == entry.id
        let isLoading: Bool = {
            if case .loading(let m, _) = state.localEngine.state { return m.id == entry.id }
            return false
        }()
        let isActive: Bool = {
            if case .localModel(let mid, _) = state.activePlanner { return mid == entry.id && isLoaded }
            return false
        }()

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        StatusTag(text: entry.format.badge, tone: .neutral)
                        if let q = entry.quantization {
                            StatusTag(text: q, tone: .neutral)
                        }
                        if entry.isVision {
                            StatusTag(text: "Vision", tone: .accent)
                        }
                        if isActive {
                            StatusTag(text: "Active", tone: .good, showDot: true)
                        }
                    }
                    HStack(spacing: 8) {
                        Text(LocalMemoryFit.formatBytes(entry.sizeBytes))
                            .font(T.mono)
                            .foregroundStyle(P.ink2)
                        Text("·").foregroundStyle(P.ink3)
                        Text(entry.source.title)
                            .font(T.caption)
                            .foregroundStyle(P.ink3)
                        if entry.mmprojPath != nil {
                            Text("· mmproj paired").font(T.caption).foregroundStyle(P.success)
                        }
                    }
                    if !isLoaded && !isLoading, let size = LocalMemoryFit.smallerContext(
                        weightsBytes: entry.sizeBytes, current: state.localSettings.contextLimit
                    ) {
                        Button("Use a smaller context (\(size.formatted()) tokens)") {
                            state.localSettings.contextLimit = size
                        }
                        .buttonStyle(.link)
                        .font(T.caption)
                        .help("Reduces estimated memory use. Applies to subsequent local model loads.")
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Button("Reveal") {
                        AppState.revealInFinder(entry.folderPath)
                    }
                    .buttonStyle(SecondaryButton())

                    if isLoaded {
                        if !isActive {
                            Button("Use") {
                                state.activePlanner = .localModel(modelID: entry.id, displayName: entry.displayName)
                                state.brainSettingsChanged()
                            }
                            .buttonStyle(PrimaryButton())
                        }
                        Button("Unload") { state.unloadLocalModel() }
                            .buttonStyle(SecondaryButton())
                    } else {
                        Button(isLoading ? "Loading…" : "Load & use") {
                            state.loadAndUseLocalModel(entry)
                        }
                        .buttonStyle(PrimaryButton())
                        .disabled(isLoading)
                    }
                }
            }

            // Hardware memory fit gauge (AI Station Alpha FitGauge)
            HStack(spacing: 8) {
                FitGaugeBar(fit: fit)
                Text("\(fit.verdict.rawValue) · ~\(LocalMemoryFit.formatBytes(fit.estimatedBytes)) / \(LocalMemoryFit.formatBytes(fit.budgetBytes))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(fit.verdict == .tooLarge ? P.danger : (fit.verdict == .tight ? P.warning : P.ink3))
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            if divider { Divider().overlay(P.hairline) }
        }
    }

    // MARK: - Where Models Are Found (Roots)

    var modelFoldersCard: some View {
        StationGroupCard(title: "Where models are found") {
            let roots = state.localScan.roots
            if roots.isEmpty {
                Text("Scanning standard model locations…")
                    .font(T.callout).foregroundStyle(P.ink3).padding(.vertical, 12)
            } else {
                ForEach(Array(roots.enumerated()), id: \.1.id) { idx, root in
                    let isLast = idx == roots.count - 1
                    StationFieldRow(
                        label: root.source.title,
                        help: "\(abbreviateHome(root.path)) · \(root.exists ? "\(root.modelCount) model\(root.modelCount == 1 ? "" : "s")" : "Folder not created yet")",
                        divider: !isLast
                    ) {
                        HStack(spacing: 8) {
                            if root.exists {
                                Button("Reveal") { AppState.revealInFinder(root.path) }
                                    .buttonStyle(SecondaryButton())
                            }
                            if root.source == .custom {
                                Button("Remove") { state.removeLocalFolder(root.path) }
                                    .buttonStyle(LinkButton(color: P.danger))
                            } else if root.source != .downloads {
                                Toggle("", isOn: Binding(
                                    get: { state.localSettings.isSourceEnabled(root.source) },
                                    set: { state.setLocalSourceEnabled(root.source, enabled: $0) }
                                ))
                                .labelsHidden()
                                .fixedSize()
                                .accessibilityLabel("Scan \(root.source.title)")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Downloads & Hugging Face

    var huggingFaceCard: some View {
        StationGroupCard(title: "Downloads & Hugging Face") {
            StationFieldRow(
                label: "Download folder",
                help: abbreviateHome(state.localSettings.downloadDir)
            ) {
                HStack(spacing: 6) {
                    Button("Choose…") {
                        if let dir = AppState.pickFolder(
                            title: "Choose local model download folder",
                            prompt: "Select Folder",
                            startingAt: state.localSettings.downloadDir
                        ) {
                            state.setDownloadDirectory(dir)
                        }
                    }
                    .buttonStyle(SecondaryButton())
                    Button("Reveal") {
                        state.openModelsFolder()
                    }
                    .buttonStyle(SecondaryButton())
                }
            }

            StationFieldRow(
                label: "Hugging Face token (optional)",
                help: hfTokenSaved ? "Saved in Keychain for gated models (Llama, Gemma, etc.)." : "Only needed for gated repositories."
            ) {
                if hfTokenSaved {
                    HStack(spacing: 8) {
                        StatusTag(text: "Saved", tone: .good)
                        Button("Remove") {
                            KeychainStore.delete(account: HuggingFaceClient.hfTokenAccount)
                            hfTokenSaved = false
                        }
                        .buttonStyle(SecondaryButton())
                    }
                } else {
                    HStack(spacing: 6) {
                        SecureField("hf_…", text: $hfTokenInput)
                            .textFieldStyle(.plain)
                            .font(T.mono)
                            .padding(.horizontal, 9).frame(width: 170, height: 28)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surface))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                        Button("Save") {
                            let tok = hfTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !tok.isEmpty && KeychainStore.save(tok, account: HuggingFaceClient.hfTokenAccount) {
                                hfTokenInput = ""
                                hfTokenSaved = true
                            }
                        }
                        .buttonStyle(SecondaryButton())
                        .disabled(hfTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Download a GGUF or Apple Silicon MLX repo")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(P.ink)
                HStack(spacing: 8) {
                    TextField("e.g. mlx-community/Qwen2.5-VL-7B-Instruct-4bit or org/repo-GGUF", text: $hfRepoInput)
                        .textFieldStyle(.plain)
                        .font(T.mono)
                        .padding(.horizontal, 9).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surface))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairlineStrong, lineWidth: 1))
                        .onSubmit { inspectHFRepo() }
                    Button(state.hfDownloader.inspecting ? "Checking…" : "Inspect") {
                        inspectHFRepo()
                    }
                    .buttonStyle(SecondaryButton())
                    .disabled(state.hfDownloader.inspecting || hfRepoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let err = state.hfDownloader.inspectionError {
                    Text(err).font(T.callout).foregroundStyle(P.danger)
                }

                if let info = state.hfDownloader.inspection {
                    hfInspectionBlock(info)
                }

                if let prog = state.hfDownloader.progress {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Downloading \(prog.repoID) (\(prog.fileIndex)/\(prog.totalFiles)) — \(prog.currentFile)")
                                .font(T.callout).foregroundStyle(P.ink).lineLimit(1)
                            Spacer()
                            Button("Cancel") { state.hfDownloader.cancel() }
                                .buttonStyle(LinkButton(color: P.danger))
                        }
                        ProgressView(value: prog.fraction)
                            .tint(P.action)
                        Text("\(LocalMemoryFit.formatBytes(prog.bytesWritten)) / \(LocalMemoryFit.formatBytes(prog.totalBytes)) (\(Int((prog.fraction * 100).rounded()))%)")
                            .font(T.mono).foregroundStyle(P.ink3)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surface))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairline, lineWidth: 1))
                }

                if let dErr = state.hfDownloader.downloadError {
                    Text(dErr).font(T.callout).foregroundStyle(P.danger)
                }
            }
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    func hfInspectionBlock(_ info: HuggingFaceClient.RepoInspection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(info.repoID).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.ink)
                StatusTag(text: info.format.badge, tone: .accent)
            }
            if info.format == .gguf {
                let chosen = info.ggufFiles.first(where: { $0.path == selectedGGUFPath }) ?? info.ggufFiles.first
                HStack(spacing: 8) {
                    Picker("File", selection: Binding(
                        get: { chosen?.path ?? "" },
                        set: { selectedGGUFPath = $0 }
                    )) {
                        ForEach(info.ggufFiles) { f in
                            Text("\(URL(fileURLWithPath: f.path).lastPathComponent) (\(LocalMemoryFit.formatBytes(f.sizeBytes)))").tag(f.path)
                        }
                    }
                    .labelsHidden()
                    Button("Download") {
                        guard let file = chosen else { return }
                        let tok = KeychainStore.read(account: HuggingFaceClient.hfTokenAccount)
                        let proj = includeProjector ? info.projectors.first : nil
                        state.hfDownloader.downloadGGUF(repoID: info.repoID, file: file, projector: proj,
                                                        toRoot: state.localSettings.downloadDir, token: tok) { ok in
                            if ok { state.rescanLocalModels() }
                        }
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(state.hfDownloader.progress != nil)
                }
                if let proj = info.projectors.first {
                    Toggle("Also download vision projector (\(URL(fileURLWithPath: proj.path).lastPathComponent), \(LocalMemoryFit.formatBytes(proj.sizeBytes)))", isOn: $includeProjector)
                        .font(T.callout)
                }
            } else {
                HStack {
                    Text("\(info.mlxFiles.count) files · \(LocalMemoryFit.formatBytes(info.totalMLXBytes))")
                        .font(T.mono).foregroundStyle(P.ink2)
                    Spacer()
                    Button("Download MLX model") {
                        let tok = KeychainStore.read(account: HuggingFaceClient.hfTokenAccount)
                        state.hfDownloader.downloadMLX(inspection: info, toRoot: state.localSettings.downloadDir, token: tok) { ok in
                            if ok { state.rescanLocalModels() }
                        }
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(state.hfDownloader.progress != nil)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hairline, lineWidth: 1))
    }

    private func inspectHFRepo() {
        let tok = KeychainStore.read(account: HuggingFaceClient.hfTokenAccount)
        selectedGGUFPath = ""
        state.hfDownloader.inspect(repoInput: hfRepoInput, token: tok)
    }

    // MARK: - Local Runtimes & Loading Settings

    var runtimesAndLoadingCard: some View {
        let rt = state.localEngine.runtimes
        return StationGroupCard(title: "Local runtimes & loading") {
            StationFieldRow(
                label: "llama.cpp server (GGUF)",
                help: rt.llamaServerPath.map { "\(rt.llamaServerSource ?? "Detected") · \(abbreviateHome($0))" }
                    ?? "Not found. Install llama.cpp (brew install llama.cpp) or reuse AI Station Alpha's runtime."
            ) {
                StatusTag(text: rt.hasLlamaServer ? "Ready" : "Not found",
                          tone: rt.hasLlamaServer ? .good : .warn, showDot: true)
            }

            StationFieldRow(
                label: "Apple Silicon MLX runtime",
                help: rt.mlxPythonPath.map {
                    let mods = [rt.mlxHasVLM ? "mlx_vlm" : nil, rt.mlxHasLM ? "mlx_lm" : nil].compactMap { $0 }.joined(separator: ", ")
                    return "\(rt.mlxSource ?? "Detected") (\(mods)) · \(abbreviateHome($0))"
                } ?? "Not found. Install MLX in AI Station Alpha or pip install mlx-vlm mlx-lm."
            ) {
                StatusTag(text: rt.hasMLX ? "Ready" : "Not found",
                          tone: rt.hasMLX ? .good : .warn, showDot: true)
            }

            StationFieldRow(
                label: "Low memory",
                help: "On the next load, cap GGUF context at 4,096 tokens, enable idle sleep and unload after at most 5 idle minutes outside Live. Long chats may need more context."
            ) {
                Button("Apply preset") {
                    state.localSettings = state.localSettings.lowMemoryPreset
                }
                .disabled(state.localSettings == state.localSettings.lowMemoryPreset)
            }

            StationFieldRow(
                label: "Context window cap",
                help: "Controls KV cache memory allocation when loading local GGUF models."
            ) {
                Picker("", selection: $state.localSettings.contextLimit) {
                    ForEach(Self.contextOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden().frame(width: 160)
            }

            StationFieldRow(
                label: "Sleep when idle",
                help: "Supported GGUF servers release model memory after 90 seconds without requests, even in Live. The next reply may take longer while the model wakes."
            ) {
                Toggle("", isOn: $state.localSettings.sleepWhenIdle).labelsHidden()
                    .accessibilityLabel("Sleep when idle")
            }

            StationFieldRow(
                label: "Unload when idle",
                help: "Automatically stops the local inference server to reclaim RAM after inactivity."
            ) {
                Picker("", selection: $state.localSettings.ttlMinutes) {
                    ForEach(Self.ttlOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden().frame(width: 160)
            }

            StationFieldRow(
                label: "Polite mode",
                help: "Uses half of your CPU threads so the Mac stays cool and responsive while running local models."
            ) {
                Toggle("", isOn: $state.localSettings.politeMode).labelsHidden()
                    .accessibilityLabel("Polite mode")
            }

            StationFieldRow(
                label: "Auto-recover from out-of-memory",
                help: "If a GGUF load fails under memory pressure, automatically retries once at half the context size.",
                divider: false
            ) {
                Toggle("", isOn: $state.localSettings.autoRecoverOOM).labelsHidden()
                    .accessibilityLabel("Auto-recover from out-of-memory")
            }
        }
    }

    private func abbreviateHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) { return "~" + path.dropFirst(home.count) }
        return path
    }
}

/// Hardware memory fit gauge bar matching AI Station Alpha's `FitGauge`.
struct FitGaugeBar: View {
    let fit: LocalMemoryFit

    var fillColor: Color {
        switch fit.verdict {
        case .fits: return P.success
        case .tight: return P.warning
        case .tooLarge: return P.danger
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let pct = min(1.0, max(0.04, fit.ratio))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(P.surfaceMuted)
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(fillColor)
                    .frame(width: w * pct)
            }
        }
        .frame(width: 84, height: 5)
    }
}
