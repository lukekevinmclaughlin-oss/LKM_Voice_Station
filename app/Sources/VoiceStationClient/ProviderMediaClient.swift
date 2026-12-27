import Foundation
import VoiceStationCore

/// Universal SiliconFlow & OpenAI-compatible media, speech, embedding, and rerank execution.
/// Zero static single-model whitelists: any dynamically discovered model with the matching workflow
/// executes while enforcing strict SSRF, storage-origin allowlist, magic-header, and byte-limit invariants.
public enum ProviderMediaClient {
    public static let maxImageBytes = 25 * 1024 * 1024
    public static let maxAudioBytes = 25 * 1024 * 1024

    public enum MediaError: LocalizedError, Equatable {
        case invalidURL
        case unsupportedWorkflow(String)
        case missingReferenceImage(String)
        case disallowedStorageOrigin
        case emptyPayload
        case payloadTooLarge(Int, Int)
        case invalidImageFormat
        case unsupportedSpeechRoute(String)

        public var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "Invalid provider base URL."
            case .unsupportedWorkflow(let detail):
                return detail
            case .missingReferenceImage(let model):
                return "Model \(model) is image-to-video (I2V) and requires a reference image."
            case .disallowedStorageOrigin:
                return "Refused to fetch generated media from a non-allowlisted storage origin."
            case .emptyPayload:
                return "Image payload is empty."
            case .payloadTooLarge(let actual, let limit):
                return "Image payload exceeds limit (\(actual) > \(limit) bytes)."
            case .invalidImageFormat:
                return "Unsupported or corrupt image payload (expected PNG, JPEG, or WebP magic header)."
            case .unsupportedSpeechRoute(let route):
                return "Speech synthesis is not supported on provider route \(route)."
            }
        }
    }

    public struct ValidatedImage: Equatable, Sendable {
        public let data: Data
        public let mimeType: String
        public let fileExtension: String

        public init(data: Data, mimeType: String, fileExtension: String) {
            self.data = data
            self.mimeType = mimeType
            self.fileExtension = fileExtension
        }
    }

    public struct VideoPreviewMetadata: Equatable, Sendable {
        public let modelID: String
        public let displayModel: String
        public let previewLabel: String
        public let size: String

        public init(modelID: String, displayModel: String, size: String) {
            self.modelID = modelID
            self.displayModel = displayModel
            self.size = size
            self.previewLabel = "\(displayModel) · \(size)"
        }
    }

    private static let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let jpegMagic: [UInt8] = [0xFF, 0xD8, 0xFF]
    private static let riffMagic: [UInt8] = [0x52, 0x49, 0x46, 0x46]
    private static let webpMagic: [UInt8] = [0x57, 0x45, 0x42, 0x50]

    // MARK: - Binary Image Validation (PNG, JPEG, WebP)

    /// Validate PNG, JPEG, and WebP magic headers while enforcing strict byte limits and corrupt-payload rejection.
    public static func detectImageFormat(_ data: Data) -> (mimeType: String, fileExtension: String)? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 8 && Array(bytes[0..<8]) == pngMagic {
            return ("image/png", "png")
        }
        if bytes.count >= 4 && Array(bytes[0..<3]) == jpegMagic {
            return ("image/jpeg", "jpg")
        }
        if bytes.count >= 12 && Array(bytes[0..<4]) == riffMagic && Array(bytes[8..<12]) == webpMagic {
            return ("image/webp", "webp")
        }
        return nil
    }

    public static func validateImageBytes(_ data: Data, maxBytes: Int = maxImageBytes) throws -> ValidatedImage {
        guard !data.isEmpty else { throw MediaError.emptyPayload }
        guard data.count <= maxBytes else { throw MediaError.payloadTooLarge(data.count, maxBytes) }
        guard let detected = detectImageFormat(data) else { throw MediaError.invalidImageFormat }
        return ValidatedImage(data: data, mimeType: detected.mimeType, fileExtension: detected.fileExtension)
    }

    // MARK: - Strict Storage-Origin Allowlist & SSRF Protection

    private static func isForbiddenIPLiteral(_ host: String) -> Bool {
        let clean = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        let octets = clean.split(separator: ".", omittingEmptySubsequences: false)
        if octets.count == 4, let a = UInt8(octets[0]), let b = UInt8(octets[1]),
           UInt8(octets[2]) != nil, UInt8(octets[3]) != nil {
            if a == 0 || a == 10 || a == 127 { return true }
            if a == 169 && b == 254 { return true }  // cloud metadata / link-local
            if a == 172 && (16...31).contains(b) { return true }
            if a == 192 && b == 168 { return true }
            if a >= 224 { return true }
            return false
        }
        if clean.contains(":") {
            if clean == "::1" || clean == "::" || clean.hasPrefix("fe80:") || clean.hasPrefix("fc") || clean.hasPrefix("fd") {
                return true
            }
            if clean.hasPrefix("::ffff:") {
                return isForbiddenIPLiteral(String(clean.dropFirst(7)))
            }
        }
        return false
    }

    public static func isAllowedStorageURL(_ rawURL: String, providerBaseURL: String) -> Bool {
        guard let components = URLComponents(string: rawURL),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = components.host, !rawHost.isEmpty,
              components.user == nil, components.password == nil,
              !(components.percentEncodedHost ?? "").contains("@") else {
            return false
        }
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let providerHost = URLComponents(string: providerBaseURL)?.host?.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ".")) ?? ""

        if Disclosure.isLoopback(host: host) {
            return Disclosure.isLoopback(host: providerHost) && host == providerHost
        }

        // Remote storage fetches MUST use HTTPS and never target private/link-local/metadata IPs.
        guard scheme == "https", !isForbiddenIPLiteral(host) else { return false }

        if !providerHost.isEmpty && host == providerHost {
            return true
        }

        if ModelCapabilityClassifier.isSiliconFlow(preset: "", baseUrl: providerBaseURL) {
            if host == "siliconflow.com" || host == "siliconflow.cn"
                || host.hasSuffix(".siliconflow.com") || host.hasSuffix(".siliconflow.cn") {
                return true
            }
            let ossPattern = #"^(?:sc-maas|sf-maas|siliconflow)[a-z0-9.-]*\.oss-[a-z0-9-]+\.aliyuncs\.com$"#
            if host.range(of: ossPattern, options: [.regularExpression, .caseInsensitive]) != nil {
                return true
            }
        }

        func hostMatchesDomain(_ candidate: String, _ domain: String) -> Bool {
            candidate == domain || candidate.hasSuffix(".\(domain)")
        }

        if hostMatchesDomain(providerHost, "openai.com")
            && (host == "oaidalleapiprodscus.blob.core.windows.net" || hostMatchesDomain(host, "oaiusercontent.com")) {
            return true
        }
        if hostMatchesDomain(providerHost, "x.ai") && (host == "imgen.x.ai" || host == "vidgen.x.ai") {
            return true
        }
        if hostMatchesDomain(providerHost, "googleapis.com")
            && (host == "generativelanguage.googleapis.com" || host == "storage.googleapis.com") {
            return true
        }

        return false
    }

    // MARK: - SiliconFlow Video Execution (No MiniMax-H3-only lock)

    public static func isMiniMaxHSeries(_ modelID: String) -> Bool {
        modelID.range(of: #"minimax[-_]?h\d+"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Map dimensions like `1280x720` -> `16:9`, `720x1280` -> `9:16`, square -> `1:1`.
    public static func mapVideoSizeToRatio(_ size: String) -> String {
        let trimmed = size.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["16:9", "9:16", "1:1", "4:3", "3:4"].contains(trimmed) { return trimmed }
        let parts = trimmed.lowercased().replacingOccurrences(of: "×", with: "x").split(separator: "x")
        guard parts.count == 2,
              let w = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let h = Int(parts[1].trimmingCharacters(in: .whitespaces)),
              w > 0, h > 0 else {
            return "16:9"
        }
        if w == h { return "1:1" }
        return w > h ? "16:9" : "9:16"
    }

    private static func resolutionFromSize(_ size: String, explicit: String?) -> String {
        if let explicit, !explicit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return explicit.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let parts = size.lowercased().replacingOccurrences(of: "×", with: "x").split(separator: "x")
        if parts.count == 2,
           let w = Int(parts[0].trimmingCharacters(in: .whitespaces)),
           let h = Int(parts[1].trimmingCharacters(in: .whitespaces)),
           min(w, h) >= 1080 {
            return "1080P"
        }
        return "720P"
    }

    /// Build SiliconFlow `/video/submit` payload for ANY dynamically discovered `'video-generation'` model:
    /// - MiniMax H-series: `{ model, prompt, duration, resolution, ratio }`
    /// - Wan 2.2 / Wan 2.1 / general: `{ model, prompt, image_size }` + optional `image` data URL for I2V
    public static func buildSiliconFlowVideoPayload(
        model: ProviderModelInfo,
        prompt: String,
        size: String = "1280x720",
        duration: Int = 6,
        resolution: String? = nil,
        referenceImage: String? = nil,
        negativePrompt: String? = nil,
        seed: Int? = nil
    ) throws -> (payload: [String: Any], preview: VideoPreviewMetadata) {
        let modelID = model.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelID.isEmpty else {
            throw MediaError.unsupportedWorkflow("Video model ID is required.")
        }
        let caps = model.resolvedCapabilities
        guard caps.workflows.contains(.videoGeneration) else {
            throw MediaError.unsupportedWorkflow("Model \(modelID) does not advertise the 'video-generation' workflow.")
        }
        let cleanRef = referenceImage?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasRef = cleanRef?.isEmpty == false
        if caps.videoInputs == [.image] && !hasRef {
            throw MediaError.missingReferenceImage(modelID)
        }

        let effectiveSize = size.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "1280x720" : size.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any]
        if isMiniMaxHSeries(modelID) {
            body = [
                "model": modelID,
                "prompt": prompt,
                "duration": duration,
                "resolution": resolutionFromSize(effectiveSize, explicit: resolution),
                "ratio": mapVideoSizeToRatio(effectiveSize),
            ]
        } else {
            body = [
                "model": modelID,
                "prompt": prompt,
                "image_size": effectiveSize,
            ]
        }
        if let cleanRef, !cleanRef.isEmpty {
            body["image"] = cleanRef
        }
        if let neg = negativePrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !neg.isEmpty {
            body["negative_prompt"] = neg
        }
        if let seed {
            body["seed"] = seed
        }
        let preview = VideoPreviewMetadata(modelID: modelID, displayModel: model.displayName, size: effectiveSize)
        return (body, preview)
    }

    // MARK: - SiliconFlow Image & Image-Edit Execution (No static model locks)

    /// `FLUX.1-Kontext-pro` / `FLUX.1-Kontext-max` expect `input_image`; other SiliconFlow edit models expect `image`.
    public static func usesInputImageField(_ modelID: String) -> Bool {
        modelID.range(of: #"flux\.1[-_]kontext[-_](?:pro|max)(?:$|[/:_-])"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Keep `output_format: "png"` for `FLUX.2-*` models.
    public static func isFlux2Model(_ modelID: String) -> Bool {
        modelID.range(of: #"flux\.2(?:[-_.]|$)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public static func buildSiliconFlowImagePayload(
        model: ProviderModelInfo,
        prompt: String,
        image: String? = nil,
        imageSize: String = "1024x1024",
        seed: Int? = nil
    ) throws -> [String: Any] {
        let modelID = model.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelID.isEmpty else {
            throw MediaError.unsupportedWorkflow("Image model ID is required.")
        }
        let caps = model.resolvedCapabilities
        guard caps.workflows.contains(.imageGeneration) || caps.workflows.contains(.imageEditing) else {
            throw MediaError.unsupportedWorkflow("Model \(modelID) does not advertise image-generation or image-editing capability.")
        }

        let effectiveSize = imageSize.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "1024x1024" : imageSize.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = [
            "model": modelID,
            "prompt": prompt,
            "image_size": effectiveSize,
        ]
        if let cleanImg = image?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanImg.isEmpty {
            if usesInputImageField(modelID) {
                body["input_image"] = cleanImg
            } else {
                body["image"] = cleanImg
            }
        }
        if isFlux2Model(modelID) {
            body["output_format"] = "png"
        }
        if let seed {
            body["seed"] = seed
        }
        return body
    }

    // MARK: - Universal Speech (TTS), Embedding & Rerank Request Builders

    public static func formatSpeechVoice(modelID: String, voice: String, isSiliconFlow: Bool) -> String {
        let trimmed = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        if isSiliconFlow {
            if trimmed.isEmpty { return "\(modelID):alex" }
            if trimmed.contains(":") || trimmed.hasPrefix("speech:") { return trimmed }
            return "\(modelID):\(trimmed)"
        }
        return trimmed.isEmpty ? "alloy" : trimmed
    }

    public static func buildSpeechRequest(
        connection: ProviderConnection,
        model: ProviderModelInfo,
        text: String,
        voice: String = "",
        responseFormat: String = "pcm",
        speed: Double = 1.0,
        apiKey: String?
    ) throws -> URLRequest {
        let base = connection.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard ProviderValidation.validateBaseURL(base) == nil,
              let url = URL(string: "\(base)/audio/speech") else {
            throw MediaError.invalidURL
        }
        guard connection.supportsSpeechExecution else {
            throw MediaError.unsupportedSpeechRoute(connection.preset)
        }
        guard model.effectiveWorkflows.contains(.speech) else {
            throw MediaError.unsupportedWorkflow("Model \(model.id) does not advertise the 'speech' workflow.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = TimeInterval(connection.timeoutSeconds ?? 30)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in connection.headers where !ProviderValidation.blockedHeaderNames.contains(k.lowercased()) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let clampedSpeed = (max(0.25, min(4.0, speed)) * 100).rounded() / 100
        let body: [String: Any] = [
            "model": model.id,
            "input": text,
            "voice": formatSpeechVoice(modelID: model.id, voice: voice, isSiliconFlow: connection.isSiliconFlow),
            "response_format": responseFormat,
            "speed": clampedSpeed,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return req
    }

    private static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/:?#")
        return set
    }()

    private static func validatedGeminiModelSegment(_ rawModelID: String) throws -> (bareID: String, encoded: String) {
        let trimmed = rawModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let bareID = trimmed.hasPrefix("models/") ? String(trimmed.dropFirst(7)) : trimmed
        guard !bareID.isEmpty,
              !bareID.contains("/"), !bareID.contains("?"), !bareID.contains("#"), !bareID.contains(".."),
              !bareID.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              let encoded = bareID.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) else {
            throw MediaError.invalidURL
        }
        return (bareID, encoded)
    }

    public static func buildEmbeddingRequest(
        connection: ProviderConnection,
        model: ProviderModelInfo,
        inputs: [String],
        apiKey: String?
    ) throws -> URLRequest {
        let base = connection.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard ProviderValidation.validateBaseURL(base) == nil else { throw MediaError.invalidURL }
        guard model.effectiveWorkflows.contains(.embedding) else {
            throw MediaError.unsupportedWorkflow("Model \(model.id) does not advertise the 'embedding' workflow.")
        }
        guard !inputs.isEmpty else {
            throw MediaError.unsupportedWorkflow("At least one input text is required for embeddings.")
        }
        let cleanKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if connection.effectiveKind == .gemini {
            let (bareID, encodedID) = try validatedGeminiModelSegment(model.id)
            let endpoint = inputs.count == 1
                ? "\(base)/models/\(encodedID):embedContent"
                : "\(base)/models/\(encodedID):batchEmbedContents"
            guard let url = URL(string: endpoint) else { throw MediaError.invalidURL }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = TimeInterval(connection.timeoutSeconds ?? 30)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            for (k, v) in connection.headers where !ProviderValidation.blockedHeaderNames.contains(k.lowercased()) {
                req.setValue(v, forHTTPHeaderField: k)
            }
            if !cleanKey.isEmpty { req.setValue(cleanKey, forHTTPHeaderField: "x-goog-api-key") }
            let body: [String: Any]
            if inputs.count == 1 {
                body = ["model": "models/\(bareID)", "content": ["parts": [["text": inputs[0]]]]]
            } else {
                body = [
                    "requests": inputs.map { ["model": "models/\(bareID)", "content": ["parts": [["text": $0]]]] }
                ]
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
            return req
        }

        guard let url = URL(string: "\(base)/embeddings") else { throw MediaError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = TimeInterval(connection.timeoutSeconds ?? 30)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in connection.headers where !ProviderValidation.blockedHeaderNames.contains(k.lowercased()) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if !cleanKey.isEmpty { req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization") }
        let body: [String: Any] = ["model": model.id, "input": inputs.count == 1 ? inputs[0] : inputs]
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return req
    }

    public static func buildRerankRequest(
        connection: ProviderConnection,
        model: ProviderModelInfo,
        query: String,
        documents: [String],
        topN: Int? = nil,
        apiKey: String?
    ) throws -> URLRequest {
        let base = connection.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard ProviderValidation.validateBaseURL(base) == nil,
              let url = URL(string: "\(base)/rerank") else {
            throw MediaError.invalidURL
        }
        guard model.effectiveWorkflows.contains(.rerank) else {
            throw MediaError.unsupportedWorkflow("Model \(model.id) does not advertise the 'rerank' workflow.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = TimeInterval(connection.timeoutSeconds ?? 30)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in connection.headers where !ProviderValidation.blockedHeaderNames.contains(k.lowercased()) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = ["model": model.id, "query": query, "documents": documents]
        if let topN, topN > 0 { body["top_n"] = topN }
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return req
    }
}
