import Foundation
import Testing
@testable import VoiceStationClient
@testable import VoiceStationCore

private func fetchModelsAsync(
    connection: ProviderConnection,
    apiKey: String?,
    maxPages: Int = ProviderClient.defaultMaxPages,
    fetchPage: @escaping ProviderClient.PageFetcher
) async throws -> [ProviderModelInfo] {
    try await withCheckedThrowingContinuation { continuation in
        ProviderClient.fetchModels(
            connection: connection,
            apiKey: apiKey,
            maxPages: maxPages,
            fetchPage: fetchPage
        ) { result in
            continuation.resume(with: result)
        }
    }
}

private func jsonData(_ object: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
}

private func queryValue(_ url: URL?, name: String) -> String? {
    guard let url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
    return items.first { $0.name == name }?.value
}

// MARK: - 1. SiliconFlow Multi-Subtype Discovery Beyond Static Lists

@Test func siliconFlowParallelMultiSubtypeDiscoveryClassifiesUnknownModelsWithoutStaticLists() async throws {
    let preset = try #require(ProviderPreset.named("siliconflow"))
    let conn = ProviderConnection.from(preset: preset)
    let lock = NSLock()
    var seenQueries = 0

    let models = try await fetchModelsAsync(connection: conn, apiKey: "sk-sf-test-12345678") { req, done in
        lock.lock()
        seenQueries += 1
        lock.unlock()

        let sub = queryValue(req.url, name: "sub_type")
        let typ = queryValue(req.url, name: "type")
        let rows: [[String: Any]]
        if sub == nil && typ == nil {
            rows = [
                ["id": "NewLab/Unlisted-Chat-32B"],
                ["id": "NewLab/Mystery-T2V-9B"],
                ["id": "NewLab/Mystery-I2V-9B"],
                ["id": "NewLab/Mystery-DualVideo-14B"],
                ["id": "NewLab/Mystery-Paint-v3"],
                ["id": "NewLab/Mystery-Edit-v2"],
                ["id": "NewLab/Mystery-Voice-v1"],
                ["id": "NewLab/Mystery-Vec-v4"],
                ["id": "NewLab/Mystery-Rank-v2"],
            ]
        } else if sub == "chat" {
            rows = [["id": "NewLab/Unlisted-Chat-32B"]]
        } else if sub == "text-to-image" {
            rows = [["id": "NewLab/Mystery-Paint-v3"], ["id": "NewLab/Mystery-Edit-v2"]]
        } else if sub == "image-to-image" {
            rows = [["id": "NewLab/Mystery-Edit-v2"]]
        } else if sub == "text-to-video" {
            rows = [["id": "NewLab/Mystery-T2V-9B"], ["id": "NewLab/Mystery-DualVideo-14B"]]
        } else if sub == "image-to-video" {
            rows = [["id": "NewLab/Mystery-I2V-9B"], ["id": "NewLab/Mystery-DualVideo-14B"]]
        } else if sub == "text-to-speech" {
            rows = [["id": "NewLab/Mystery-Voice-v1"]]
        } else if sub == "embedding" {
            rows = [["id": "NewLab/Mystery-Vec-v4"]]
        } else if sub == "reranker" {
            rows = [["id": "NewLab/Mystery-Rank-v2"]]
        } else if typ == "image" {
            rows = [["id": "NewLab/Mystery-Paint-v3"], ["id": "NewLab/Extra-TypeImage-v1"]]
        } else if typ == "video" {
            rows = [["id": "NewLab/Mystery-I2V-9B"], ["id": "NewLab/Mystery-T2V-9B"]]
        } else if typ == "audio" {
            rows = [["id": "NewLab/Mystery-Voice-v1"], ["id": "FunAudioLLM/SenseVoiceSmall"]]
        } else {
            rows = []
        }
        done(.success((status: 200, data: jsonData(["data": rows]))))
    }

    #expect(seenQueries == ProviderClient.siliconFlowQueries.count)
    let byID = Dictionary(uniqueKeysWithValues: models.map { ($0.id, $0) })

    #expect(byID["NewLab/Unlisted-Chat-32B"]?.chat == true)
    #expect(byID["NewLab/Unlisted-Chat-32B"]?.effectiveWorkflows == [])

    #expect(byID["NewLab/Mystery-T2V-9B"]?.effectiveWorkflows == [.videoGeneration])
    #expect(byID["NewLab/Mystery-T2V-9B"]?.effectiveVideoInputs == [.text])
    #expect(byID["NewLab/Mystery-T2V-9B"]?.chat == false)

    // Authoritative ?sub_type=image-to-video must not be widened to [.text, .image] by ?type=video
    #expect(byID["NewLab/Mystery-I2V-9B"]?.effectiveWorkflows == [.videoGeneration])
    #expect(byID["NewLab/Mystery-I2V-9B"]?.effectiveVideoInputs == [.image])
    #expect(byID["NewLab/Mystery-I2V-9B"]?.chat == false)

    #expect(byID["NewLab/Mystery-DualVideo-14B"]?.effectiveVideoInputs == [.text, .image])
    #expect(byID["NewLab/Mystery-Paint-v3"]?.effectiveWorkflows == [.imageGeneration])
    #expect(byID["NewLab/Mystery-Edit-v2"]?.effectiveWorkflows == [.imageGeneration, .imageEditing])
    #expect(byID["NewLab/Mystery-Voice-v1"]?.effectiveWorkflows == [.speech])
    #expect(byID["NewLab/Mystery-Vec-v4"]?.effectiveWorkflows == [.embedding])
    #expect(byID["NewLab/Mystery-Rank-v2"]?.effectiveWorkflows == [.rerank])
    #expect(byID["NewLab/Extra-TypeImage-v1"]?.effectiveWorkflows == [.imageGeneration])
    #expect(byID["FunAudioLLM/SenseVoiceSmall"]?.effectiveWorkflows == [])
    #expect(byID["FunAudioLLM/SenseVoiceSmall"]?.chat == false)
}

@Test func siliconFlowCNToleratesSubtypeFailuresSoBareModelsAlwaysSucceeds() async throws {
    let conn = ProviderConnection(
        name: "SiliconFlow CN",
        preset: "custom",
        kind: .openaiCompat,
        baseUrl: "https://api.siliconflow.cn/v1"
    )
    #expect(conn.isSiliconFlow)

    let models = try await fetchModelsAsync(connection: conn, apiKey: "sk-sf-cn-12345678") { req, done in
        let sub = queryValue(req.url, name: "sub_type")
        let typ = queryValue(req.url, name: "type")
        if sub == nil && typ == nil {
            let rows: [[String: Any]] = [
                ["id": "Wan-AI/Wan2.2-T2V-A14B"],
                ["id": "Wan-AI/Wan2.2-I2V-A14B"],
                ["id": "MiniMax/MiniMax-H3"],
                ["id": "black-forest-labs/FLUX.1-Kontext-pro"],
                ["id": "FunAudioLLM/CosyVoice2-0.5B"],
                ["id": "BAAI/bge-m3"],
                ["id": "BAAI/bge-reranker-v2-m3"],
                ["id": "Qwen/Qwen3-32B"],
            ]
            done(.success((status: 200, data: jsonData(["data": rows]))))
        } else if sub == "text-to-video" {
            done(.failure(ProviderClient.ClientError.http(400, "unsupported sub_type")))
        } else {
            done(.failure(ProviderClient.ClientError.http(404, "not found")))
        }
    }

    let byID = Dictionary(uniqueKeysWithValues: models.map { ($0.id, $0) })
    #expect(byID["Wan-AI/Wan2.2-T2V-A14B"]?.effectiveVideoInputs == [.text])
    #expect(byID["Wan-AI/Wan2.2-I2V-A14B"]?.effectiveVideoInputs == [.image])
    #expect(byID["MiniMax/MiniMax-H3"]?.effectiveVideoInputs == [.text, .image])
    #expect(byID["black-forest-labs/FLUX.1-Kontext-pro"]?.effectiveWorkflows == [.imageGeneration, .imageEditing])
    #expect(byID["FunAudioLLM/CosyVoice2-0.5B"]?.effectiveWorkflows == [.speech])
    #expect(byID["BAAI/bge-m3"]?.effectiveWorkflows == [.embedding])
    #expect(byID["BAAI/bge-reranker-v2-m3"]?.effectiveWorkflows == [.rerank])
    #expect(byID["Qwen/Qwen3-32B"]?.supportsChat == true)
}

// MARK: - 2. Gemini & Anthropic Multi-Page Pagination

@Test func geminiMultiPagePaginationRequestsPageSize1000AndClassifiesAllSpecialistModels() async throws {
    let preset = try #require(ProviderPreset.named("gemini-native"))
    let conn = ProviderConnection.from(preset: preset)
    let lock = NSLock()
    var requestedPages: [String] = []

    let models = try await fetchModelsAsync(connection: conn, apiKey: "AIzaTestKey0123456789012345678901234") { req, done in
        #expect(queryValue(req.url, name: "pageSize") == "1000")
        let token = queryValue(req.url, name: "pageToken") ?? ""
        lock.lock()
        requestedPages.append(token)
        lock.unlock()

        if token.isEmpty {
            let body: [String: Any] = [
                "models": [
                    ["name": "models/gemini-2.5-flash", "displayName": "Gemini 2.5 Flash", "inputTokenLimit": 1048576, "supportedGenerationMethods": ["generateContent"]],
                    ["name": "models/imagen-3.0-generate-002", "supportedGenerationMethods": ["predict"]],
                ],
                "nextPageToken": "tok-page-2",
            ]
            done(.success((status: 200, data: jsonData(body))))
        } else if token == "tok-page-2" {
            let body: [String: Any] = [
                "models": [
                    ["name": "models/veo-2.0-generate-001", "supportedGenerationMethods": ["predictLongRunning"]],
                    ["name": "models/text-embedding-004", "supportedGenerationMethods": ["embedContent"]],
                ],
                "nextPageToken": "tok-page-3",
            ]
            done(.success((status: 200, data: jsonData(body))))
        } else {
            let body: [String: Any] = [
                "models": [
                    ["name": "models/gemini-2.5-flash-preview-tts", "supportedGenerationMethods": ["generateContent"]],
                    ["name": "models/gemini-decision-2", "supportedGenerationMethods": ["decide"]],
                ]
            ]
            done(.success((status: 200, data: jsonData(body))))
        }
    }

    #expect(requestedPages == ["", "tok-page-2", "tok-page-3"])
    let byID = Dictionary(uniqueKeysWithValues: models.map { ($0.id, $0) })
    #expect(byID.count == 6)
    #expect(byID["gemini-2.5-flash"]?.supportsChat == true)
    #expect(byID["imagen-3.0-generate-002"]?.effectiveWorkflows == [.imageGeneration])
    #expect(byID["veo-2.0-generate-001"]?.effectiveWorkflows == [.videoGeneration])
    #expect(byID["text-embedding-004"]?.effectiveWorkflows == [.embedding])
    #expect(byID["gemini-2.5-flash-preview-tts"]?.effectiveWorkflows == [.speech])
    #expect(byID["gemini-decision-2"]?.effectiveWorkflows == [.typedDecision])
}

@Test func anthropicMultiPagePaginationUsesLimit1000AndRespectsMaxPagesCap() async throws {
    let preset = try #require(ProviderPreset.named("anthropic"))
    let conn = ProviderConnection.from(preset: preset)
    let lock = NSLock()
    var cursors: [String] = []

    let models = try await fetchModelsAsync(connection: conn, apiKey: "sk-ant-test-key-123456") { req, done in
        #expect(queryValue(req.url, name: "limit") == "1000")
        #expect(req.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        let after = queryValue(req.url, name: "after_id") ?? ""
        lock.lock()
        cursors.append(after)
        lock.unlock()

        if after.isEmpty {
            done(.success((status: 200, data: jsonData(["data": [["id": "claude-sonnet-4-5"]], "has_more": true, "last_id": "claude-sonnet-4-5"]))))
        } else if after == "claude-sonnet-4-5" {
            done(.success((status: 200, data: jsonData(["data": [["id": "claude-haiku-4-5"]], "has_more": true, "last_id": "claude-haiku-4-5"]))))
        } else {
            done(.success((status: 200, data: jsonData(["data": [["id": "claude-opus-4-5"]], "has_more": false, "last_id": "claude-opus-4-5"]))))
        }
    }

    #expect(cursors == ["", "claude-sonnet-4-5", "claude-haiku-4-5"])
    #expect(models.map(\.id) == ["claude-haiku-4-5", "claude-opus-4-5", "claude-sonnet-4-5"])

    var endlessCount = 0
    let capped = try await fetchModelsAsync(connection: conn, apiKey: "sk-ant-test-key-123456", maxPages: 3) { _, done in
        lock.lock()
        endlessCount += 1
        let n = endlessCount
        lock.unlock()
        let id = "claude-page-\(n)"
        done(.success((status: 200, data: jsonData(["data": [["id": id]], "has_more": true, "last_id": id]))))
    }
    #expect(endlessCount == 3)
    #expect(capped.count == 3)
}

// MARK: - 3. SiliconFlow Video Execution (MiniMax-H3 + Wan 2.2 T2V + Wan 2.2 I2V + Dynamic Model)

@Test func siliconFlowVideoPayloadsSupportMiniMaxH3Wan22T2VWan22I2VAndDynamicModels() throws {
    #expect(ProviderMediaClient.mapVideoSizeToRatio("1280x720") == "16:9")
    #expect(ProviderMediaClient.mapVideoSizeToRatio("720x1280") == "9:16")
    #expect(ProviderMediaClient.mapVideoSizeToRatio("960x960") == "1:1")

    let mm = try ProviderMediaClient.buildSiliconFlowVideoPayload(
        model: ProviderModelInfo(id: "MiniMax/MiniMax-H3", workflows: [.videoGeneration], videoInputs: [.text, .image], chat: false),
        prompt: "Sunrise over mountains",
        size: "720x1280",
        duration: 6
    )
    #expect(mm.payload["model"] as? String == "MiniMax/MiniMax-H3")
    #expect(mm.payload["ratio"] as? String == "9:16")
    #expect(mm.payload["resolution"] as? String == "720P")
    #expect(mm.payload["duration"] as? Int == 6)

    let wanT2V = try ProviderMediaClient.buildSiliconFlowVideoPayload(
        model: ProviderModelInfo(id: "Wan-AI/Wan2.2-T2V-A14B", workflows: [.videoGeneration], videoInputs: [.text], chat: false),
        prompt: "Train crossing snow bridge",
        size: "1280x720"
    )
    #expect(wanT2V.payload["model"] as? String == "Wan-AI/Wan2.2-T2V-A14B")
    #expect(wanT2V.payload["image_size"] as? String == "1280x720")
    #expect(wanT2V.preview.previewLabel.contains("Wan-AI/Wan2.2-T2V-A14B"))

    let wanI2VModel = ProviderModelInfo(id: "Wan-AI/Wan2.2-I2V-A14B", workflows: [.videoGeneration], videoInputs: [.image], chat: false)
    #expect(throws: ProviderMediaClient.MediaError.missingReferenceImage("Wan-AI/Wan2.2-I2V-A14B")) {
        _ = try ProviderMediaClient.buildSiliconFlowVideoPayload(model: wanI2VModel, prompt: "Animate this")
    }

    let refURL = "data:image/png;base64,iVBORw0KGgo="
    let wanI2V = try ProviderMediaClient.buildSiliconFlowVideoPayload(
        model: wanI2VModel,
        prompt: "Camera glides forward",
        size: "1280x720",
        referenceImage: refURL
    )
    #expect(wanI2V.payload["image_size"] as? String == "1280x720")
    #expect(wanI2V.payload["image"] as? String == refURL)

    // Brand-new dynamic video model executes cleanly and shows its actual name in previews
    let dynamicVideo = ProviderModelInfo(id: "NewLab/HyperVideo-Next", name: "HyperVideo Next", workflows: [.videoGeneration], videoInputs: [.text], chat: false)
    let dynRes = try ProviderMediaClient.buildSiliconFlowVideoPayload(model: dynamicVideo, prompt: "Ocean waves")
    #expect(dynRes.preview.displayModel == "HyperVideo Next")
    #expect(!dynRes.preview.previewLabel.contains("MiniMax"))
}

// MARK: - 4. SiliconFlow Multi-Format Image Validation (PNG/JPEG/WebP) & Edit Rules

@Test func siliconFlowImageValidationEditPayloadRulesAndStorageAllowlist() throws {
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Array(repeating: UInt8(0), count: 16))
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + Array(repeating: UInt8(0), count: 16))
    let webp = Data([0x52, 0x49, 0x46, 0x46, 0x18, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50] + Array(repeating: UInt8(0), count: 16))

    #expect(try ProviderMediaClient.validateImageBytes(png).mimeType == "image/png")
    #expect(try ProviderMediaClient.validateImageBytes(jpeg).mimeType == "image/jpeg")
    #expect(try ProviderMediaClient.validateImageBytes(webp).mimeType == "image/webp")

    #expect(throws: ProviderMediaClient.MediaError.emptyPayload) {
        _ = try ProviderMediaClient.validateImageBytes(Data())
    }
    #expect(throws: ProviderMediaClient.MediaError.invalidImageFormat) {
        _ = try ProviderMediaClient.validateImageBytes(Data("<!DOCTYPE html><html>err</html>".utf8))
    }
    #expect(throws: ProviderMediaClient.MediaError.invalidImageFormat) {
        _ = try ProviderMediaClient.validateImageBytes(Data("RIFF\u{10}\u{00}\u{00}\u{00}WAVEfmt ".utf8))
    }
    #expect(throws: ProviderMediaClient.MediaError.payloadTooLarge(png.count, 10)) {
        _ = try ProviderMediaClient.validateImageBytes(png, maxBytes: 10)
    }

    let src = "data:image/png;base64,iVBORw0KGgo="
    let kontextPro = try ProviderMediaClient.buildSiliconFlowImagePayload(
        model: ProviderModelInfo(id: "Pro/black-forest-labs/FLUX.1-Kontext-pro"),
        prompt: "Make it sunset",
        image: src
    )
    #expect(kontextPro["input_image"] as? String == src)
    #expect(kontextPro["image"] == nil)

    let qwenEdit = try ProviderMediaClient.buildSiliconFlowImagePayload(
        model: ProviderModelInfo(id: "Qwen/Qwen-Image-Edit"),
        prompt: "Change sky",
        image: src
    )
    #expect(qwenEdit["image"] as? String == src)
    #expect(qwenEdit["input_image"] == nil)

    let flux2 = try ProviderMediaClient.buildSiliconFlowImagePayload(
        model: ProviderModelInfo(id: "black-forest-labs/FLUX.2-pro"),
        prompt: "Neon skyline",
        image: src
    )
    #expect(flux2["output_format"] as? String == "png")
    #expect(flux2["image"] as? String == src)

    let sfBase = "https://api.siliconflow.com/v1"
    #expect(ProviderMediaClient.isAllowedStorageURL("https://sc-maas.oss-cn-shanghai.aliyuncs.com/out/a.webp", providerBaseURL: sfBase))
    #expect(ProviderMediaClient.isAllowedStorageURL("https://cdn.siliconflow.cn/out/b.jpg", providerBaseURL: sfBase))
    #expect(!ProviderMediaClient.isAllowedStorageURL("https://evil.example.com/a.png", providerBaseURL: sfBase))
    #expect(!ProviderMediaClient.isAllowedStorageURL("http://169.254.169.254/latest/meta-data", providerBaseURL: sfBase))
    #expect(!ProviderMediaClient.isAllowedStorageURL("http://sc-maas.oss-cn-shanghai.aliyuncs.com/a.png", providerBaseURL: sfBase))
}

// MARK: - 5. Universal Speech, Embedding & Rerank Without Static Whitelists

@Test func universalSpeechEmbeddingAndRerankExecuteDynamicModelsWithRouteGuards() throws {
    var sf = ProviderConnection.from(preset: try #require(ProviderPreset.named("siliconflow")))
    sf.headers = ["X-Trace": "vs-test", "Authorization": "Bearer blocked"]
    sf.timeoutSeconds = 45
    let dynamicTTS = ProviderModelInfo(id: "NewLab/DynamicVoice-2", workflows: [.speech], chat: false)
    let speechReq = try ProviderMediaClient.buildSpeechRequest(
        connection: sf, model: dynamicTTS, text: "Hello", voice: "bella", apiKey: "sk-sf-12345678"
    )
    let speechBody = try #require(speechReq.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
    #expect(speechBody["model"] as? String == "NewLab/DynamicVoice-2")
    #expect(speechBody["voice"] as? String == "NewLab/DynamicVoice-2:bella")
    #expect(speechReq.value(forHTTPHeaderField: "X-Trace") == "vs-test")
    #expect(speechReq.timeoutInterval == 45)

    let anthropic = ProviderConnection.from(preset: try #require(ProviderPreset.named("anthropic")))
    #expect(throws: ProviderMediaClient.MediaError.unsupportedSpeechRoute("anthropic")) {
        _ = try ProviderMediaClient.buildSpeechRequest(connection: anthropic, model: dynamicTTS, text: "Hello", apiKey: "sk-ant")
    }

    let dynamicEmbed = ProviderModelInfo(id: "NewLab/DynamicEmbed-v3", workflows: [.embedding], chat: false)
    let embedReq = try ProviderMediaClient.buildEmbeddingRequest(
        connection: sf, model: dynamicEmbed, inputs: ["hello"], apiKey: "sk-sf-12345678"
    )
    #expect(embedReq.url?.absoluteString == "https://api.siliconflow.com/v1/embeddings")
    #expect(embedReq.value(forHTTPHeaderField: "X-Trace") == "vs-test")
    #expect(embedReq.timeoutInterval == 45)

    let dynamicRerank = ProviderModelInfo(id: "NewLab/DynamicRerank-v2", workflows: [.rerank], chat: false)
    let rerankReq = try ProviderMediaClient.buildRerankRequest(
        connection: sf, model: dynamicRerank, query: "fruit", documents: ["car", "apple"], topN: 1, apiKey: "sk-sf-12345678"
    )
    #expect(rerankReq.url?.absoluteString == "https://api.siliconflow.com/v1/rerank")
    #expect(rerankReq.value(forHTTPHeaderField: "X-Trace") == "vs-test")
    #expect(rerankReq.timeoutInterval == 45)

    // Strict domain/subdomain matching blocks lookalike SSRF origins
    #expect(!ProviderMediaClient.isAllowedStorageURL("https://imgen.x.ai/a.png", providerBaseURL: "https://matrix.ai/v1"))
    #expect(!ProviderMediaClient.isAllowedStorageURL("https://oaidalleapiprodscus.blob.core.windows.net/a.png", providerBaseURL: "https://evil-openai.com/v1"))
    #expect(!ProviderMediaClient.isAllowedStorageURL("https://storage.googleapis.com/a.png", providerBaseURL: "https://evil-googleapis.com/v1beta"))
    #expect(ProviderMediaClient.isAllowedStorageURL("https://imgen.x.ai/a.png", providerBaseURL: "https://api.x.ai/v1"))

    // Wan2.2-TI2V runs T2V cleanly without requiring a reference image
    let ti2v = try ProviderMediaClient.buildSiliconFlowVideoPayload(
        model: ProviderModelInfo(id: "Wan-AI/Wan2.2-TI2V-5B"),
        prompt: "Kite in the sky",
        size: "1280x720"
    )
    #expect(ti2v.payload["model"] as? String == "Wan-AI/Wan2.2-TI2V-5B")
    #expect(ti2v.payload["image_size"] as? String == "1280x720")

    // Gemini embedding rejects path traversal / query injection in model ID
    let gemini = ProviderConnection.from(preset: try #require(ProviderPreset.named("gemini-native")))
    let badGeminiEmbed = ProviderModelInfo(id: "../evil?key=1", workflows: [.embedding], chat: false)
    #expect(throws: ProviderMediaClient.MediaError.invalidURL) {
        _ = try ProviderMediaClient.buildEmbeddingRequest(connection: gemini, model: badGeminiEmbed, inputs: ["hi"], apiKey: "AIzaTest")
    }
}
