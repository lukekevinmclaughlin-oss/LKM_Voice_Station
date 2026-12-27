import Foundation
import Testing
@testable import VoiceStationCore

@Test func presetsContainAllStandardProvidersAndNoEnterpriseCloud() {
    let ids = Set(ProviderPreset.all.map(\.preset))
    #expect(ProviderPreset.all.count == 17)
    for expected in ["anthropic", "openai", "openai-responses", "google", "gemini-native",
                     "openrouter", "siliconflow", "deepseek", "groq", "mistral", "xai", "together", "kie",
                     "ollama", "lmstudio", "vllm", "custom"] {
        #expect(ids.contains(expected), "Missing preset \(expected)")
    }
    for excluded in ["bedrock", "vertex", "foundry", "azure-foundry"] {
        #expect(!ids.contains(excluded), "Enterprise preset \(excluded) should not be included")
    }
}

@Test func baseURLValidationEnforcesHTTPSForRemoteAndAllowsLoopbackHTTP() {
    #expect(ProviderValidation.validateBaseURL("https://api.openai.com/v1") == nil)
    #expect(ProviderValidation.validateBaseURL("http://127.0.0.1:11434/v1") == nil)
    #expect(ProviderValidation.validateBaseURL("http://localhost:8080/v1") == nil)
    #expect(ProviderValidation.validateBaseURL("http://api.example.com/v1") != nil)
    #expect(ProviderValidation.validateBaseURL("https://user:pass@api.example.com/v1") != nil)
    #expect(ProviderValidation.validateBaseURL("") != nil)
}

@Test func headerValidationBlocksAuthHeaders() {
    let ok = ProviderValidation.parseHeaderLines("HTTP-Referer: https://voice.local\nX-Title: Voice Station")
    #expect(ok.error == nil)
    #expect(ok.headers["HTTP-Referer"] == "https://voice.local")
    #expect(ok.headers["X-Title"] == "Voice Station")

    for forbidden in ["Authorization: Bearer secret", "x-api-key: sk-123", "API-Key: abc", "Host: evil.com", "Content-Type: text/plain"] {
        let res = ProviderValidation.parseHeaderLines(forbidden)
        #expect(res.error != nil, "Should reject \(forbidden)")
    }
}

@Test func extraBodyValidationProtectsCoreFields() {
    #expect(ProviderValidation.validateExtraBody("") == nil)
    #expect(ProviderValidation.validateExtraBody("{\"temperature\": 0.2, \"top_p\": 0.9}") == nil)
    #expect(ProviderValidation.validateExtraBody("not json") != nil)
    for protected in ["model", "messages", "input", "tools", "stream", "contents"] {
        #expect(ProviderValidation.validateExtraBody("{\"\(protected)\": \"hijack\"}") != nil)
    }
}

@Test func connectionBrainLaunchMapsEnvAndDisclosureCleanly() throws {
    let groqPreset = try #require(ProviderPreset.named("groq"))
    var conn = ProviderConnection.from(preset: groqPreset)
    conn.headers = ["X-Client": "voice-station"]
    conn.extraBodyJSON = "{\"temperature\": 0.1}"
    conn.timeoutSeconds = 45
    conn.retries = 2

    let launch = conn.brainLaunch(modelId: "llama-3.2-11b-vision-preview", apiKey: "gsk_test_1234567890")
    #expect(launch.spec == "groq:llama-3.2-11b-vision-preview")
    #expect(launch.env["VOICE_STATION_GROQ_BASE_URL"] == "https://api.groq.com/openai/v1")
    #expect(launch.env["GROQ_API_KEY"] == "gsk_test_1234567890")
    #expect(launch.env["VOICE_STATION_EXTRA_HEADERS"]?.contains("X-Client") == true)
    #expect(launch.env["VOICE_STATION_EXTRA_BODY"] == "{\"temperature\": 0.1}")
    #expect(launch.env["VOICE_STATION_REQUEST_TIMEOUT_S"] == "45")
    #expect(launch.env["VOICE_STATION_REQUEST_RETRIES"] == "2")
    #expect(conn.disclosureRecipient == "Groq")
    #expect(!conn.isLoopback)

    let lmPreset = try #require(ProviderPreset.named("lmstudio"))
    let lmConn = ProviderConnection.from(preset: lmPreset)
    #expect(lmConn.isLoopback)
    #expect(lmConn.disclosureRecipient == nil)
}

@Test func childEnvironmentAppliesExtraEnvWithoutOverridingReservedKeys() {
    let env = BrainLaunch.childEnvironment(
        base: ["PATH": "/usr/bin", "OPENAI_API_KEY": "leaked-from-shell"],
        keys: [:],
        ownerToken: "real-owner-token",
        extraEnv: [
            "VOICE_STATION_LOCAL_ENGINE_BASE_URL": "http://127.0.0.1:54321/v1",
            "LOCAL_ENGINE_API_KEY": "ephemeral-token",
            "VOICE_STATION_OWNER_TOKEN": "spoofed",
            "VOICE_STATION_EXIT_WITH_APP": "0",
        ]
    )
    #expect(env["OPENAI_API_KEY"] == nil)
    #expect(env["VOICE_STATION_OWNER_TOKEN"] == "real-owner-token")
    #expect(env["VOICE_STATION_EXIT_WITH_APP"] == "1")
    #expect(env["VOICE_STATION_LOCAL_ENGINE_BASE_URL"] == "http://127.0.0.1:54321/v1")
    #expect(env["LOCAL_ENGINE_API_KEY"] == "ephemeral-token")
    #expect(env["VOICE_STATION_APP_KEYS"] == "LOCAL_ENGINE_API_KEY")
}

@Test func localModelNamingAndMemoryFit() {
    #expect(LocalModelNaming.prettyName(from: "Qwen2.5-VL-7B-Instruct-Q4_K_M.gguf") == "Qwen2.5-VL-7B-Instruct-Q4_K_M")
    #expect(LocalModelNaming.prettyName(from: "Llama-3-8B-00001-of-00003.gguf") == "Llama-3-8B")
    #expect(LocalModelNaming.quantization(from: "Qwen2.5-VL-7B-Q4_K_M.gguf") == "Q4_K_M")
    #expect(LocalModelNaming.quantization(from: "Qwen2.5-VL-7B-4bit") == "4BIT")
    #expect(LocalModelNaming.isProjectorFile("mmproj-model-f16.gguf"))
    #expect(!LocalModelNaming.isProjectorFile("qwen2.5-7b-q4.gguf"))
    #expect(!LocalModelNaming.isSecondarySplitPart("model-00001-of-00003.gguf"))
    #expect(LocalModelNaming.isSecondarySplitPart("model-00002-of-00003.gguf"))
    #expect(LocalModelNaming.looksLikeVision(name: "Qwen2.5-VL-7B"))
    #expect(LocalModelNaming.looksLikeVision(name: "custom-model", configDict: ["vision_config": [:]]))

    let smallFit = LocalMemoryFit.estimate(weightsBytes: 4 * 1_073_741_824, contextLimit: 8192,
                                           totalMemoryBytes: 32 * 1_073_741_824)
    #expect(smallFit.verdict == .fits)

    let hugeFit = LocalMemoryFit.estimate(weightsBytes: 30 * 1_073_741_824, contextLimit: 16384,
                                          totalMemoryBytes: 16 * 1_073_741_824)
    #expect(hugeFit.verdict == .tooLarge)
}

@Test func disclosureTreatsLocalEngineAsLocalAndNamesNewCloudVendors() {
    #expect(Disclosure.recipient(spec: "local-engine:qwen2.5-vl") == nil)
    #expect(Disclosure.recipient(spec: "local-engine:qwen2.5-vl", baseURL: { _ in "http://127.0.0.1:51234/v1" }) == nil)
    #expect(Disclosure.company(vendor: "groq") == "Groq")
    #expect(Disclosure.company(vendor: "mistral") == "Mistral")
    #expect(Disclosure.company(vendor: "xai") == "xAI")
    #expect(Disclosure.company(vendor: "together") == "Together AI")
}

@Test func customServerAcceptsUnlistedModelIDsAndRoutesEachSupportedFormat() throws {
    var custom = ProviderConnection.from(preset: try #require(ProviderPreset.named("custom")))
    custom.baseUrl = "https://models.example.org/team/v1/"
    custom.keyless = false
    custom.models = [ProviderModelInfo(id: "listed")]
    custom.customModelIds = ["team/private:latest", " listed "]
    #expect(custom.allModels.map(\.id) == ["listed", "team/private:latest"])
    #expect(custom.disclosureRecipient == "models.example.org")
    let cases: [(ProviderWireProtocol, String)] = [
        (.chatCompletions, "openai-compatible"), (.responses, "openai"),
        (.anthropicMessages, "anthropic"), (.geminiNative, "gemini")
    ]
    for (wire, vendor) in cases {
        custom.wireProtocol = wire
        let launch = custom.brainLaunch(modelId: "team/private:latest", apiKey: "test-key")
        #expect(launch.spec == vendor + ":team/private:latest")
        #expect(launch.env[custom.brainRouting.baseUrlEnv] == "https://models.example.org/team/v1")
        #expect(launch.env[custom.brainRouting.keyEnv] == "test-key")
    }
    #expect(ProviderValidation.validateBaseURL("https://models.example.org/v1?key=secret") != nil)
    #expect(ProviderValidation.parseHeaderLines("X-Goog-Api-Key: secret").error != nil)
}

@Test func legacyProviderModelAndConnectionJSONDecodesWithoutOptionalCapabilityFields() throws {
    let legacyModelJSON = #"{"id":"Qwen/Qwen3-32B","name":"Qwen 3 32B","contextLength":131072,"vision":false}"#
    let decodedModel = try JSONDecoder().decode(ProviderModelInfo.self, from: Data(legacyModelJSON.utf8))
    #expect(decodedModel.id == "Qwen/Qwen3-32B")
    #expect(decodedModel.workflows == nil)
    #expect(decodedModel.videoInputs == nil)
    #expect(decodedModel.chat == nil)
    #expect(decodedModel.supportsChat == true)

    // Pre-refresh Kev-4B without dynamic metadata falls back to static compatibility override
    let kev = ProviderModelInfo(id: "Kev-4B")
    #expect(kev.effectiveWorkflows == [.typedDecision])
    #expect(!kev.supportsChat)

    // Legacy ProviderConnection JSON without selectedModelIds or model capability fields decodes cleanly
    let legacyConnJSON = """
    {"id":"conn-1","name":"Legacy OpenAI","preset":"openai","kind":"openai-compat","wireProtocol":"auto",\
    "baseUrl":"https://api.openai.com/v1","keyless":false,"enabled":true,\
    "models":[{"id":"gpt-4o-mini"},{"id":"gpt-image-1"}],\
    "customModelIds":["custom-chat"],"headers":{},"extraBodyJSON":""}
    """
    let decodedConn = try JSONDecoder().decode(ProviderConnection.self, from: Data(legacyConnJSON.utf8))
    #expect(decodedConn.selectedModelIds == nil)
    #expect(decodedConn.isModelEnabled("gpt-4o-mini"))
    #expect(decodedConn.isModelEnabled("gpt-image-1"))
    #expect(decodedConn.isModelEnabled("custom-chat"))
    #expect(decodedConn.models.first { $0.id == "gpt-image-1" }?.effectiveWorkflows == [.imageGeneration, .imageEditing])

    // Live discovered metadata always takes precedence over static overrides
    let liveKev = ProviderModelInfo(id: "Kev-4B", workflows: [.imageGeneration], chat: true)
    #expect(liveKev.effectiveWorkflows == [.imageGeneration])
    #expect(liveKev.supportsChat)
}

@Test func refreshAutoEnablesNewlyDiscoveredModelsWhileHonoringExplicitUserDeselections() throws {
    let sfPreset = try #require(ProviderPreset.named("siliconflow"))
    var conn = ProviderConnection.from(preset: sfPreset)
    conn.customModelIds = ["custom-manual-1"]
    conn.models = [
        ProviderModelInfo(id: "Qwen/Qwen3-32B", workflows: [], chat: true),
        ProviderModelInfo(id: "black-forest-labs/FLUX.1-dev", workflows: [.imageGeneration], chat: false),
    ]
    // User explicitly unchecks FLUX.1-dev AND custom-manual-1
    conn.setModelEnabled("black-forest-labs/FLUX.1-dev", enabled: false)
    conn.setModelEnabled("custom-manual-1", enabled: false)
    #expect(conn.hasUncheckedAvailableModels)
    #expect(!conn.isModelEnabled("black-forest-labs/FLUX.1-dev"))
    #expect(!conn.isModelEnabled("custom-manual-1"))

    // Refresh discovers a brand-new video model and keeps previous two; unchecked custom model stays unchecked
    let outcome = conn.applyRefreshedModels([
        ProviderModelInfo(id: "Qwen/Qwen3-32B", workflows: [], chat: true),
        ProviderModelInfo(id: "black-forest-labs/FLUX.1-dev", workflows: [.imageGeneration], chat: false),
        ProviderModelInfo(id: "Wan-AI/Wan2.2-I2V-A14B", workflows: [.videoGeneration], videoInputs: [.image], chat: false),
    ])
    #expect(outcome.newlyEnabledIDs == ["Wan-AI/Wan2.2-I2V-A14B"])
    #expect(outcome.preservedUncheckedIDs.contains("black-forest-labs/FLUX.1-dev"))
    #expect(outcome.preservedUncheckedIDs.contains("custom-manual-1"))
    #expect(conn.isModelEnabled("Qwen/Qwen3-32B"))
    #expect(conn.isModelEnabled("Wan-AI/Wan2.2-I2V-A14B"))
    #expect(!conn.isModelEnabled("black-forest-labs/FLUX.1-dev"))
    #expect(!conn.isModelEnabled("custom-manual-1"))

    // 1-click "Enable all available" restores all unchecked models
    conn.enableAllAvailableModels()
    #expect(!conn.hasUncheckedAvailableModels)
    #expect(conn.isModelEnabled("black-forest-labs/FLUX.1-dev"))
    #expect(conn.isModelEnabled("custom-manual-1"))

    // If active selected list is empty on refresh, unchecked customModelIds must not block auto-select-all
    conn.selectedModelIds = []
    let emptyOutcome = conn.applyRefreshedModels([
        ProviderModelInfo(id: "Qwen/Qwen3-32B", workflows: [], chat: true),
        ProviderModelInfo(id: "Wan-AI/Wan2.2-I2V-A14B", workflows: [.videoGeneration], videoInputs: [.image], chat: false),
    ])
    #expect(emptyOutcome.selectedModelIDs == ["Qwen/Qwen3-32B", "Wan-AI/Wan2.2-I2V-A14B"])
}

@Test func capabilityBadgesCategoriesSummarySpeechGuardAndChatPickerSpecialistHints() throws {
    let sfPreset = try #require(ProviderPreset.named("siliconflow"))
    var sf = ProviderConnection.from(preset: sfPreset)
    sf.customModelIds = []
    sf.models = [
        ProviderModelInfo(id: "Qwen/Qwen3-VL-32B", vision: true, workflows: [], chat: true),
        ProviderModelInfo(id: "black-forest-labs/FLUX.1-Kontext-pro", workflows: [.imageGeneration, .imageEditing], chat: false),
        ProviderModelInfo(id: "Wan-AI/Wan2.2-I2V-A14B", workflows: [.videoGeneration], videoInputs: [.image], chat: false),
        ProviderModelInfo(id: "MiniMax/MiniMax-H3", workflows: [.videoGeneration], videoInputs: [.text, .image], chat: false),
        ProviderModelInfo(id: "FunAudioLLM/CosyVoice2-0.5B", workflows: [.speech], chat: false),
        ProviderModelInfo(id: "BAAI/bge-m3", workflows: [.embedding], chat: false),
        ProviderModelInfo(id: "BAAI/bge-reranker-v2-m3", workflows: [.rerank], chat: false),
    ]

    #expect(sf.models[0].capabilityBadges == ["Chat"])
    #expect(sf.models[1].capabilityBadges == ["Image", "Image edit"])
    #expect(sf.models[2].capabilityBadges == ["Video I2V"])
    #expect(sf.models[3].capabilityBadges == ["Video", "Video I2V"])
    #expect(sf.models[4].capabilityBadges == ["Voice"])
    #expect(sf.models[5].capabilityBadges == ["Embed"])
    #expect(sf.models[6].capabilityBadges == ["Rerank"])

    // Wan2.2-TI2V classifies as dual text+image, never I2V-only
    let ti2v = ProviderModelInfo(id: "Wan-AI/Wan2.2-TI2V-5B")
    #expect(ti2v.effectiveWorkflows == [.videoGeneration])
    #expect(ti2v.effectiveVideoInputs == [.text, .image])
    #expect(ti2v.capabilityBadges == ["Video", "Video I2V"])

    #expect(sf.models(in: .video).count == 2)
    #expect(sf.models(in: .search).count == 2)
    #expect(sf.capabilitySummary.formatted.contains("7 models"))
    #expect(sf.supportsSpeechExecution)
    #expect(sf.enabledModels(for: .speech).map(\.id) == ["FunAudioLLM/CosyVoice2-0.5B"])
    #expect(Disclosure.company(vendor: "siliconflow") == "SiliconFlow")
    #expect(Disclosure.company(vendor: "kie") == "KIE")

    // Non-speech providers (Anthropic, Google OpenAI-compat, OpenRouter, Mistral, xAI) are guarded
    for blockedPreset in ["anthropic", "google", "openrouter", "mistral", "xai", "deepseek"] {
        let conn = ProviderConnection.from(preset: try #require(ProviderPreset.named(blockedPreset)))
        #expect(!conn.supportsSpeechExecution, "Expected speech blocked for \(blockedPreset)")
    }
    let customOpenRouter = ProviderConnection(
        name: "Custom OR", preset: "custom", kind: .openaiCompat, baseUrl: "https://openrouter.ai/api/v1"
    )
    #expect(!customOpenRouter.supportsSpeechExecution)

    // Searching for a connected specialist model inside Chat Model Picker yields a clear slot hint
    let anthropic = ProviderConnection.from(preset: try #require(ProviderPreset.named("anthropic")))
    let hints = ProviderConnection.chatPickerSpecialistHints(query: "Wan2.2", connections: [sf, anthropic])
    #expect(hints.count == 1)
    #expect(hints[0].slot == .videoGeneration)
    #expect(hints[0].message.contains("Video specialist slot"))
}
