import Foundation
import Testing
@testable import VoiceStationCore

@Test func presetsContainAllFifteenStandardProvidersAndNoEnterpriseCloud() {
    let ids = Set(ProviderPreset.all.map(\.preset))
    #expect(ProviderPreset.all.count == 15)
    for expected in ["anthropic", "openai", "openai-responses", "google", "gemini-native",
                     "openrouter", "deepseek", "groq", "mistral", "xai", "together",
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
