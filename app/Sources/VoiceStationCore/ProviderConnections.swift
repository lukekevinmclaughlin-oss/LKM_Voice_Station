import Foundation

/// Wire protocol spoken by a provider connection (matching AI Station Alpha's `ProviderKind` & `ProviderWireProtocol`,
/// excluding enterprise Bedrock/Vertex/Foundry per project scope).
public enum ProviderKind: String, Codable, CaseIterable, Sendable {
    case openaiCompat = "openai-compat"
    case openaiResponses = "openai-responses"
    case anthropic = "anthropic"
    case gemini = "gemini"

    public var label: String {
        switch self {
        case .openaiCompat: return "OpenAI-compatible"
        case .openaiResponses: return "OpenAI Responses"
        case .anthropic: return "Anthropic Messages"
        case .gemini: return "Google Gemini (Native)"
        }
    }
}

public enum ProviderWireProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case responses = "responses"
    case chatCompletions = "chat-completions"
    case geminiNative = "gemini-native"
    case anthropicMessages = "anthropic-messages"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .responses: return "OpenAI Responses (/v1/responses)"
        case .chatCompletions: return "Chat Completions (/v1/chat/completions)"
        case .geminiNative: return "Gemini Native (v1beta)"
        case .anthropicMessages: return "Anthropic Messages (/v1/messages)"
        }
    }
}

/// Specialist capability workflow tags persisted directly on discovered models.
public enum ModelWorkflow: String, Codable, Hashable, CaseIterable, Sendable {
    case videoGeneration = "video-generation"
    case imageGeneration = "image-generation"
    case imageEditing = "image-editing"
    case speech = "speech"
    case embedding = "embedding"
    case rerank = "rerank"
    case typedDecision = "typed-decision"

    public static let canonicalOrder: [ModelWorkflow] = [
        .imageGeneration, .imageEditing, .videoGeneration, .speech, .embedding, .rerank, .typedDecision,
    ]
}

/// Supported input modalities for a video-generation model (`['text']` T2V, `['image']` I2V, `['text', 'image']` dual).
public enum VideoInputMode: String, Codable, Hashable, CaseIterable, Sendable {
    case text = "text"
    case image = "image"

    public static let canonicalOrder: [VideoInputMode] = [.text, .image]
}

/// Category filter tabs for large provider catalogs.
public enum ModelCategoryFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case chat = "chat"
    case image = "image"
    case video = "video"
    case voice = "voice"
    case search = "search"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: return "All"
        case .chat: return "Chat"
        case .image: return "Image"
        case .video: return "Video"
        case .voice: return "Voice"
        case .search: return "Search"
        }
    }
}

/// Specialist model slots surfaced in Provider Settings & specialist pickers.
public enum SpecialistSlotKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case imageGeneration = "image-generation"
    case imageEditing = "image-editing"
    case videoGeneration = "video-generation"
    case speech = "speech"
    case embedding = "embedding"
    case rerank = "rerank"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .imageGeneration: return "Image generation"
        case .imageEditing: return "Image editing"
        case .videoGeneration: return "Video generation"
        case .speech: return "Voice / TTS"
        case .embedding: return "Embedding"
        case .rerank: return "Rerank"
        }
    }

    public var shortLabel: String {
        switch self {
        case .imageGeneration: return "Image"
        case .imageEditing: return "Image edit"
        case .videoGeneration: return "Video"
        case .speech: return "Voice / TTS"
        case .embedding: return "Search / Embedding"
        case .rerank: return "Search / Rerank"
        }
    }

    public var workflow: ModelWorkflow {
        switch self {
        case .imageGeneration: return .imageGeneration
        case .imageEditing: return .imageEditing
        case .videoGeneration: return .videoGeneration
        case .speech: return .speech
        case .embedding: return .embedding
        case .rerank: return .rerank
        }
    }
}

public struct SpecialistSlotChoice: Codable, Equatable, Hashable, Sendable {
    public var connectionID: String
    public var modelID: String

    public init(connectionID: String, modelID: String) {
        self.connectionID = connectionID
        self.modelID = modelID
    }
}

public struct SpecialistModelSelection: Codable, Equatable, Sendable {
    public var slots: [String: SpecialistSlotChoice]

    public init(slots: [String: SpecialistSlotChoice] = [:]) {
        self.slots = slots
    }

    public subscript(_ kind: SpecialistSlotKind) -> SpecialistSlotChoice? {
        get { slots[kind.rawValue] }
        set { slots[kind.rawValue] = newValue }
    }

    public mutating func removeConnection(id: String) {
        slots = slots.filter { $0.value.connectionID != id }
    }
}

public struct ResolvedModelCapabilities: Equatable, Sendable {
    public let workflows: [ModelWorkflow]
    public let videoInputs: [VideoInputMode]
    public let chat: Bool

    public init(workflows: [ModelWorkflow], videoInputs: [VideoInputMode], chat: Bool) {
        self.workflows = workflows
        self.videoInputs = videoInputs
        self.chat = chat
    }
}

public struct ModelCapabilitySummary: Equatable, Sendable {
    public let total: Int
    public let enabled: Int
    public let chat: Int
    public let image: Int
    public let video: Int
    public let voice: Int
    public let embed: Int
    public let rerank: Int
    public let decision: Int

    public init(total: Int, enabled: Int, chat: Int, image: Int, video: Int, voice: Int,
                embed: Int, rerank: Int, decision: Int) {
        self.total = total
        self.enabled = enabled
        self.chat = chat
        self.image = image
        self.video = video
        self.voice = voice
        self.embed = embed
        self.rerank = rerank
        self.decision = decision
    }

    public var formatted: String {
        let noun = total == 1 ? "model" : "models"
        let head = enabled == total ? "\(total) \(noun)" : "\(total) \(noun) (\(enabled) enabled)"
        var parts = [head]
        let counts: [(Int, String)] = [
            (chat, "Chat"), (image, "Image"), (video, "Video"),
            (voice, "Voice"), (embed, "Embed"), (rerank, "Rerank"), (decision, "Decision"),
        ]
        for (count, label) in counts where count > 0 {
            parts.append("\(count) \(label)")
        }
        return parts.joined(separator: " · ")
    }
}

public struct ChatPickerSpecialistHint: Equatable, Identifiable, Sendable {
    public var id: String { "\(connectionID):\(modelID)" }
    public let connectionID: String
    public let providerName: String
    public let modelID: String
    public let displayName: String
    public let badges: [String]
    public let slot: SpecialistSlotKind
    public let message: String

    public init(connectionID: String, providerName: String, modelID: String, displayName: String,
                badges: [String], slot: SpecialistSlotKind, message: String) {
        self.connectionID = connectionID
        self.providerName = providerName
        self.modelID = modelID
        self.displayName = displayName
        self.badges = badges
        self.slot = slot
        self.message = message
    }
}

/// Outcome returned when refreshing a provider connection's model list.
public struct RefreshSelectionOutcome: Equatable, Sendable {
    public let newlyEnabledIDs: [String]
    public let preservedUncheckedIDs: [String]
    public let selectedModelIDs: [String]

    public init(newlyEnabledIDs: [String], preservedUncheckedIDs: [String], selectedModelIDs: [String]) {
        self.newlyEnabledIDs = newlyEnabledIDs
        self.preservedUncheckedIDs = preservedUncheckedIDs
        self.selectedModelIDs = selectedModelIDs
    }
}

/// Dynamic 3-tier model capability classifier (mirrors `src/voice_station/providers/discovery.py`).
public enum ModelCapabilityClassifier {
    private static let typedDecisionPattern = #"(?:^|[/:_-])(?:kev-4b|gemini-decision(?:-[0-9a-z.-]+)?|jev(?:-[0-9a-z.-]+)?|nemotron[^/]*decision)"#
    private static let wanTI2VPattern = #"wan[^/]*(?:^|[-_./])(?:ti2v|v2v)(?:$|[-_./])"#
    private static let wanT2VPattern = #"wan[^/]*(?:^|[-_./])t2v(?:$|[-_./])"#
    private static let wanI2VPattern = #"wan[^/]*(?:^|[-_./])i2v(?:$|[-_./])"#
    private static let wanDualPattern = #"wan[^/]*2\.[12]"#
    private static let tokenTI2VPattern = #"(?:^|[^a-z0-9])ti2v(?:$|[^a-z0-9])"#
    private static let tokenI2VPattern = #"(?:^|[^a-z0-9])i2v(?:$|[^a-z0-9])"#
    private static let tokenT2VPattern = #"(?:^|[^a-z0-9])t2v(?:$|[^a-z0-9])"#
    private static let videoGeneralPattern = #"(?:minimax[-_]?h\d+|minimax[-_]?video|hailuo|hunyuanvideo|cogvideo|ltx[-_]?video|(?:^|[/:_-])sora(?:[-_.]|$|\d)|(?:^|[/:_-])veo(?:[-_.]|\d|$)|grok-imagine-video|(?:^|[/:_-])kling(?:[-_.]|\d)|seedance|runway[-_]?gen|luma[-_]?ray|pika[-_]?video)"#
    private static let imageEditPattern = #"(?:kontext|image[-_]?edit|qwen-image-edit|flux\.2(?:[-_.]|$)|gpt-image|inpaint|img2img|i2i)"#
    private static let imageGenPattern = #"(?:(?:^|[/:_-])flux(?:[-_.]|\d|$)|kontext|qwen-image|z-image|moss-image|kolors|(?:^|[/:_-])sdxl|stable-diffusion|dall-e|gpt-image|(?:^|[/:_-])imagen(?:[-_.]|\d|$)|grok-2-image|grok-imagine(?:-image)?(?:$|-|\d)|seedream|recraft|ideogram|midjourney|4o-image|nano-banana)"#
    private static let geminiMultimodalImagePattern = #"gemini-[^/]*image"#
    private static let rerankPattern = #"(?:reranker|rerank)"#
    private static let embeddingPattern = #"(?:embedding|bge-|text-embedding|bce-embedding|jina-embed|mistral-embed|voyage-|embed-)"#
    private static let asrOnlyPattern = #"(?:sensevoice|whisper|transcribe|telespeech|paraformer|(?:^|[/:_-])asr(?:[-_.]|$)|(?:^|[/:_-])stt(?:[-_.]|$))"#
    private static let speechTTSPattern = #"(?:cosyvoice|fish-speech|indextts|(?:^|[/:_-])tts(?:[-_.]|\d|$)|-tts(?:[-_.]|$)|_tts(?:[-_.]|$)|moss-tts|gpt-4o-mini-tts|kokoro|orpheus-tts|playai-tts|f5-tts|elevenlabs|suno)"#
    private static let visionHintPattern = #"(?:vision|-vl(?:[-_.]|$)|_vl|vl-|llava|pixtral|minicpm-v|internvl|claude-3|claude-4|claude-5|claude-haiku|claude-sonnet|claude-opus|gpt-4o|gpt-4\.1|gpt-5|gpt-6|o3|o4|gemini-|gemma-3|gemma-4|grok-2-vision|grok-3|grok-4|deepseek-flash|deepseek-vl|qwen2\.5-vl|qwen3-vl|qwen3\.5)"#

    private static let nonSpeechPresets: Set<String> = [
        "anthropic", "deepseek", "google", "gemini-native", "openrouter", "mistral", "xai",
    ]
    private static let nonSpeechDomains: [String] = [
        "generativelanguage.googleapis.com",
        "openrouter.ai",
        "api.anthropic.com",
        "api.deepseek.com",
        "api.mistral.ai",
        "api.x.ai",
    ]

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func hostMatchesDomain(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix(".\(domain)")
    }

    public static func orderedWorkflows(_ items: [ModelWorkflow]) -> [ModelWorkflow] {
        let set = Set(items)
        return ModelWorkflow.canonicalOrder.filter { set.contains($0) }
    }

    public static func orderedVideoInputs(_ items: [VideoInputMode]) -> [VideoInputMode] {
        let set = Set(items)
        return VideoInputMode.canonicalOrder.filter { set.contains($0) }
    }

    public static func looksLikeVision(modelID: String) -> Bool {
        matches(modelID, visionHintPattern)
    }

    public static func looksLikeImageEdit(modelID: String) -> Bool {
        matches(modelID, imageEditPattern)
    }

    public static func looksLikeASROnly(modelID: String) -> Bool {
        matches(modelID, asrOnlyPattern)
    }

    public static func looksLikeTypedDecision(modelID: String) -> Bool {
        matches(modelID, typedDecisionPattern)
    }

    public static func looksLikeSpeechTTS(modelID: String) -> Bool {
        matches(modelID, speechTTSPattern)
    }

    public static func looksLikeEmbedding(modelID: String) -> Bool {
        matches(modelID, embeddingPattern)
    }

    public static func looksLikeGeminiMultimodalImage(modelID: String) -> Bool {
        matches(modelID, geminiMultimodalImagePattern)
    }

    public static func isSiliconFlow(preset: String, baseUrl: String) -> Bool {
        let p = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if p == "siliconflow" || p == "siliconflow-cn" { return true }
        guard let host = URL(string: baseUrl)?.host?.lowercased() else { return false }
        return host == "api.siliconflow.com" || host == "api.siliconflow.cn"
            || host.hasSuffix(".siliconflow.com") || host.hasSuffix(".siliconflow.cn")
    }

    /// Guard speech/TTS execution routes to endpoints that implement `/audio/speech`.
    public static func supportsSpeechExecution(preset: String, baseUrl: String, kind: ProviderKind) -> Bool {
        if isSiliconFlow(preset: preset, baseUrl: baseUrl) { return true }
        let p = preset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if nonSpeechPresets.contains(p) { return false }
        if let host = URL(string: baseUrl)?.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
           nonSpeechDomains.contains(where: { hostMatchesDomain(host, $0) }) {
            return false
        }
        switch kind {
        case .anthropic, .gemini: return false
        case .openaiCompat, .openaiResponses: return true
        }
    }

    /// Static compatibility overrides used ONLY when dynamic metadata is absent.
    public static func staticCompatibilityOverride(for modelID: String) -> ResolvedModelCapabilities? {
        if matches(modelID, typedDecisionPattern) {
            return ResolvedModelCapabilities(workflows: [.typedDecision], videoInputs: [], chat: false)
        }
        return nil
    }

    /// Safe ID fallback heuristics when dynamic metadata is absent.
    public static func inferFromID(_ modelID: String) -> ResolvedModelCapabilities {
        if matches(modelID, typedDecisionPattern) {
            return ResolvedModelCapabilities(workflows: [.typedDecision], videoInputs: [], chat: false)
        }
        if matches(modelID, rerankPattern) {
            return ResolvedModelCapabilities(workflows: [.rerank], videoInputs: [], chat: false)
        }
        if matches(modelID, embeddingPattern) {
            return ResolvedModelCapabilities(workflows: [.embedding], videoInputs: [], chat: false)
        }
        if matches(modelID, wanTI2VPattern) {
            return ResolvedModelCapabilities(workflows: [.videoGeneration], videoInputs: [.text, .image], chat: false)
        }
        if matches(modelID, wanI2VPattern) {
            return ResolvedModelCapabilities(workflows: [.videoGeneration], videoInputs: [.image], chat: false)
        }
        if matches(modelID, wanT2VPattern) {
            return ResolvedModelCapabilities(workflows: [.videoGeneration], videoInputs: [.text], chat: false)
        }
        if matches(modelID, wanDualPattern) || matches(modelID, videoGeneralPattern) {
            let inputs: [VideoInputMode]
            if matches(modelID, tokenTI2VPattern) {
                inputs = [.text, .image]
            } else if matches(modelID, tokenI2VPattern) && !matches(modelID, tokenT2VPattern) {
                inputs = [.image]
            } else if matches(modelID, tokenT2VPattern) && !matches(modelID, tokenI2VPattern) {
                inputs = [.text]
            } else {
                inputs = [.text, .image]
            }
            return ResolvedModelCapabilities(workflows: [.videoGeneration], videoInputs: inputs, chat: false)
        }
        if matches(modelID, geminiMultimodalImagePattern) {
            return ResolvedModelCapabilities(workflows: [.imageGeneration, .imageEditing], videoInputs: [], chat: true)
        }
        if matches(modelID, imageEditPattern) {
            return ResolvedModelCapabilities(workflows: [.imageGeneration, .imageEditing], videoInputs: [], chat: false)
        }
        if matches(modelID, imageGenPattern) {
            return ResolvedModelCapabilities(workflows: [.imageGeneration], videoInputs: [], chat: false)
        }
        if matches(modelID, speechTTSPattern) {
            return ResolvedModelCapabilities(workflows: [.speech], videoInputs: [], chat: false)
        }
        if matches(modelID, asrOnlyPattern) {
            return ResolvedModelCapabilities(workflows: [], videoInputs: [], chat: false)
        }
        return ResolvedModelCapabilities(workflows: [], videoInputs: [], chat: true)
    }

    /// Resolve effective workflows/videoInputs/chat using the 3-tier precedence:
    /// (a) live discovered metadata first,
    /// (b) static compatibility overrides only when dynamic metadata is absent,
    /// (c) safe ID fallback heuristics.
    public static func resolve(_ model: ProviderModelInfo) -> ResolvedModelCapabilities {
        if model.workflows != nil || model.videoInputs != nil || model.chat != nil {
            let fallback = inferFromID(model.id)
            let wf = model.workflows.map(orderedWorkflows) ?? fallback.workflows
            let vi: [VideoInputMode]
            if let liveInputs = model.videoInputs {
                vi = orderedVideoInputs(liveInputs)
            } else if wf.contains(.videoGeneration) {
                vi = fallback.videoInputs.isEmpty ? [.text] : fallback.videoInputs
            } else {
                vi = []
            }
            let chat = model.chat ?? (wf.isEmpty && fallback.chat)
            return ResolvedModelCapabilities(workflows: wf, videoInputs: vi, chat: chat)
        }
        if let override = staticCompatibilityOverride(for: model.id) {
            return override
        }
        return inferFromID(model.id)
    }

    public static func resolve(modelID: String) -> ResolvedModelCapabilities {
        resolve(ProviderModelInfo(id: modelID))
    }

    /// Capability badges derived dynamically from resolved workflows.
    public static func badges(for model: ProviderModelInfo) -> [String] {
        let caps = resolve(model)
        var out: [String] = []
        if caps.chat { out.append("Chat") }
        if caps.workflows.contains(.imageGeneration) { out.append("Image") }
        if caps.workflows.contains(.imageEditing) { out.append("Image edit") }
        if caps.workflows.contains(.videoGeneration) {
            if caps.videoInputs.isEmpty || caps.videoInputs.contains(.text) {
                out.append("Video")
            }
            if caps.videoInputs.contains(.image) {
                out.append("Video I2V")
            }
        }
        if caps.workflows.contains(.speech) { out.append("Voice") }
        if caps.workflows.contains(.embedding) { out.append("Embed") }
        if caps.workflows.contains(.rerank) { out.append("Rerank") }
        if caps.workflows.contains(.typedDecision) { out.append("Decision") }
        return out
    }

    public static func primarySpecialistSlot(for caps: ResolvedModelCapabilities) -> SpecialistSlotKind? {
        if caps.workflows.contains(.videoGeneration) { return .videoGeneration }
        if caps.workflows.contains(.imageEditing) && !caps.workflows.contains(.imageGeneration) { return .imageEditing }
        if caps.workflows.contains(.imageGeneration) { return .imageGeneration }
        if caps.workflows.contains(.speech) { return .speech }
        if caps.workflows.contains(.rerank) { return .rerank }
        if caps.workflows.contains(.embedding) { return .embedding }
        return nil
    }
}

public struct ProviderModelInfo: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String?
    public var contextLength: Int?
    public var vision: Bool?
    public var workflows: [ModelWorkflow]?
    public var videoInputs: [VideoInputMode]?
    public var chat: Bool?

    public init(id: String, name: String? = nil, contextLength: Int? = nil, vision: Bool? = nil,
                workflows: [ModelWorkflow]? = nil, videoInputs: [VideoInputMode]? = nil, chat: Bool? = nil) {
        self.id = id
        self.name = name
        self.contextLength = contextLength
        self.vision = vision
        self.workflows = workflows
        self.videoInputs = videoInputs
        self.chat = chat
    }

    public var displayName: String {
        if let name, !name.isEmpty, name != id { return name }
        return id
    }

    public var resolvedCapabilities: ResolvedModelCapabilities {
        ModelCapabilityClassifier.resolve(self)
    }

    public var effectiveWorkflows: [ModelWorkflow] {
        resolvedCapabilities.workflows
    }

    public var effectiveVideoInputs: [VideoInputMode] {
        resolvedCapabilities.videoInputs
    }

    public var supportsChat: Bool {
        resolvedCapabilities.chat
    }

    public var capabilityBadges: [String] {
        ModelCapabilityClassifier.badges(for: self)
    }

    public func matches(category: ModelCategoryFilter) -> Bool {
        let caps = resolvedCapabilities
        switch category {
        case .all: return true
        case .chat: return caps.chat
        case .image: return caps.workflows.contains(.imageGeneration) || caps.workflows.contains(.imageEditing)
        case .video: return caps.workflows.contains(.videoGeneration)
        case .voice: return caps.workflows.contains(.speech)
        case .search: return caps.workflows.contains(.embedding) || caps.workflows.contains(.rerank)
        }
    }
}

public struct ProviderPreset: Equatable, Identifiable, Sendable {
    public var id: String { preset }
    public let preset: String
    public let name: String
    public let kind: ProviderKind
    public let baseUrl: String
    public let keyless: Bool
    public let keyUrl: String?
    public let note: String?
    public let defaultModel: String?
    public let isLocalServer: Bool

    public init(preset: String, name: String, kind: ProviderKind, baseUrl: String, keyless: Bool,
                keyUrl: String? = nil, note: String? = nil, defaultModel: String? = nil, isLocalServer: Bool = false) {
        self.preset = preset
        self.name = name
        self.kind = kind
        self.baseUrl = baseUrl
        self.keyless = keyless
        self.keyUrl = keyUrl
        self.note = note
        self.defaultModel = defaultModel
        self.isLocalServer = isLocalServer
    }

    /// All AI Station Alpha API & local server presets (excluding Bedrock, Vertex, and Foundry).
    public static let all: [ProviderPreset] = [
        ProviderPreset(preset: "anthropic", name: "Anthropic", kind: .anthropic,
                       baseUrl: "https://api.anthropic.com/v1", keyless: false,
                       keyUrl: "https://console.anthropic.com/settings/keys",
                       defaultModel: "claude-haiku-5-5"),
        ProviderPreset(preset: "openai", name: "OpenAI", kind: .openaiCompat,
                       baseUrl: "https://api.openai.com/v1", keyless: false,
                       keyUrl: "https://platform.openai.com/api-keys",
                       defaultModel: "gpt-4o-mini"),
        ProviderPreset(preset: "openai-responses", name: "OpenAI Responses", kind: .openaiResponses,
                       baseUrl: "https://api.openai.com/v1", keyless: false,
                       keyUrl: "https://platform.openai.com/api-keys",
                       note: "Native OpenAI Responses API (/v1/responses) for o3, o4-mini, GPT-5 and GPT-6.",
                       defaultModel: "gpt-6-luna"),
        ProviderPreset(preset: "google", name: "Google Gemini", kind: .openaiCompat,
                       baseUrl: "https://generativelanguage.googleapis.com/v1beta/openai", keyless: false,
                       keyUrl: "https://aistudio.google.com/apikey",
                       defaultModel: "gemini-2.5-flash"),
        ProviderPreset(preset: "gemini-native", name: "Google Gemini (Native)", kind: .gemini,
                       baseUrl: "https://generativelanguage.googleapis.com/v1beta", keyless: false,
                       keyUrl: "https://aistudio.google.com/apikey",
                       note: "Native Gemini v1beta API with thinking budgets and direct vision frames.",
                       defaultModel: "gemini-3.1-flash-lite"),
        ProviderPreset(preset: "openrouter", name: "OpenRouter", kind: .openaiCompat,
                       baseUrl: "https://openrouter.ai/api/v1", keyless: false,
                       keyUrl: "https://openrouter.ai/keys",
                       defaultModel: "anthropic/claude-haiku-5.5"),
        ProviderPreset(preset: "siliconflow", name: "SiliconFlow", kind: .openaiCompat,
                       baseUrl: "https://api.siliconflow.com/v1", keyless: false,
                       keyUrl: "https://cloud.siliconflow.com/account/ak",
                       note: "Supports api.siliconflow.com/v1 and api.siliconflow.cn/v1 with multi-subtype discovery (Chat, Image, Video, Voice, Embed, Rerank).",
                       defaultModel: "Qwen/Qwen3-VL-32B-Instruct"),
        ProviderPreset(preset: "deepseek", name: "DeepSeek", kind: .openaiCompat,
                       baseUrl: "https://api.deepseek.com/v1", keyless: false,
                       keyUrl: "https://platform.deepseek.com/api_keys",
                       defaultModel: "deepseek-chat"),
        ProviderPreset(preset: "groq", name: "Groq", kind: .openaiCompat,
                       baseUrl: "https://api.groq.com/openai/v1", keyless: false,
                       keyUrl: "https://console.groq.com/keys",
                       defaultModel: "llama-3.2-11b-vision-preview"),
        ProviderPreset(preset: "mistral", name: "Mistral", kind: .openaiCompat,
                       baseUrl: "https://api.mistral.ai/v1", keyless: false,
                       keyUrl: "https://console.mistral.ai/api-keys",
                       defaultModel: "pixtral-12b-2409"),
        ProviderPreset(preset: "xai", name: "xAI", kind: .openaiCompat,
                       baseUrl: "https://api.x.ai/v1", keyless: false,
                       keyUrl: "https://console.x.ai",
                       defaultModel: "grok-2-vision-1212"),
        ProviderPreset(preset: "together", name: "Together AI", kind: .openaiCompat,
                       baseUrl: "https://api.together.xyz/v1", keyless: false,
                       keyUrl: "https://api.together.xyz/settings/api-keys",
                       defaultModel: "Qwen/Qwen2.5-VL-72B-Instruct"),
        ProviderPreset(preset: "kie", name: "KIE", kind: .openaiCompat,
                       baseUrl: "https://api.kie.ai/api/v1", keyless: false,
                       keyUrl: "https://kie.ai/api-key",
                       note: "Multi-modal gateway for chat, image, video and voice models.",
                       defaultModel: "gpt-4o-mini"),
        ProviderPreset(preset: "ollama", name: "Ollama server", kind: .openaiCompat,
                       baseUrl: "http://127.0.0.1:11434/v1", keyless: true,
                       note: "Connects to a running Ollama server on this Mac.",
                       defaultModel: "qwen3-vl:4b-instruct", isLocalServer: true),
        ProviderPreset(preset: "lmstudio", name: "LM Studio server", kind: .openaiCompat,
                       baseUrl: "http://127.0.0.1:1234/v1", keyless: true,
                       note: "Connects to a running LM Studio local server.",
                       isLocalServer: true),
        ProviderPreset(preset: "vllm", name: "vLLM server", kind: .openaiCompat,
                       baseUrl: "http://127.0.0.1:8000/v1", keyless: true,
                       note: "Connects to a vLLM server you run yourself.",
                       isLocalServer: true),
        ProviderPreset(preset: "custom", name: "Custom server", kind: .openaiCompat,
                       baseUrl: "http://127.0.0.1:8080/v1", keyless: true,
                       note: "Choose the API format your server supports. Use a vision model for screen tasks.",
                       isLocalServer: true),
    ]

    public static func named(_ preset: String?) -> ProviderPreset? {
        guard let preset else { return nil }
        return all.first { $0.preset == preset }
    }
}

/// A saved API or local server connection (secrets live only in macOS Keychain under `keychainAccount`).
public struct ProviderConnection: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var preset: String
    public var kind: ProviderKind
    public var wireProtocol: ProviderWireProtocol
    public var baseUrl: String
    public var keyless: Bool
    public var enabled: Bool
    public var models: [ProviderModelInfo]
    public var customModelIds: [String]
    /// Explicitly checked/enabled model IDs. Nil on legacy saved configs means all available models are enabled.
    public var selectedModelIds: [String]?
    public var headers: [String: String]
    public var extraBodyJSON: String
    public var timeoutSeconds: Int?
    public var retries: Int?
    public var lastError: String?

    public init(id: String = UUID().uuidString, name: String, preset: String, kind: ProviderKind,
                wireProtocol: ProviderWireProtocol = .auto, baseUrl: String, keyless: Bool = false,
                enabled: Bool = true, models: [ProviderModelInfo] = [], customModelIds: [String] = [],
                selectedModelIds: [String]? = nil, headers: [String: String] = [:], extraBodyJSON: String = "",
                timeoutSeconds: Int? = nil, retries: Int? = nil, lastError: String? = nil) {
        self.id = id
        self.name = name
        self.preset = preset
        self.kind = kind
        self.wireProtocol = wireProtocol
        self.baseUrl = baseUrl
        self.keyless = keyless
        self.enabled = enabled
        self.models = models
        self.customModelIds = customModelIds
        self.selectedModelIds = selectedModelIds
        self.headers = headers
        self.extraBodyJSON = extraBodyJSON
        self.timeoutSeconds = timeoutSeconds
        self.retries = retries
        self.lastError = lastError
    }

    public static func from(preset: ProviderPreset) -> ProviderConnection {
        ProviderConnection(
            name: preset.name,
            preset: preset.preset,
            kind: preset.kind,
            wireProtocol: .auto,
            baseUrl: preset.baseUrl,
            keyless: preset.keyless,
            customModelIds: preset.defaultModel.map { [$0] } ?? []
        )
    }

    /// Keychain account identifier for this connection's secret (never stored in files or UserDefaults).
    public var keychainAccount: String { "VS_CONN_\(id)" }

    /// Combined list of discovered + user-entered models, deduplicated in order.
    public var allModels: [ProviderModelInfo] {
        var seen = Set<String>()
        var out: [ProviderModelInfo] = []
        for m in models where !m.id.isEmpty && seen.insert(m.id).inserted { out.append(m) }
        for cid in customModelIds {
            let trimmed = cid.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seen.insert(trimmed).inserted {
                out.append(ProviderModelInfo(id: trimmed))
            }
        }
        return out
    }

    /// True when `modelID` is currently checked/enabled for pickers.
    public func isModelEnabled(_ modelID: String) -> Bool {
        guard let selected = selectedModelIds else { return true }
        return selected.contains(modelID)
    }

    /// All currently enabled models in catalog order.
    public var enabledModels: [ProviderModelInfo] {
        guard let selected = selectedModelIds else { return allModels }
        let allowed = Set(selected)
        return allModels.filter { allowed.contains($0.id) }
    }

    /// Enabled chat-capable models for the main Chat / Planner picker.
    public var enabledChatModels: [ProviderModelInfo] {
        enabledModels.filter(\.supportsChat)
    }

    /// True when at least one available model is currently unchecked.
    public var hasUncheckedAvailableModels: Bool {
        guard let selected = selectedModelIds else { return false }
        let allowed = Set(selected)
        return allModels.contains { !allowed.contains($0.id) }
    }

    /// Toggle whether a single discovered/custom model is enabled.
    public mutating func setModelEnabled(_ modelID: String, enabled: Bool) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var current = selectedModelIds ?? allModels.map(\.id)
        if enabled {
            if !current.contains(trimmed) { current.append(trimmed) }
        } else {
            current.removeAll { $0 == trimmed }
        }
        selectedModelIds = current
    }

    /// 1-click "Enable all available" action.
    public mutating func enableAllAvailableModels() {
        selectedModelIds = allModels.map(\.id)
    }

    /// Merge refreshed discovered models into this connection:
    /// - Auto-enables every newly discovered model ID not present in the previous available catalog.
    /// - Honors explicit user unchecks of previously known models.
    /// - Automatically selects all discovered models when the active selected list becomes empty.
    @discardableResult
    public mutating func applyRefreshedModels(_ discovered: [ProviderModelInfo]) -> RefreshSelectionOutcome {
        let previousAvailable = Set(models.map(\.id).filter { !$0.isEmpty })
        let previousSelected: Set<String>
        if let selected = selectedModelIds {
            previousSelected = Set(selected.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        } else {
            previousSelected = previousAvailable.union(
                customModelIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            )
        }

        var deduped: [ProviderModelInfo] = []
        var seen = Set<String>()
        for m in discovered where !m.id.isEmpty && seen.insert(m.id).inserted {
            deduped.append(m)
        }

        var nextSelected: [String] = []
        var newlyEnabled: [String] = []
        var preservedUnchecked: [String] = []

        for m in deduped {
            if !previousAvailable.contains(m.id) {
                nextSelected.append(m.id)
                newlyEnabled.append(m.id)
            } else if previousSelected.contains(m.id) {
                nextSelected.append(m.id)
            } else {
                preservedUnchecked.append(m.id)
            }
        }

        for rawCustom in customModelIds {
            let cid = rawCustom.trimmingCharacters(in: .whitespacesAndNewlines)
            if cid.isEmpty || seen.contains(cid) { continue }
            if previousSelected.contains(cid) {
                nextSelected.append(cid)
            } else {
                preservedUnchecked.append(cid)
            }
        }

        if nextSelected.isEmpty && !deduped.isEmpty {
            nextSelected = deduped.map(\.id)
            newlyEnabled = nextSelected
            preservedUnchecked = []
        }

        self.models = deduped
        self.selectedModelIds = nextSelected
        return RefreshSelectionOutcome(
            newlyEnabledIDs: newlyEnabled,
            preservedUncheckedIDs: preservedUnchecked,
            selectedModelIDs: nextSelected
        )
    }

    public var capabilitySummary: ModelCapabilitySummary {
        let catalog = allModels
        let enabledCount = catalog.filter { isModelEnabled($0.id) }.count
        var chat = 0, image = 0, video = 0, voice = 0, embed = 0, rerank = 0, decision = 0
        for m in catalog {
            let caps = m.resolvedCapabilities
            if caps.chat { chat += 1 }
            if caps.workflows.contains(.imageGeneration) || caps.workflows.contains(.imageEditing) { image += 1 }
            if caps.workflows.contains(.videoGeneration) { video += 1 }
            if caps.workflows.contains(.speech) { voice += 1 }
            if caps.workflows.contains(.embedding) { embed += 1 }
            if caps.workflows.contains(.rerank) { rerank += 1 }
            if caps.workflows.contains(.typedDecision) { decision += 1 }
        }
        return ModelCapabilitySummary(
            total: catalog.count, enabled: enabledCount, chat: chat, image: image,
            video: video, voice: voice, embed: embed, rerank: rerank, decision: decision
        )
    }

    public func models(in category: ModelCategoryFilter) -> [ProviderModelInfo] {
        allModels.filter { $0.matches(category: category) }
    }

    public func enabledModels(for slot: SpecialistSlotKind) -> [ProviderModelInfo] {
        if slot == .speech && !supportsSpeechExecution { return [] }
        return enabledModels.filter { $0.effectiveWorkflows.contains(slot.workflow) }
    }

    public var isSiliconFlow: Bool {
        ModelCapabilityClassifier.isSiliconFlow(preset: preset, baseUrl: baseUrl)
    }

    public var supportsSpeechExecution: Bool {
        ModelCapabilityClassifier.supportsSpeechExecution(preset: preset, baseUrl: baseUrl, kind: effectiveKind)
    }

    /// True when the base URL points to loopback (`127.0.0.1`, `localhost`, `::1`).
    public var isLoopback: Bool {
        guard let host = URL(string: baseUrl)?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    /// Resolved wire kind taking `wireProtocol` override into account.
    public var effectiveKind: ProviderKind {
        switch wireProtocol {
        case .auto: return kind
        case .responses: return .openaiResponses
        case .chatCompletions: return .openaiCompat
        case .geminiNative: return .gemini
        case .anthropicMessages: return .anthropic
        }
    }

    /// The Python brain vendor prefix, base URL env var, and API key env var for this connection.
    public var brainRouting: (vendor: String, baseUrlEnv: String, keyEnv: String) {
        switch effectiveKind {
        case .anthropic:
            return ("anthropic", "VOICE_STATION_ANTHROPIC_BASE_URL", "ANTHROPIC_API_KEY")
        case .gemini:
            return ("gemini", "VOICE_STATION_GEMINI_BASE_URL", "GEMINI_API_KEY")
        case .openaiResponses:
            return ("openai", "VOICE_STATION_OPENAI_BASE_URL", "OPENAI_API_KEY")
        case .openaiCompat:
            switch preset {
            case "openrouter":
                return ("openrouter", "VOICE_STATION_OPENROUTER_BASE_URL", "OPENROUTER_API_KEY")
            case "siliconflow", "siliconflow-cn":
                return ("siliconflow", "VOICE_STATION_SILICONFLOW_BASE_URL", "SILICONFLOW_API_KEY")
            case "deepseek":
                return ("deepseek", "VOICE_STATION_DEEPSEEK_BASE_URL", "DEEPSEEK_API_KEY")
            case "groq":
                return ("groq", "VOICE_STATION_GROQ_BASE_URL", "GROQ_API_KEY")
            case "mistral":
                return ("mistral", "VOICE_STATION_MISTRAL_BASE_URL", "MISTRAL_API_KEY")
            case "xai":
                return ("xai", "VOICE_STATION_XAI_BASE_URL", "XAI_API_KEY")
            case "together":
                return ("together", "VOICE_STATION_TOGETHER_BASE_URL", "TOGETHER_API_KEY")
            case "kie":
                return ("kie", "VOICE_STATION_KIE_BASE_URL", "KIE_API_KEY")
            case "ollama":
                return ("ollama", "VOICE_STATION_OLLAMA_BASE_URL", "OLLAMA_API_KEY")
            case "lmstudio":
                return ("lmstudio", "VOICE_STATION_LMSTUDIO_BASE_URL", "LMSTUDIO_API_KEY")
            case "vllm":
                return ("vllm", "VOICE_STATION_VLLM_BASE_URL", "VLLM_API_KEY")
            default:
                return ("openai-compatible", "VOICE_STATION_OPENAI_COMPATIBLE_BASE_URL", "OPENAI_COMPATIBLE_API_KEY")
            }
        }
    }

    /// Build the brain launch spec and child environment variables for `modelId` on this connection.
    public func brainLaunch(modelId: String, apiKey: String?) -> (spec: String, env: [String: String]) {
        let route = brainRouting
        var env: [String: String] = [:]
        let cleanUrl = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !cleanUrl.isEmpty { env[route.baseUrlEnv] = cleanUrl }
        if let apiKey, !apiKey.isEmpty { env[route.keyEnv] = apiKey }
        if !headers.isEmpty, let data = try? JSONSerialization.data(withJSONObject: headers),
           let json = String(data: data, encoding: .utf8) {
            env["VOICE_STATION_EXTRA_HEADERS"] = json
        }
        let bodyTrimmed = extraBodyJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bodyTrimmed.isEmpty {
            env["VOICE_STATION_EXTRA_BODY"] = bodyTrimmed
        }
        if let timeoutSeconds, timeoutSeconds > 0 {
            env["VOICE_STATION_REQUEST_TIMEOUT_S"] = String(timeoutSeconds)
        }
        if let retries, retries > 0 {
            env["VOICE_STATION_REQUEST_RETRIES"] = String(min(5, retries))
        }
        return ("\(route.vendor):\(modelId)", env)
    }

    /// Who receives data for disclosure purposes (empty when loopback).
    public var disclosureRecipient: String? {
        if isLoopback { return nil }
        if preset == "custom", let host = URL(string: baseUrl)?.host { return host }
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        return URL(string: baseUrl)?.host
    }

    /// Hints pointing to matching specialist slots when searching inside the main Chat Model Picker.
    public static func chatPickerSpecialistHints(query: String, connections: [ProviderConnection]) -> [ChatPickerSpecialistHint] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        var out: [ChatPickerSpecialistHint] = []
        for conn in connections where conn.enabled {
            for m in conn.enabledModels {
                let caps = m.resolvedCapabilities
                guard !caps.chat, let slot = ModelCapabilityClassifier.primarySpecialistSlot(for: caps) else { continue }
                if slot == .speech && !conn.supportsSpeechExecution { continue }
                let badges = m.capabilityBadges
                let haystack = "\(m.id) \(m.displayName) \(conn.name) \(badges.joined(separator: " "))".lowercased()
                if haystack.contains(needle) {
                    let badgeDesc = badges.isEmpty ? slot.shortLabel : badges.joined(separator: " / ")
                    let msg = "\(m.displayName) (\(conn.name)) is a \(badgeDesc) model — select it in the \(slot.shortLabel) specialist slot."
                    out.append(ChatPickerSpecialistHint(
                        connectionID: conn.id,
                        providerName: conn.name,
                        modelID: m.id,
                        displayName: m.displayName,
                        badges: badges,
                        slot: slot,
                        message: msg
                    ))
                }
            }
        }
        return out
    }
}

/// Request policy validation matching AI Station Alpha's `provider-requests.ts`.
public enum ProviderValidation {
    public static let blockedHeaderNames: Set<String> = ["authorization", "x-api-key", "api-key", "x-goog-api-key", "proxy-authorization", "content-type", "host"]
    public static let protectedBodyKeys: Set<String> = ["model", "messages", "input", "tools", "stream", "contents"]

    public static func validateBaseURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Enter a base URL." }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else {
            return "Use an http:// or https:// URL with a host name."
        }
        if url.user != nil || url.password != nil {
            return "Do not put credentials inside the URL. Use the API key field instead."
        }
        if url.query != nil || url.fragment != nil {
            return "Enter the API base URL without a query or fragment. Put secrets in the API key field."
        }
        let lower = host.lowercased()
        let loopback = lower == "localhost" || lower == "127.0.0.1" || lower == "::1" || lower == "[::1]"
        if scheme == "http" && !loopback {
            return "Remote servers must use https:// so keys and screen frames are encrypted."
        }
        return nil
    }

    public static func parseHeaderLines(_ text: String) -> (headers: [String: String], error: String?) {
        var out: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            guard let colon = line.firstIndex(of: ":") else {
                return ([:], "Use Name: value on each header line.")
            }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if name.isEmpty { return ([:], "Header name cannot be empty.") }
            if blockedHeaderNames.contains(name.lowercased()) {
                return ([:], "\(name) cannot be set here — use the API key field instead.")
            }
            out[name] = value
        }
        return (out, nil)
    }

    public static func formatHeaderLines(_ headers: [String: String]) -> String {
        headers.keys.sorted().map { "\($0): \(headers[$0] ?? "")" }.joined(separator: "\n")
    }

    public static func validateExtraBody(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "Extra request fields must be a JSON object, e.g. {\"temperature\": 0.2}."
        }
        for k in obj.keys where protectedBodyKeys.contains(k) {
            return "Extra request fields cannot override '\(k)'."
        }
        return nil
    }
}

/// Persisted list of connections plus which connection/model (or local engine) is selected.
public enum ActivePlannerSelection: Codable, Equatable, Sendable {
    /// Legacy built-in provider (e.g. ChatGPT plan, Demo, or existing OpenAI/Anthropic/Ollama config).
    case builtin
    /// A saved connection from Cloud & accounts + specific model ID.
    case connection(connectionID: String, modelID: String)
    /// A locally loaded model running via Voice Station's managed `llama-server` or MLX engine.
    case localModel(modelID: String, displayName: String)
}
