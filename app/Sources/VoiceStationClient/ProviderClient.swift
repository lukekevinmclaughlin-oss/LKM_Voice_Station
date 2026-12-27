import Foundation
import VoiceStationCore

/// Live dynamic model discovery for any saved API or local server connection.
public enum ProviderClient {
    public enum ClientError: LocalizedError {
        case invalidURL
        case http(Int, String)
        case decodingFailed(String)

        public var errorDescription: String? {
            switch self {
            case .invalidURL: return "Invalid provider base URL."
            case .http(let code, let detail):
                return detail.isEmpty ? "Server returned HTTP \(code)." : "HTTP \(code): \(detail)"
            case .decodingFailed(let detail): return detail
            }
        }
    }

    public typealias PageFetcher = (
        _ request: URLRequest,
        _ completion: @escaping (Result<(status: Int, data: Data), Error>) -> Void
    ) -> Void

    public static let defaultMaxPages = 10

    /// SiliconFlow parallel discovery queries: bare `/models` plus all subtype and type filters.
    public static let siliconFlowQueries: [(key: String?, value: String?)] = [
        (nil, nil),
        ("sub_type", "chat"),
        ("sub_type", "text-to-image"),
        ("sub_type", "image-to-image"),
        ("sub_type", "text-to-video"),
        ("sub_type", "image-to-video"),
        ("sub_type", "text-to-speech"),
        ("sub_type", "embedding"),
        ("sub_type", "reranker"),
        ("type", "image"),
        ("type", "video"),
        ("type", "audio"),
    ]

    /// Do not forward custom headers or credentials to a second URL.
    private final class DirectRequest: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let queryValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+#")
        return set
    }()

    private static func encodeQueryValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? value
    }

    private static func buildRequest(url: URL, connection: ProviderConnection, cleanKey: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (k, v) in connection.headers where !ProviderValidation.blockedHeaderNames.contains(k.lowercased()) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if !cleanKey.isEmpty {
            switch connection.effectiveKind {
            case .anthropic:
                req.setValue(cleanKey, forHTTPHeaderField: "x-api-key")
                req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            case .gemini:
                req.setValue(cleanKey, forHTTPHeaderField: "x-goog-api-key")
            case .openaiCompat, .openaiResponses:
                req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
            }
        } else if connection.effectiveKind == .anthropic {
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        return req
    }

    private static func defaultFetcher(connection: ProviderConnection, cleanKey: String) -> PageFetcher {
        return { req, done in
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = TimeInterval(connection.timeoutSeconds ?? 15)
            cfg.timeoutIntervalForResource = TimeInterval(connection.timeoutSeconds ?? 20)
            if connection.isLoopback { cfg.connectionProxyDictionary = [:] }
            cfg.httpShouldSetCookies = false
            cfg.urlCredentialStorage = nil
            let session = URLSession(configuration: cfg, delegate: DirectRequest(), delegateQueue: nil)
            session.dataTask(with: req) { data, resp, err in
                defer { session.finishTasksAndInvalidate() }
                if let err {
                    let scrubbed = BrainLaunch.redact(err.localizedDescription, secrets: cleanKey.isEmpty ? [] : [cleanKey])
                    done(.failure(ClientError.decodingFailed(scrubbed)))
                    return
                }
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if (300...399).contains(status) {
                    done(.failure(ClientError.http(status, "Use the final API base URL. Model listing cannot follow redirects.")))
                    return
                }
                guard (200...299).contains(status), let data else {
                    let rawBody = data.map { String(decoding: $0.prefix(300), as: UTF8.self) } ?? ""
                    let scrubbed = BrainLaunch.redact(rawBody.trimmingCharacters(in: .whitespacesAndNewlines),
                                                      secrets: cleanKey.isEmpty ? [] : [cleanKey])
                    done(.failure(ClientError.http(status, scrubbed)))
                    return
                }
                done(.success((status: status, data: data)))
            }.resume()
        }
    }

    /// Query `/models` on `connection` (SiliconFlow multi-subtype, Gemini paginated, Anthropic paginated,
    /// or OpenAI-compatible) and return 100% of discovered models with workflow metadata.
    public static func fetchModels(connection: ProviderConnection, apiKey: String?,
                                   completion: @escaping (Result<[ProviderModelInfo], Error>) -> Void) {
        fetchModels(connection: connection, apiKey: apiKey, maxPages: defaultMaxPages, fetchPage: nil, completion: completion)
    }

    /// Testable overload allowing an injected `fetchPage` transport and custom `maxPages` cap.
    public static func fetchModels(connection: ProviderConnection, apiKey: String?,
                                   maxPages: Int = defaultMaxPages,
                                   fetchPage: PageFetcher? = nil,
                                   completion: @escaping (Result<[ProviderModelInfo], Error>) -> Void) {
        let base = connection.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard ProviderValidation.validateBaseURL(base) == nil else {
            DispatchQueue.main.async { completion(.failure(ClientError.invalidURL)) }
            return
        }
        let modelsBase = base.hasSuffix("/models") ? base : "\(base)/models"
        let cleanKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fetcher = fetchPage ?? defaultFetcher(connection: connection, cleanKey: cleanKey)
        let pageCap = max(1, min(50, maxPages))
        let kind = connection.effectiveKind

        // 1. SiliconFlow: parallel bare /models + subtype & type queries
        if (kind == .openaiCompat || kind == .openaiResponses) && connection.isSiliconFlow {
            let group = DispatchGroup()
            let lock = NSLock()
            var slotResults: [Result<[ProviderModelInfo], Error>?] = Array(repeating: nil, count: siliconFlowQueries.count)

            for (idx, query) in siliconFlowQueries.enumerated() {
                let endpoint: String
                if let k = query.key, let v = query.value {
                    endpoint = "\(modelsBase)?\(k)=\(encodeQueryValue(v))"
                } else {
                    endpoint = modelsBase
                }
                guard let url = URL(string: endpoint) else { continue }
                let req = buildRequest(url: url, connection: connection, cleanKey: cleanKey)
                group.enter()
                fetcher(req) { res in
                    let mapped: Result<[ProviderModelInfo], Error> = res.map { payload in
                        parseModelsPage(
                            data: payload.data,
                            kind: kind,
                            subtypeHint: query,
                            preset: "siliconflow",
                            deferFallback: true
                        ).models
                    }
                    lock.lock()
                    slotResults[idx] = mapped
                    lock.unlock()
                    group.leave()
                }
            }

            group.notify(queue: .main) {
                let bareResult: Result<[ProviderModelInfo], Error>? = slotResults.first ?? nil
                var batches: [[ProviderModelInfo]] = []
                for item in slotResults {
                    if case .success(let list)? = item {
                        batches.append(list)
                    }
                }
                if batches.isEmpty {
                    if case .failure(let bareErr)? = bareResult {
                        completion(.failure(bareErr))
                    } else {
                        completion(.success([]))
                    }
                    return
                }
                if case .failure(let bareErr)? = bareResult,
                   case ClientError.http(let code, _) = bareErr,
                   (code == 401 || code == 403),
                   batches.allSatisfy(\.isEmpty) {
                    completion(.failure(bareErr))
                    return
                }
                completion(.success(mergeDiscoveredModels(batches)))
            }
            return
        }

        // 2. Paginated discovery for Gemini (pageSize=1000 + nextPageToken), Anthropic (limit=1000 + after_id),
        // and OpenAI/compat gateways (with safe page cap & cycle detection).
        func fetchNextPage(pageIndex: Int, cursor: String?, seenCursors: Set<String>, accumulated: [[ProviderModelInfo]]) {
            let endpoint: String
            switch kind {
            case .gemini:
                if let cursor, !cursor.isEmpty {
                    endpoint = "\(modelsBase)?pageSize=1000&pageToken=\(encodeQueryValue(cursor))"
                } else {
                    endpoint = "\(modelsBase)?pageSize=1000"
                }
            case .anthropic:
                if let cursor, !cursor.isEmpty {
                    let (_, cursorVal) = splitCursor(cursor)
                    endpoint = "\(modelsBase)?limit=1000&after_id=\(encodeQueryValue(cursorVal))"
                } else {
                    endpoint = "\(modelsBase)?limit=1000"
                }
            case .openaiCompat, .openaiResponses:
                if pageIndex == 0 || (cursor?.isEmpty ?? true) {
                    endpoint = modelsBase
                } else if let cursor {
                    let (param, cursorVal) = splitCursor(cursor)
                    let sep = modelsBase.contains("?") ? "&" : "?"
                    endpoint = "\(modelsBase)\(sep)\(param)=\(encodeQueryValue(cursorVal))"
                } else {
                    endpoint = modelsBase
                }
            }

            guard let url = URL(string: endpoint) else {
                DispatchQueue.main.async { completion(.failure(ClientError.invalidURL)) }
                return
            }
            let req = buildRequest(url: url, connection: connection, cleanKey: cleanKey)
            fetcher(req) { res in
                switch res {
                case .failure(let err):
                    if accumulated.isEmpty {
                        DispatchQueue.main.async { completion(.failure(err)) }
                    } else {
                        DispatchQueue.main.async { completion(.success(mergeDiscoveredModels(accumulated))) }
                    }
                case .success(let payload):
                    let page = parseModelsPage(data: payload.data, kind: kind, preset: connection.preset)
                    var nextAcc = accumulated
                    nextAcc.append(page.models)
                    if let nextCursor = page.nextCursor, !nextCursor.isEmpty,
                       pageIndex + 1 < pageCap, !seenCursors.contains(nextCursor) {
                        var nextSeen = seenCursors
                        nextSeen.insert(nextCursor)
                        fetchNextPage(pageIndex: pageIndex + 1, cursor: nextCursor, seenCursors: nextSeen, accumulated: nextAcc)
                    } else {
                        DispatchQueue.main.async { completion(.success(mergeDiscoveredModels(nextAcc))) }
                    }
                }
            }
        }

        fetchNextPage(pageIndex: 0, cursor: nil, seenCursors: [], accumulated: [])
    }

    private static func splitCursor(_ raw: String) -> (param: String, value: String) {
        if let colon = raw.firstIndex(of: ":") {
            let param = String(raw[..<colon])
            let val = String(raw[raw.index(after: colon)...])
            if param == "after_id" || param == "pageToken" || param == "page_token" {
                return (param, val)
            }
        }
        return ("after_id", raw)
    }

    public static func parseModelsResponse(data: Data, kind: ProviderKind) -> [ProviderModelInfo] {
        let page = parseModelsPage(data: data, kind: kind)
        return mergeDiscoveredModels([page.models])
    }

    public static func parseModelsPage(data: Data, kind: ProviderKind,
                                       subtypeHint: (key: String?, value: String?) = (nil, nil),
                                       preset: String = "",
                                       deferFallback: Bool = false) -> (models: [ProviderModelInfo], nextCursor: String?) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ([], nil) }
        var out: [ProviderModelInfo] = []

        if kind == .gemini {
            if let models = obj["models"] as? [[String: Any]] {
                for row in models {
                    if let parsed = classifyGeminiRow(row) {
                        out.append(parsed)
                    }
                }
            }
            let nextToken = (obj["nextPageToken"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (out, nextToken?.isEmpty == false ? nextToken : nil)
        }

        if let rows = (obj["data"] as? [[String: Any]]) ?? (obj["models"] as? [[String: Any]]) {
            for row in rows {
                if let parsed = classifyOpenAIRow(row, subtypeHint: subtypeHint, preset: preset, deferFallback: deferFallback) {
                    out.append(parsed)
                }
            }
        }

        var nextCursor: String? = nil
        if (obj["has_more"] as? Bool) == true,
           let lastID = (obj["last_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !lastID.isEmpty {
            nextCursor = "after_id:\(lastID)"
        }
        if nextCursor == nil,
           let tok = (obj["nextPageToken"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tok.isEmpty {
            nextCursor = "pageToken:\(tok)"
        }
        if nextCursor == nil,
           let tok = (obj["next_page_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tok.isEmpty {
            nextCursor = "page_token:\(tok)"
        }
        return (out, nextCursor)
    }

    private static func classifyGeminiRow(_ row: [String: Any]) -> ProviderModelInfo? {
        guard let rawName = row["name"] as? String else { return nil }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let id = trimmed.hasPrefix("models/") ? String(trimmed.dropFirst(7)) : trimmed
        let display = (row["displayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = row["inputTokenLimit"] as? Int
        let methods = Set((row["supportedGenerationMethods"] as? [String]) ?? [])
        let lower = id.lowercased()

        let supportsGenerate = methods.contains("generateContent")
        let supportsEmbed = methods.contains("embedContent") || methods.contains("batchEmbedContents") || methods.contains("embedText")
        let supportsPredict = methods.contains("predict") || methods.contains("predictLongRunning") || methods.contains("generateImages")

        var workflows: [ModelWorkflow] = []
        var videoInputs: [VideoInputMode] = []
        var chat = false
        var vision: Bool? = nil

        if ModelCapabilityClassifier.looksLikeTypedDecision(modelID: id) {
            workflows.append(.typedDecision)
            chat = false
            vision = false
        } else if supportsEmbed || ModelCapabilityClassifier.looksLikeEmbedding(modelID: id) {
            workflows.append(.embedding)
            chat = false
            vision = false
        } else if lower.contains("veo") || (supportsPredict && lower.contains("video")) {
            workflows.append(.videoGeneration)
            videoInputs = [.text, .image]
            chat = false
            vision = false
        } else if lower.contains("imagen") || methods.contains("generateImages") {
            workflows.append(.imageGeneration)
            chat = false
            vision = false
        } else if ModelCapabilityClassifier.looksLikeSpeechTTS(modelID: id) {
            workflows.append(.speech)
            chat = false
            vision = false
        } else if ModelCapabilityClassifier.looksLikeGeminiMultimodalImage(modelID: id) {
            workflows = [.imageGeneration, .imageEditing]
            chat = supportsGenerate
            vision = true
        } else if supportsGenerate || methods.isEmpty {
            let inferred = ModelCapabilityClassifier.inferFromID(id)
            workflows = inferred.workflows
            videoInputs = inferred.videoInputs
            chat = inferred.chat
            vision = chat && !lower.hasPrefix("gemma-2")
        } else {
            let inferred = ModelCapabilityClassifier.inferFromID(id)
            workflows = inferred.workflows
            videoInputs = inferred.videoInputs
            chat = false
            vision = false
        }

        let orderedWF = ModelCapabilityClassifier.orderedWorkflows(workflows)
        let orderedVI = orderedWF.contains(.videoGeneration) ? ModelCapabilityClassifier.orderedVideoInputs(videoInputs) : []
        return ProviderModelInfo(
            id: id,
            name: display?.isEmpty == false ? display : nil,
            contextLength: ctx,
            vision: vision,
            workflows: orderedWF,
            videoInputs: orderedVI.isEmpty ? nil : orderedVI,
            chat: chat
        )
    }

    private static func classifyOpenAIRow(_ row: [String: Any],
                                          subtypeHint: (key: String?, value: String?),
                                          preset: String,
                                          deferFallback: Bool) -> ProviderModelInfo? {
        guard let rawID = (row["id"] as? String) ?? (row["name"] as? String) else { return nil }
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        let rawDisplay = (row["display_name"] as? String) ?? (row["name"] as? String)
        let display = rawDisplay?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = (row["context_length"] as? Int)
            ?? (row["max_context_length"] as? Int)
            ?? (row["context_window"] as? Int)
            ?? (row["inputTokenLimit"] as? Int)

        var vision: Bool? = nil
        var workflows: [ModelWorkflow] = []
        var videoInputs: [VideoInputMode] = []
        var explicitChat: Bool? = nil
        var hasExplicitSignal = false

        func applyModalities(inputs: [String], outputs: [String]) {
            let inLower = inputs.map { $0.lowercased() }
            let outLower = outputs.map { $0.lowercased() }
            if !inLower.isEmpty && vision == nil {
                vision = inLower.contains("image")
            }
            if !outLower.isEmpty {
                hasExplicitSignal = true
                if outLower.contains("image") {
                    workflows.append(.imageGeneration)
                    if inLower.contains("image") {
                        workflows.append(.imageEditing)
                    }
                }
                if outLower.contains("video") {
                    workflows.append(.videoGeneration)
                    if inLower.contains("image") { videoInputs.append(.image) }
                    if inLower.contains("text") || inLower.isEmpty { videoInputs.append(.text) }
                }
                if outLower.contains("audio") && !outLower.contains("text") {
                    workflows.append(.speech)
                }
                if outLower.contains("embeddings") || outLower.contains("embedding") {
                    workflows.append(.embedding)
                }
                if explicitChat == nil {
                    explicitChat = outLower.contains("text")
                }
            }
        }

        if let arch = row["architecture"] as? [String: Any] {
            applyModalities(
                inputs: (arch["input_modalities"] as? [String]) ?? [],
                outputs: (arch["output_modalities"] as? [String]) ?? []
            )
        }
        if let mods = row["modalities"] as? [String: Any] {
            applyModalities(
                inputs: (mods["input"] as? [String]) ?? [],
                outputs: (mods["output"] as? [String]) ?? []
            )
        }

        let rowSub = ((row["sub_type"] as? String) ?? (row["subtype"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rowType = ((row["type"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let subHint = (subtypeHint.key == "sub_type" ? subtypeHint.value?.lowercased() : nil) ?? rowSub
        let typeHint = (subtypeHint.key == "type" ? subtypeHint.value?.lowercased() : nil) ?? rowType

        switch subHint {
        case "chat":
            hasExplicitSignal = true
            explicitChat = true
        case "text-to-image":
            hasExplicitSignal = true
            workflows.append(.imageGeneration)
            explicitChat = false
        case "image-to-image":
            hasExplicitSignal = true
            workflows.append(.imageEditing)
            explicitChat = false
        case "text-to-video":
            hasExplicitSignal = true
            workflows.append(.videoGeneration)
            videoInputs.append(.text)
            explicitChat = false
        case "image-to-video":
            hasExplicitSignal = true
            workflows.append(.videoGeneration)
            videoInputs.append(.image)
            explicitChat = false
        case "text-to-speech":
            hasExplicitSignal = true
            workflows.append(.speech)
            explicitChat = false
        case "embedding":
            hasExplicitSignal = true
            workflows.append(.embedding)
            explicitChat = false
        case "reranker", "rerank":
            hasExplicitSignal = true
            workflows.append(.rerank)
            explicitChat = false
        default:
            switch typeHint {
            case "image":
                hasExplicitSignal = true
                workflows.append(.imageGeneration)
                if ModelCapabilityClassifier.looksLikeImageEdit(modelID: id) {
                    workflows.append(.imageEditing)
                }
                explicitChat = false
            case "video":
                hasExplicitSignal = true
                workflows.append(.videoGeneration)
                explicitChat = false
            case "audio":
                hasExplicitSignal = true
                if !ModelCapabilityClassifier.looksLikeASROnly(modelID: id) {
                    workflows.append(.speech)
                }
                explicitChat = false
            default:
                break
            }
        }

        if deferFallback && !hasExplicitSignal {
            return ProviderModelInfo(
                id: id,
                name: display?.isEmpty == false ? display : nil,
                contextLength: ctx,
                vision: vision,
                workflows: nil,
                videoInputs: nil,
                chat: nil
            )
        }

        if !hasExplicitSignal {
            let inferred = ModelCapabilityClassifier.inferFromID(id)
            workflows.append(contentsOf: inferred.workflows)
            videoInputs.append(contentsOf: inferred.videoInputs)
            explicitChat = inferred.chat
        }

        if workflows.contains(.imageGeneration) && ModelCapabilityClassifier.looksLikeImageEdit(modelID: id) {
            workflows.append(.imageEditing)
        }

        if vision == nil && explicitChat == true && ModelCapabilityClassifier.looksLikeVision(modelID: id) {
            vision = true
        }

        let orderedWF = ModelCapabilityClassifier.orderedWorkflows(workflows)
        let orderedVI: [VideoInputMode]?
        if orderedWF.contains(.videoGeneration) {
            if !videoInputs.isEmpty {
                orderedVI = ModelCapabilityClassifier.orderedVideoInputs(videoInputs)
            } else if deferFallback {
                orderedVI = nil
            } else {
                let inferredVI = ModelCapabilityClassifier.inferFromID(id).videoInputs
                orderedVI = inferredVI.isEmpty ? [.text, .image] : inferredVI
            }
        } else {
            orderedVI = nil
        }

        var chatFinal = explicitChat ?? orderedWF.isEmpty
        if preset == "anthropic" && orderedWF.isEmpty {
            chatFinal = true
            if vision == nil && ModelCapabilityClassifier.looksLikeVision(modelID: id) {
                vision = true
            }
        }

        return ProviderModelInfo(
            id: id,
            name: display?.isEmpty == false ? display : nil,
            contextLength: ctx,
            vision: vision,
            workflows: orderedWF,
            videoInputs: orderedVI,
            chat: chatFinal
        )
    }

    private static func mergeEntry(_ existing: ProviderModelInfo?, _ incoming: ProviderModelInfo) -> ProviderModelInfo {
        guard let existing else { return incoming }
        let name: String? = (existing.name != nil && existing.name != existing.id) ? existing.name : incoming.name
        let ctx: Int?
        switch (existing.contextLength, incoming.contextLength) {
        case let (a?, b?): ctx = max(a, b)
        case let (a?, nil): ctx = a
        case let (nil, b?): ctx = b
        case (nil, nil): ctx = nil
        }
        let vision: Bool? = (existing.vision == true || incoming.vision == true) ? true : (existing.vision ?? incoming.vision)

        let workflows: [ModelWorkflow]?
        if existing.workflows != nil || incoming.workflows != nil {
            workflows = ModelCapabilityClassifier.orderedWorkflows((existing.workflows ?? []) + (incoming.workflows ?? []))
        } else {
            workflows = nil
        }

        let videoInputs: [VideoInputMode]?
        if existing.videoInputs != nil || incoming.videoInputs != nil {
            videoInputs = ModelCapabilityClassifier.orderedVideoInputs((existing.videoInputs ?? []) + (incoming.videoInputs ?? []))
        } else {
            videoInputs = nil
        }

        let chat: Bool?
        if existing.chat == true || incoming.chat == true {
            chat = true
        } else if existing.chat == false || incoming.chat == false {
            chat = false
        } else {
            chat = nil
        }

        return ProviderModelInfo(
            id: existing.id,
            name: name,
            contextLength: ctx,
            vision: vision,
            workflows: workflows,
            videoInputs: videoInputs,
            chat: chat
        )
    }

    private static func finalizeMerged(_ model: ProviderModelInfo) -> ProviderModelInfo {
        let inferred = ModelCapabilityClassifier.inferFromID(model.id)
        var workflows: [ModelWorkflow]
        let videoInputs: [VideoInputMode]?
        let chat: Bool

        if model.workflows == nil && model.chat == nil {
            workflows = inferred.workflows
            videoInputs = inferred.videoInputs.isEmpty ? nil : inferred.videoInputs
            chat = inferred.chat
        } else {
            workflows = ModelCapabilityClassifier.orderedWorkflows(model.workflows ?? [])
            if workflows.contains(.imageGeneration)
                && ModelCapabilityClassifier.looksLikeImageEdit(modelID: model.id)
                && !workflows.contains(.imageEditing) {
                workflows = ModelCapabilityClassifier.orderedWorkflows(workflows + [.imageEditing])
            }
            if workflows.contains(.videoGeneration) {
                if let vi = model.videoInputs, !vi.isEmpty {
                    videoInputs = ModelCapabilityClassifier.orderedVideoInputs(vi)
                } else {
                    videoInputs = inferred.videoInputs.isEmpty ? [.text, .image] : inferred.videoInputs
                }
            } else {
                videoInputs = nil
            }
            chat = model.chat ?? (workflows.isEmpty && inferred.chat)
        }

        var vision = model.vision
        if vision == nil && chat && ModelCapabilityClassifier.looksLikeVision(modelID: model.id) {
            vision = true
        }

        return ProviderModelInfo(
            id: model.id,
            name: model.name,
            contextLength: model.contextLength,
            vision: vision,
            workflows: workflows,
            videoInputs: videoInputs,
            chat: chat
        )
    }

    public static func mergeDiscoveredModels(_ batches: [[ProviderModelInfo]]) -> [ProviderModelInfo] {
        var merged: [String: ProviderModelInfo] = [:]
        for batch in batches {
            for m in batch where !m.id.isEmpty {
                merged[m.id] = mergeEntry(merged[m.id], m)
            }
        }
        return merged.values
            .map(finalizeMerged)
            .sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
    }
}

/// Optional `models.dev` model capability & context catalogue (mirrors AI Station Alpha's Model Catalogue).
public enum ModelsDevCatalog {
    public struct Metadata: Codable, Equatable, Sendable {
        public var fetchedAt: Date
        public var modelCount: Int
        public var models: [String: Entry]
    }

    public struct Entry: Codable, Equatable, Sendable {
        public var name: String?
        public var contextLength: Int?
        public var vision: Bool
    }

    public static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Voice Station", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("models-dev-cache.json")
    }

    public static func loadCache() -> Metadata? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(Metadata.self, from: data)
    }

    public static func refresh(completion: @escaping (Result<Metadata, Error>) -> Void) {
        guard let url = URL(string: "https://models.dev/api.json") else { return }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: cfg)
        session.dataTask(with: url) { data, resp, err in
            defer { session.finishTasksAndInvalidate() }
            if let err {
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status), let data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                let err = ProviderClient.ClientError.http(status, "Could not read models.dev catalogue.")
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            var entries: [String: Entry] = [:]
            for (_, providerObj) in root {
                guard let pDict = providerObj as? [String: Any],
                      let models = pDict["models"] as? [String: Any] else { continue }
                for (modelID, mObj) in models {
                    guard let mDict = mObj as? [String: Any] else { continue }
                    let name = mDict["name"] as? String
                    let limit = mDict["limit"] as? [String: Any]
                    let ctx = limit?["context"] as? Int
                    let mods = mDict["modalities"] as? [String: Any]
                    let inputs = mods?["input"] as? [String] ?? []
                    let vision = inputs.contains("image") || (mDict["attachment"] as? Bool == true)
                    entries[modelID] = Entry(name: name, contextLength: ctx, vision: vision)
                }
            }
            let meta = Metadata(fetchedAt: Date(), modelCount: entries.count, models: entries)
            if let encoded = try? JSONEncoder().encode(meta) {
                try? encoded.write(to: cacheURL, options: .atomic)
            }
            DispatchQueue.main.async { completion(.success(meta)) }
        }.resume()
    }
}

/// Inspects and downloads GGUF or Apple Silicon MLX models from Hugging Face into the user's download folder.
public final class HuggingFaceClient: NSObject, ObservableObject, URLSessionDownloadDelegate {
    public struct RepoFile: Identifiable, Equatable, Sendable {
        public var id: String { path }
        public var path: String
        public var sizeBytes: UInt64
        public var quantization: String?
        public var isProjector: Bool
    }

    public struct RepoInspection: Equatable, Sendable {
        public var repoID: String
        public var format: LocalModelFormat
        public var ggufFiles: [RepoFile]
        public var projectors: [RepoFile]
        public var mlxFiles: [RepoFile]
        public var totalMLXBytes: UInt64
    }

    public struct DownloadProgress: Equatable, Sendable {
        public var repoID: String
        public var currentFile: String
        public var fileIndex: Int
        public var totalFiles: Int
        public var bytesWritten: UInt64
        public var totalBytes: UInt64
        public var fraction: Double {
            totalBytes > 0 ? min(1, Double(bytesWritten) / Double(totalBytes)) : 0
        }
    }

    @Published public private(set) var inspecting = false
    @Published public private(set) var inspection: RepoInspection?
    @Published public private(set) var inspectionError: String?
    @Published public private(set) var progress: DownloadProgress?
    @Published public private(set) var downloadError: String?

    private var activeSession: URLSession?
    private var activeTask: URLSessionDownloadTask?
    private var pendingQueue: [(url: URL, dest: URL, expectedBytes: UInt64, label: String)] = []
    private var completedBytes: UInt64 = 0
    private var grandTotalBytes: UInt64 = 0
    private var activeFileIndex = 0
    private var totalFileCount = 0
    private var activeRepoID = ""
    private var activeDest: URL?
    private var activeToken: String?
    private var onDownloadFinished: ((Bool) -> Void)?

    public static let hfTokenAccount = "HUGGINGFACE_TOKEN"

    /// Normalize `https://huggingface.co/org/repo` or `org/repo` into `org/repo`.
    public static func normalizeRepoID(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://huggingface.co/", "http://huggingface.co/", "huggingface.co/"] {
            if s.lowercased().hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
            }
        }
        let parts = s.split(separator: "/").map(String.init)
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return "\(parts[0])/\(parts[1])"
    }

    public func inspect(repoInput: String, token: String?) {
        guard let repoID = Self.normalizeRepoID(repoInput) else {
            inspection = nil
            inspectionError = "Enter a Hugging Face repo like mlx-community/Qwen2.5-VL-7B-Instruct-4bit or bartowski/Qwen2.5-7B-Instruct-GGUF."
            return
        }
        inspecting = true
        inspection = nil
        inspectionError = nil

        guard let url = URL(string: "https://huggingface.co/api/models/\(repoID)/tree/main?recursive=true") else {
            inspecting = false
            inspectionError = "Invalid repository name."
            return
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        var req = URLRequest(url: url)
        if let tok = token?.trimmingCharacters(in: .whitespacesAndNewlines), !tok.isEmpty {
            req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        }

        let session = URLSession(configuration: cfg)
        session.dataTask(with: req) { [weak self] data, resp, err in
            defer { session.finishTasksAndInvalidate() }
            if let err {
                DispatchQueue.main.async {
                    self?.inspecting = false
                    self?.inspectionError = err.localizedDescription
                }
                return
            }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status), let data,
                  let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                let msg = status == 401 || status == 403
                    ? "Access denied (HTTP \(status)). If this repo is gated, save your Hugging Face token below."
                    : "Could not inspect \(repoID) (HTTP \(status))."
                DispatchQueue.main.async {
                    self?.inspecting = false
                    self?.inspectionError = msg
                }
                return
            }

            var ggufs: [RepoFile] = []
            var projectors: [RepoFile] = []
            var mlxFiles: [RepoFile] = []
            var hasConfig = false
            var hasSafetensors = false

            for row in rows {
                guard (row["type"] as? String) == "file", let path = row["path"] as? String else { continue }
                let lfs = row["lfs"] as? [String: Any]
                let size = (lfs?["size"] as? UInt64) ?? UInt64((lfs?["size"] as? Int) ?? (row["size"] as? Int) ?? 0)
                let lower = path.lowercased()
                if lower.hasSuffix(".gguf") {
                    if LocalModelNaming.isProjectorFile(path) {
                        projectors.append(RepoFile(path: path, sizeBytes: size, quantization: LocalModelNaming.quantization(from: path), isProjector: true))
                    } else if !LocalModelNaming.isSecondarySplitPart(path) {
                        ggufs.append(RepoFile(path: path, sizeBytes: size, quantization: LocalModelNaming.quantization(from: path), isProjector: false))
                    }
                }
                if path == "config.json" { hasConfig = true }
                if lower.hasSuffix(".safetensors") { hasSafetensors = true }
                if !path.hasPrefix(".") && !lower.hasSuffix(".md") {
                    mlxFiles.append(RepoFile(path: path, sizeBytes: size, quantization: nil, isProjector: false))
                }
            }

            let result: RepoInspection?
            let errMsg: String?
            if !ggufs.isEmpty {
                result = RepoInspection(
                    repoID: repoID,
                    format: .gguf,
                    ggufFiles: ggufs.sorted { $0.sizeBytes < $1.sizeBytes },
                    projectors: projectors.sorted { $0.sizeBytes < $1.sizeBytes },
                    mlxFiles: [],
                    totalMLXBytes: 0
                )
                errMsg = nil
            } else if hasConfig && hasSafetensors {
                let total = mlxFiles.reduce(UInt64(0)) { $0 + $1.sizeBytes }
                result = RepoInspection(
                    repoID: repoID,
                    format: .mlx,
                    ggufFiles: [],
                    projectors: [],
                    mlxFiles: mlxFiles,
                    totalMLXBytes: total
                )
                errMsg = nil
            } else {
                result = nil
                errMsg = "No .gguf files or MLX safetensors model weights were found in \(repoID)."
            }

            DispatchQueue.main.async {
                self?.inspecting = false
                self?.inspection = result
                self?.inspectionError = errMsg
            }
        }.resume()
    }

    public func downloadGGUF(repoID: String, file: RepoFile, projector: RepoFile?,
                             toRoot: String, token: String?, onComplete: @escaping (Bool) -> Void) {
        let folderName = repoID.replacingOccurrences(of: "/", with: "--")
        let targetDir = URL(fileURLWithPath: toRoot).appendingPathComponent(folderName, isDirectory: true)
        var items: [(URL, URL, UInt64, String)] = []
        if let u = resolveURL(repoID: repoID, path: file.path) {
            items.append((u, targetDir.appendingPathComponent(URL(fileURLWithPath: file.path).lastPathComponent), file.sizeBytes, file.path))
        }
        if let proj = projector, let u = resolveURL(repoID: repoID, path: proj.path) {
            items.append((u, targetDir.appendingPathComponent(URL(fileURLWithPath: proj.path).lastPathComponent), proj.sizeBytes, proj.path))
        }
        startBatch(repoID: repoID, items: items, token: token, onComplete: onComplete)
    }

    public func downloadMLX(inspection: RepoInspection, toRoot: String, token: String?, onComplete: @escaping (Bool) -> Void) {
        let folderName = inspection.repoID.replacingOccurrences(of: "/", with: "--")
        let targetDir = URL(fileURLWithPath: toRoot).appendingPathComponent(folderName, isDirectory: true)
        var items: [(URL, URL, UInt64, String)] = []
        for f in inspection.mlxFiles {
            if let u = resolveURL(repoID: inspection.repoID, path: f.path) {
                items.append((u, targetDir.appendingPathComponent(f.path), f.sizeBytes, f.path))
            }
        }
        startBatch(repoID: inspection.repoID, items: items, token: token, onComplete: onComplete)
    }

    public func cancel() {
        activeTask?.cancel()
        activeTask = nil
        activeSession?.invalidateAndCancel()
        activeSession = nil
        pendingQueue.removeAll()
        DispatchQueue.main.async {
            self.progress = nil
            self.downloadError = "Download cancelled."
            self.onDownloadFinished?(false)
            self.onDownloadFinished = nil
        }
    }

    private func resolveURL(repoID: String, path: String) -> URL? {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        return URL(string: "https://huggingface.co/\(repoID)/resolve/main/\(encoded)")
    }

    private func startBatch(repoID: String, items: [(url: URL, dest: URL, expectedBytes: UInt64, label: String)],
                            token: String?, onComplete: @escaping (Bool) -> Void) {
        activeTask?.cancel()
        activeSession?.invalidateAndCancel()
        pendingQueue = items
        activeRepoID = repoID
        activeToken = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        completedBytes = 0
        grandTotalBytes = items.reduce(UInt64(0)) { $0 + $1.expectedBytes }
        activeFileIndex = 0
        totalFileCount = items.count
        onDownloadFinished = onComplete

        DispatchQueue.main.async {
            self.downloadError = nil
            self.progress = DownloadProgress(repoID: repoID, currentFile: items.first?.label ?? "",
                                             fileIndex: 1, totalFiles: max(1, items.count),
                                             bytesWritten: 0, totalBytes: self.grandTotalBytes)
        }

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        activeSession = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        startNextFile()
    }

    private func startNextFile() {
        guard !pendingQueue.isEmpty else {
            let cb = onDownloadFinished
            onDownloadFinished = nil
            activeSession?.finishTasksAndInvalidate()
            activeSession = nil
            DispatchQueue.main.async {
                self.progress = nil
                cb?(true)
            }
            return
        }
        let next = pendingQueue.removeFirst()
        activeFileIndex += 1
        activeDest = next.dest
        try? FileManager.default.createDirectory(at: next.dest.deletingLastPathComponent(), withIntermediateDirectories: true)

        var req = URLRequest(url: next.url)
        if let tok = activeToken, !tok.isEmpty {
            req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        }
        let idx = activeFileIndex
        let total = totalFileCount
        let writtenSoFar = completedBytes
        let grand = grandTotalBytes
        let repo = activeRepoID
        DispatchQueue.main.async {
            self.progress = DownloadProgress(repoID: repo, currentFile: next.label, fileIndex: idx,
                                             totalFiles: total, bytesWritten: writtenSoFar, totalBytes: grand)
        }
        let task = activeSession?.downloadTask(with: req)
        activeTask = task
        task?.resume()
    }

    // MARK: - URLSessionDownloadDelegate

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                           totalBytesExpectedToWrite: Int64) {
        let written = completedBytes + UInt64(max(0, totalBytesWritten))
        let total = max(grandTotalBytes, completedBytes + UInt64(max(0, totalBytesExpectedToWrite)))
        let repo = activeRepoID
        let idx = activeFileIndex
        let count = totalFileCount
        let file = activeDest?.lastPathComponent ?? ""
        DispatchQueue.main.async {
            self.progress = DownloadProgress(repoID: repo, currentFile: file, fileIndex: idx,
                                             totalFiles: count, bytesWritten: written, totalBytes: total)
        }
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didFinishDownloadingTo location: URL) {
        guard let dest = activeDest else { return }
        let fm = FileManager.default
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, !(200...299).contains(status) {
            failDownload("Hugging Face returned HTTP \(status) while downloading \(dest.lastPathComponent).")
            return
        }
        do {
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: location, to: dest)
            if let attrs = try? fm.attributesOfItem(atPath: dest.path), let sz = attrs[.size] as? UInt64 {
                completedBytes += sz
            }
            startNextFile()
        } catch {
            failDownload("Could not save \(dest.lastPathComponent): \(error.localizedDescription)")
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        failDownload(error.localizedDescription)
    }

    private func failDownload(_ message: String) {
        activeTask?.cancel()
        activeTask = nil
        activeSession?.invalidateAndCancel()
        activeSession = nil
        pendingQueue.removeAll()
        let cb = onDownloadFinished
        onDownloadFinished = nil
        DispatchQueue.main.async {
            self.progress = nil
            self.downloadError = message
            cb?(false)
        }
    }
}
