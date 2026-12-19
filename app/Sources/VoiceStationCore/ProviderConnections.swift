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

public struct ProviderModelInfo: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String?
    public var contextLength: Int?
    public var vision: Bool?

    public init(id: String, name: String? = nil, contextLength: Int? = nil, vision: Bool? = nil) {
        self.id = id
        self.name = name
        self.contextLength = contextLength
        self.vision = vision
    }

    public var displayName: String {
        if let name, !name.isEmpty, name != id { return name }
        return id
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
    public var headers: [String: String]
    public var extraBodyJSON: String
    public var timeoutSeconds: Int?
    public var retries: Int?
    public var lastError: String?

    public init(id: String = UUID().uuidString, name: String, preset: String, kind: ProviderKind,
                wireProtocol: ProviderWireProtocol = .auto, baseUrl: String, keyless: Bool = false,
                enabled: Bool = true, models: [ProviderModelInfo] = [], customModelIds: [String] = [],
                headers: [String: String] = [:], extraBodyJSON: String = "", timeoutSeconds: Int? = nil,
                retries: Int? = nil, lastError: String? = nil) {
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
