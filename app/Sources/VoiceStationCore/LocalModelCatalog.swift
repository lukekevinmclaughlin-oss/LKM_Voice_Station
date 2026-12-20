import Foundation

/// Where a discovered local LLM lives on disk (matching AI Station Alpha's `ModelSource` + shared AI Station folder).
public enum LocalModelSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case downloads = "downloads"
    case aiStation = "ai-station"
    case lmStudio = "lm-studio"
    case huggingFace = "hugging-face"
    case ollama = "ollama"
    case jan = "jan"
    case gpt4All = "gpt4all"
    case llamaCppCache = "llama-cpp-cache"
    case custom = "custom"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .downloads: return "Voice Station downloads"
        case .aiStation: return "AI Station Alpha"
        case .lmStudio: return "LM Studio"
        case .huggingFace: return "Hugging Face cache"
        case .ollama: return "Ollama"
        case .jan: return "Jan"
        case .gpt4All: return "GPT4All"
        case .llamaCppCache: return "llama.cpp cache"
        case .custom: return "Your folder"
        }
    }
}

public enum LocalModelFormat: String, Codable, Equatable, Sendable {
    case gguf = "gguf"
    case mlx = "mlx"

    public var badge: String {
        switch self {
        case .gguf: return "GGUF"
        case .mlx: return "MLX"
        }
    }

    public var engineLabel: String {
        switch self {
        case .gguf: return "llama.cpp"
        case .mlx: return "MLX"
        }
    }
}

/// One discovered local LLM weight file (`.gguf`) or Apple Silicon MLX model directory on disk.
public struct LocalModelEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    /// Full path passed to the engine (`*.gguf` file for llama.cpp, model directory for MLX).
    public var path: String
    /// Containing directory (for Reveal in Finder).
    public var folderPath: String
    public var format: LocalModelFormat
    public var source: LocalModelSource
    public var sizeBytes: UInt64
    public var quantization: String?
    public var isVision: Bool
    /// Optional companion multimodal projector (`mmproj*.gguf`) found alongside a GGUF VLM.
    public var mmprojPath: String?
    public var architecture: String?

    public init(id: String, displayName: String, path: String, folderPath: String, format: LocalModelFormat,
                source: LocalModelSource, sizeBytes: UInt64, quantization: String? = nil,
                isVision: Bool = false, mmprojPath: String? = nil, architecture: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.path = path
        self.folderPath = folderPath
        self.format = format
        self.source = source
        self.sizeBytes = sizeBytes
        self.quantization = quantization
        self.isVision = isVision
        self.mmprojPath = mmprojPath
        self.architecture = architecture
    }

    /// Model identifier sent in OpenAI-compatible `/v1/chat/completions` payloads.
    public var servedModelID: String {
        format == .mlx ? path : displayName
    }
}

/// One scanned folder root shown in Settings > Models & folders.
public struct LocalModelRoot: Codable, Equatable, Identifiable, Sendable {
    public var id: String { path }
    public var path: String
    public var source: LocalModelSource
    public var exists: Bool
    public var enabled: Bool
    public var modelCount: Int

    public init(path: String, source: LocalModelSource, exists: Bool, enabled: Bool, modelCount: Int) {
        self.path = path
        self.source = source
        self.exists = exists
        self.enabled = enabled
        self.modelCount = modelCount
    }
}

/// Persisted settings for local model discovery, downloads, and engine loading.
public struct LocalRuntimeSettings: Codable, Equatable, Sendable {
    public var downloadDir: String
    public var extraFolders: [String]
    public var disabledSources: [String]
    public var contextLimit: Int
    public var ttlMinutes: Int
    public var politeMode: Bool
    public var autoRecoverOOM: Bool
    // Optional storage lets older saved settings decode without losing model locations.
    private var idleSleep: Bool?
    public var sleepWhenIdle: Bool {
        get { idleSleep == true }
        set { idleSleep = newValue ? true : nil }
    }

    public static var defaultDownloadDir: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Application Support/Voice Station/models/llm"
    }

    public init(downloadDir: String = LocalRuntimeSettings.defaultDownloadDir,
                extraFolders: [String] = [], disabledSources: [String] = [],
                contextLimit: Int = 16384, ttlMinutes: Int = 30,
                politeMode: Bool = false, autoRecoverOOM: Bool = true) {
        self.downloadDir = downloadDir
        self.extraFolders = extraFolders
        self.disabledSources = disabledSources
        self.contextLimit = contextLimit
        self.ttlMinutes = ttlMinutes
        self.politeMode = politeMode
        self.autoRecoverOOM = autoRecoverOOM
    }

    /// Keep model locations, CPU preferences and recovery settings intact.
    public var lowMemoryPreset: Self {
        var settings = self
        settings.sleepWhenIdle = true
        settings.contextLimit = min(contextLimit, 4096)
        settings.ttlMinutes = ttlMinutes > 0 ? min(ttlMinutes, 5) : 5
        return settings
    }

    public func isSourceEnabled(_ source: LocalModelSource) -> Bool {
        if source == .downloads || source == .custom { return true }
        return !disabledSources.contains(source.rawValue)
    }
}

/// Hardware memory fit estimate inspired by AI Station Alpha's signature `FitGauge`.
public struct LocalMemoryFit: Equatable, Sendable {
    public enum Verdict: String, Sendable {
        case fits = "Fits"
        case tight = "Tight fit"
        case tooLarge = "Too large"
    }

    public let weightsBytes: UInt64
    public let contextBytes: UInt64
    public let overheadBytes: UInt64
    public let budgetBytes: UInt64
    public let totalMemoryBytes: UInt64

    public var estimatedBytes: UInt64 { weightsBytes + contextBytes + overheadBytes }
    public var ratio: Double { budgetBytes > 0 ? Double(estimatedBytes) / Double(budgetBytes) : 1 }
    public var verdict: Verdict {
        if ratio <= 0.80 { return .fits }
        if ratio <= 1.02 { return .tight }
        return .tooLarge
    }

    public static func estimate(weightsBytes: UInt64, contextLimit: Int,
                                totalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> LocalMemoryFit {
        // Reserve ~25% of unified memory for macOS and active desktop apps.
        let budget = UInt64(Double(totalMemoryBytes) * 0.75)
        // Approximate KV cache footprint scaled by model size & context window.
        let kvPerToken = max(UInt64(64 * 1024), weightsBytes / 120_000)
        let context = kvPerToken * UInt64(max(2048, contextLimit))
        let overhead: UInt64 = 512 * 1024 * 1024
        return LocalMemoryFit(weightsBytes: weightsBytes, contextBytes: context,
                              overheadBytes: overhead, budgetBytes: max(1, budget),
                              totalMemoryBytes: totalMemoryBytes)
    }

    /// Suggest a smaller context only when the current estimate exceeds
    /// the desktop budget. Never change a saved choice automatically.
    public static func smallerContext(weightsBytes: UInt64, current: Int,
                                      totalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int? {
        func fits(_ size: Int) -> Bool {
            let fit = estimate(weightsBytes: weightsBytes, contextLimit: size, totalMemoryBytes: totalMemoryBytes)
            return fit.estimatedBytes <= fit.budgetBytes
        }
        guard !fits(current) else { return nil }
        return [65536, 32768, 16384, 8192, 4096].first { $0 < current && fits($0) }
    }

    public static func formatBytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 10 { return String(format: "%.1f GB", gb) }
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.0f MB", max(1, mb))
    }
}

/// Pure filename & metadata helpers matching AI Station Alpha's `scanner.ts`.
public enum LocalModelNaming {
    /// Clean human-readable display name from a GGUF file or MLX folder name.
    public static func prettyName(from raw: String) -> String {
        var s = raw
        if s.lowercased().hasSuffix(".gguf") { s = String(s.dropLast(5)) }
        s = s.replacingOccurrences(of: #"-\d{5}-of-\d{5}$"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"-GGUF$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extract quantization tag like `Q4_K_M`, `IQ4_XS`, `4bit`, `8bit`, `BF16` from filename/folder.
    public static func quantization(from raw: String) -> String? {
        let pattern = #"(?i)(I?Q\d(?:_[A-Z0-9]+)*|BF16|FP16|F16|F32|[23468]bit)"#
        guard let range = raw.range(of: pattern, options: .regularExpression) else { return nil }
        return String(raw[range]).uppercased()
    }

    /// True for companion multimodal projector files (`mmproj*.gguf`) that pair with a GGUF VLM.
    public static func isProjectorFile(_ filename: String) -> Bool {
        let lower = filename.lowercased()
        return lower.hasSuffix(".gguf") && (lower.contains("mmproj") || lower.contains("projector"))
    }

    /// True for split GGUF parts after part 1 (`-00002-of-00004.gguf` etc.) so split models list once.
    public static func isSecondarySplitPart(_ filename: String) -> Bool {
        guard let r = filename.range(of: #"-(\d{5})-of-\d{5}\.gguf$"#, options: [.regularExpression, .caseInsensitive]) else {
            return false
        }
        let match = String(filename[r])
        return !match.lowercased().hasPrefix("-00001-of-")
    }

    /// Heuristic check for vision capability from name or MLX `config.json` keys/architectures.
    public static func looksLikeVision(name: String, configDict: [String: Any]? = nil) -> Bool {
        if let cfg = configDict {
            if cfg["vision_config"] != nil || cfg["visual"] != nil || cfg["mm_projector_type"] != nil
                || cfg["image_token_id"] != nil || cfg["vision_tower"] != nil {
                return true
            }
            if let archs = cfg["architectures"] as? [String] {
                for a in archs {
                    let l = a.lowercased()
                    if l.contains("vl") || l.contains("vision") || l.contains("llava") || l.contains("pixtral")
                        || l.contains("paligemma") || l.contains("gemma3") || l.contains("internvl")
                        || l.contains("minicpmv") || l.contains("molmo") || l.contains("conditionalgeneration") {
                        return true
                    }
                }
            }
        }
        let lower = name.lowercased()
        return lower.contains("-vl") || lower.contains("_vl") || lower.contains("vl-") || lower.contains("vision")
            || lower.contains("llava") || lower.contains("pixtral") || lower.contains("minicpm-v")
            || lower.contains("internvl") || lower.contains("gemma-3-")
    }
}
