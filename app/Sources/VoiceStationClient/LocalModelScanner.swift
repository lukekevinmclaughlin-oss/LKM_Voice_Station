import Foundation
import VoiceStationCore

/// Scans local LLM folders in place (nothing copied), mirroring AI Station Alpha's `scanner.ts`:
/// Voice Station downloads, AI Station Alpha (`~/.ai-station-alpha/models`), LM Studio,
/// Hugging Face cache, Ollama, Jan, GPT4All, llama.cpp cache, and any folder the user selects.
/// Supports picking either a library folder containing many models OR a single MLX / GGUF model folder directly.
public enum LocalModelScanner {
    public struct ScanResult: Equatable, Sendable {
        public let roots: [LocalModelRoot]
        public let models: [LocalModelEntry]

        public init(roots: [LocalModelRoot] = [], models: [LocalModelEntry] = []) {
            self.roots = roots
            self.models = models
        }
    }

    private struct RootSpec {
        let path: String
        let source: LocalModelSource
        let layout: Layout
        enum Layout { case tree, hfCache, ollama }
    }

    /// Discover all standard + user-selected model roots on macOS (deduplicated by resolved path).
    private static func rootSpecs(settings: LocalRuntimeSettings) -> [RootSpec] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let env = ProcessInfo.processInfo.environment
        var specs: [RootSpec] = [
            RootSpec(path: settings.downloadDir, source: .downloads, layout: .tree),
            RootSpec(path: "\(home)/.ai-station-alpha/models", source: .aiStation, layout: .tree),
            RootSpec(path: "\(home)/.lmstudio/models", source: .lmStudio, layout: .tree),
            RootSpec(path: "\(home)/.cache/lm-studio/models", source: .lmStudio, layout: .tree),
        ]
        for folder in lmStudioConfiguredFolders(home: home) {
            specs.append(RootSpec(path: folder, source: .lmStudio, layout: .tree))
        }
        let hfHub = env["HF_HUB_CACHE"] ?? env["HF_HOME"].map { "\($0)/hub" } ?? "\(home)/.cache/huggingface/hub"
        specs.append(RootSpec(path: hfHub, source: .huggingFace, layout: .hfCache))
        let ollamaRoot = env["OLLAMA_MODELS"] ?? "\(home)/.ollama/models"
        specs.append(RootSpec(path: ollamaRoot, source: .ollama, layout: .ollama))
        specs.append(RootSpec(path: "\(home)/Library/Application Support/Jan/data/models", source: .jan, layout: .tree))
        specs.append(RootSpec(path: "\(home)/Library/Application Support/nomic.ai/GPT4All", source: .gpt4All, layout: .tree))
        specs.append(RootSpec(path: "\(home)/Library/Caches/llama.cpp", source: .llamaCppCache, layout: .tree))

        for extra in settings.extraFolders {
            let trimmed = extra.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                specs.append(RootSpec(path: trimmed, source: .custom, layout: .tree))
            }
        }

        var seen = Set<String>()
        return specs.filter { spec in
            let norm = URL(fileURLWithPath: spec.path).standardizedFileURL.path
            return seen.insert(norm).inserted
        }
    }

    private static func lmStudioConfiguredFolders(home: String) -> [String] {
        let candidates = [
            "\(home)/.lmstudio/settings.json",
            "\(home)/.lmstudio/.internal/user-settings.json",
            "\(home)/.cache/lm-studio/.internal/user-settings.json",
        ]
        var out: [String] = []
        for file in candidates {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let folder = obj["downloadsFolder"] as? String,
                  folder.hasPrefix("/") else { continue }
            out.append(folder)
        }
        return out
    }

    /// Perform an in-place scan across all roots. Safe to call on a background queue.
    public static func scan(settings: LocalRuntimeSettings) -> ScanResult {
        let fm = FileManager.default
        let specs = rootSpecs(settings: settings)
        var roots: [LocalModelRoot] = []
        var allModels: [LocalModelEntry] = []
        var seenPaths = Set<String>()

        for spec in specs {
            var isDir: ObjCBool = false
            let exists = fm.fileExists(atPath: spec.path, isDirectory: &isDir) && isDir.boolValue
            let enabled = settings.isSourceEnabled(spec.source)
            var found: [LocalModelEntry] = []
            if exists && enabled {
                switch spec.layout {
                case .tree:
                    scanTree(dir: spec.path, source: spec.source, depth: 0, maxDepth: 5, into: &found)
                case .hfCache:
                    scanHuggingFaceCache(hubDir: spec.path, into: &found)
                case .ollama:
                    scanOllama(rootDir: spec.path, into: &found)
                }
            }
            var uniqueForRoot = 0
            for model in found {
                let real = URL(fileURLWithPath: model.path).resolvingSymlinksInPath().path
                if seenPaths.insert(real).inserted {
                    allModels.append(model)
                    uniqueForRoot += 1
                }
            }
            roots.append(LocalModelRoot(path: spec.path, source: spec.source, exists: exists,
                                        enabled: enabled, modelCount: uniqueForRoot))
        }

        // Vision models first (best for Voice Station), then alphabetical by display name.
        allModels.sort { a, b in
            if a.isVision != b.isVision { return a.isVision }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
        return ScanResult(roots: roots, models: allModels)
    }

    /// Recursively scan a folder for MLX model directories and `.gguf` files.
    /// If `dir` itself is an MLX model directory, it is captured immediately!
    private static func scanTree(dir: String, source: LocalModelSource, depth: Int, maxDepth: Int, into out: inout [LocalModelEntry]) {
        if let mlx = detectMLXDirectory(dir: dir, source: source) {
            out.append(mlx)
            return
        }
        guard depth <= maxDepth else { return }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { return }

        let projectors = projectorPaths(in: dir, entries: entries)
        let weights = entries.filter { $0.lowercased().hasSuffix(".gguf") &&
            !LocalModelNaming.isProjectorFile($0) && !LocalModelNaming.isSecondarySplitPart($0) }
        let folder = URL(fileURLWithPath: dir)
        // Some GGUF repos place a shared mmproj above separate quantization folders.
        // Look up exactly one level only for a quantization folder in a matching repo.
        let parent = folder.deletingLastPathComponent()
        let repo = LocalModelNaming.prettyName(from: parent.lastPathComponent).lowercased()
        var inherited: String?
        if projectors.isEmpty, !weights.isEmpty, !repo.isEmpty,
           LocalModelNaming.quantization(from: folder.lastPathComponent) != nil,
           let files = try? fm.contentsOfDirectory(atPath: parent.path) {
            let candidates = projectorPaths(in: parent.path, entries: files)
            if candidates.count == 1 { inherited = candidates[0] }
        }

        for name in entries {
            if name.hasPrefix(".") || name.hasSuffix(".part") || name.hasSuffix(".tmp") || name.hasSuffix(".download") {
                continue
            }
            let full = "\(dir)/\(name)"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                scanTree(dir: full, source: source, depth: depth + 1, maxDepth: maxDepth, into: &out)
            } else if name.lowercased().hasSuffix(".gguf") {
                if LocalModelNaming.isProjectorFile(name) || LocalModelNaming.isSecondarySplitPart(name) { continue }
                let size = totalGGUFSize(firstFile: full, siblings: entries, in: dir)
                guard size >= 10 * 1024 * 1024 else { continue }  // ignore tiny non-model stubs
                let pretty = LocalModelNaming.prettyName(from: name)
                var projector: String?
                if projectors.count == 1 && weights.count == 1 {
                    projector = projectors[0]
                } else if projectors.isEmpty && pretty.lowercased().hasPrefix(repo + "-") {
                    projector = inherited
                } else {
                    // In a mixed library, pair only an unambiguous named companion.
                    let stem = pretty.replacingOccurrences(of: #"(?i)[-_.](UD-)?(I?Q\d[\w]*|BF16|F16|F32)$"#,
                                                           with: "", options: .regularExpression).lowercased()
                    let matches = projectors.filter {
                        URL(fileURLWithPath: $0).lastPathComponent.lowercased().contains(stem + "-")
                    }
                    if matches.count == 1 { projector = matches[0] }
                }
                out.append(LocalModelEntry(
                    id: "gguf:\(full)",
                    displayName: pretty,
                    path: full,
                    folderPath: dir,
                    format: .gguf,
                    source: source,
                    sizeBytes: size + (projector.map(fileSize) ?? 0),
                    quantization: LocalModelNaming.quantization(from: name),
                    isVision: projector != nil,
                    mmprojPath: projector
                ))
            }
        }
    }

    /// Detect an MLX / safetensors LLM/VLM folder (`config.json` + at least one `.safetensors` file).
    private static func detectMLXDirectory(dir: String, source: LocalModelSource) -> LocalModelEntry? {
        let fm = FileManager.default
        let configPath = "\(dir)/config.json"
        guard fm.fileExists(atPath: configPath),
              let entries = try? fm.contentsOfDirectory(atPath: dir) else { return nil }
        let weightFiles = entries.filter { $0.lowercased().hasSuffix(".safetensors") }
        guard !weightFiles.isEmpty else { return nil }

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let cfg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        // Exclude pure embedding/reranker/whisper/diffusion models that cannot chat.
        if let archs = cfg["architectures"] as? [String] {
            let nonLLM = archs.allSatisfy { arch in
                let l = arch.lowercased()
                return l.hasSuffix("forsequenceclassification") || l.contains("bertmodel")
                    || l.contains("whisper") || l.contains("clipmodel")
            }
            if nonLLM && !archs.isEmpty { return nil }
        }
        // Must look like MLX or quantized safetensors weights (has quantization config, mlx hint, or tokenizer).
        let hasTokenizer = entries.contains("tokenizer.json") || entries.contains("tokenizer_config.json") || entries.contains("tokenizer.model")
        guard hasTokenizer else { return nil }

        let index = URL(fileURLWithPath: dir).appendingPathComponent("model.safetensors.index.json")
        if entries.contains(index.lastPathComponent) {
            guard let data = try? Data(contentsOf: index),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let weights = object["weight_map"] as? [String: String], !weights.isEmpty,
                  Set(weights.values).isSubset(of: Set(weightFiles)) else { return nil }
        }
        let sizes = weightFiles.map { fileSize("\(dir)/\($0)") }
        guard !sizes.contains(0) else { return nil }
        let totalBytes = sizes.reduce(0, +)
        guard totalBytes >= 20 * 1024 * 1024 else { return nil }

        let folderName = URL(fileURLWithPath: dir).lastPathComponent
        let parentName = URL(fileURLWithPath: dir).deletingLastPathComponent().lastPathComponent
        let display = folderName.count == 40 && parentName == "snapshots"
            ? URL(fileURLWithPath: dir).deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
                .replacingOccurrences(of: "models--", with: "").replacingOccurrences(of: "--", with: "/")
            : folderName

        let quant: String? = {
            if let q = cfg["quantization"] as? [String: Any], let bits = q["bits"] as? Int { return "\(bits)BIT" }
            return LocalModelNaming.quantization(from: display)
        }()
        let arch = (cfg["architectures"] as? [String])?.first ?? (cfg["model_type"] as? String)
        let vision = LocalModelNaming.looksLikeVision(name: display, configDict: cfg)

        return LocalModelEntry(
            id: "mlx:\(dir)",
            displayName: LocalModelNaming.prettyName(from: display),
            path: dir,
            folderPath: dir,
            format: .mlx,
            source: source,
            sizeBytes: totalBytes,
            quantization: quant,
            isVision: vision,
            architecture: arch
        )
    }

    private static func scanHuggingFaceCache(hubDir: String, into out: inout [LocalModelEntry]) {
        let fm = FileManager.default
        guard let repos = try? fm.contentsOfDirectory(atPath: hubDir) else { return }
        for repo in repos where repo.hasPrefix("models--") {
            let snapshotsDir = "\(hubDir)/\(repo)/snapshots"
            guard let snaps = try? fm.contentsOfDirectory(atPath: snapshotsDir), let latest = snaps.sorted().last else { continue }
            scanTree(dir: "\(snapshotsDir)/\(latest)", source: .huggingFace, depth: 0, maxDepth: 2, into: &out)
        }
    }

    private static func scanOllama(rootDir: String, into out: inout [LocalModelEntry]) {
        let fm = FileManager.default
        let manifestsDir = "\(rootDir)/manifests"
        let blobsDir = "\(rootDir)/blobs"
        guard let enumerator = fm.enumerator(atPath: manifestsDir) else { return }
        while let rel = enumerator.nextObject() as? String {
            let full = "\(manifestsDir)/\(rel)"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir), !isDir.boolValue else { continue }
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: full)),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let layers = obj["layers"] as? [[String: Any]] else { continue }
            var modelBlob: String?
            var modelSize: UInt64 = 0
            var projectorBlob: String?
            for layer in layers {
                guard let media = layer["mediaType"] as? String,
                      let digest = layer["digest"] as? String else { continue }
                let blobPath = "\(blobsDir)/\(digest.replacingOccurrences(of: ":", with: "-"))"
                if media.contains("ollama.image.model") {
                    modelBlob = blobPath
                    modelSize = (layer["size"] as? UInt64) ?? UInt64((layer["size"] as? Int) ?? 0)
                } else if media.contains("ollama.image.projector") {
                    projectorBlob = blobPath
                }
            }
            guard let blob = modelBlob, fm.fileExists(atPath: blob) else { continue }
            let parts = rel.split(separator: "/")
            let tag = parts.count >= 2 ? "\(parts[parts.count - 2]):\(parts.last!)" : rel
            out.append(LocalModelEntry(
                id: "ollama-blob:\(blob)",
                displayName: tag,
                path: blob,
                folderPath: blobsDir,
                format: .gguf,
                source: .ollama,
                sizeBytes: modelSize,
                quantization: LocalModelNaming.quantization(from: tag),
                isVision: projectorBlob != nil || LocalModelNaming.looksLikeVision(name: tag),
                mmprojPath: projectorBlob
            ))
        }
    }

    private static func fileSize(_ path: String) -> UInt64 {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: real),
              attrs[.type] as? FileAttributeType == .typeRegular else { return 0 }
        return attrs[.size] as? UInt64 ?? 0
    }

    private static func projectorPaths(in dir: String, entries: [String]) -> [String] {
        entries.filter { !$0.hasPrefix(".") && LocalModelNaming.isProjectorFile($0) }
            .map { "\(dir)/\($0)" }.filter { fileSize($0) > 0 }
    }

    /// A scan can be stale by the time the user loads a model, especially
    /// on a removable drive. Check every shard and the paired projector.
    static func completeGGUF(_ model: LocalModelEntry) -> Bool {
        guard model.format == .gguf else { return true }
        let folder = URL(fileURLWithPath: model.path).deletingLastPathComponent().path
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return false }
        let size = totalGGUFSize(firstFile: model.path, siblings: entries, in: folder)
        let projector = model.mmprojPath.map(fileSize) ?? 0
        guard size > 0, model.mmprojPath == nil || projector > 0 else { return false }
        return size + projector == model.sizeBytes
    }

    private static func totalGGUFSize(firstFile: String, siblings: [String], in dir: String) -> UInt64 {
        let name = URL(fileURLWithPath: firstFile).lastPathComponent
        guard let split = name.range(of: #"-00001-of-\d{5}\.gguf$"#, options: [.regularExpression, .caseInsensitive])
        else { return fileSize(firstFile) }
        let suffix = String(name[split].dropFirst(6))
        guard let count = Int(suffix.dropFirst(4).prefix(5)), count > 0, count <= siblings.count else { return 0 }
        let files = Set(siblings)
        var total: UInt64 = 0
        for part in 1...count {
            let file = String(name[..<split.lowerBound]) + String(format: "-%05d", part) + suffix
            guard files.contains(file) else { return 0 }
            let bytes = fileSize("\(dir)/\(file)")
            guard bytes > 0 else { return 0 }
            total += bytes
        }
        return total
    }
}
