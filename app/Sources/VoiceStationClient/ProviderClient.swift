import Foundation
import VoiceStationCore

/// Live model discovery for any saved API or local server connection.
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

    /// Do not forward custom headers or credentials to a second URL.
    private final class DirectRequest: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// Query `/models` on `connection` (OpenAI-compat, Anthropic, or Gemini Native) and return discovered models.
    public static func fetchModels(connection: ProviderConnection, apiKey: String?,
                                   completion: @escaping (Result<[ProviderModelInfo], Error>) -> Void) {
        let base = connection.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard ProviderValidation.validateBaseURL(base) == nil else {
            DispatchQueue.main.async { completion(.failure(ClientError.invalidURL)) }
            return
        }

        let endpointString: String
        switch connection.effectiveKind {
        case .anthropic, .openaiCompat, .openaiResponses:
            endpointString = base.hasSuffix("/models") ? base : "\(base)/models"
        case .gemini:
            endpointString = base.hasSuffix("/models") ? base : "\(base)/models?pageSize=200"
        }

        guard let url = URL(string: endpointString) else {
            DispatchQueue.main.async { completion(.failure(ClientError.invalidURL)) }
            return
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = TimeInterval(connection.timeoutSeconds ?? 15)
        cfg.timeoutIntervalForResource = TimeInterval(connection.timeoutSeconds ?? 20)
        if connection.isLoopback { cfg.connectionProxyDictionary = [:] }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        // Custom headers (blocked secret headers never applied here)
        for (k, v) in connection.headers where !ProviderValidation.blockedHeaderNames.contains(k.lowercased()) {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let cleanKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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

        cfg.httpShouldSetCookies = false
        cfg.urlCredentialStorage = nil
        let session = URLSession(configuration: cfg, delegate: DirectRequest(), delegateQueue: nil)
        session.dataTask(with: req) { data, resp, err in
            defer { session.finishTasksAndInvalidate() }
            if let err {
                let scrubbed = BrainLaunch.redact(err.localizedDescription, secrets: cleanKey.isEmpty ? [] : [cleanKey])
                DispatchQueue.main.async { completion(.failure(ClientError.decodingFailed(scrubbed))) }
                return
            }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (300...399).contains(status) {
                DispatchQueue.main.async {
                    completion(.failure(ClientError.http(status, "Use the final API base URL. Model listing cannot follow redirects.")))
                }
                return
            }
            guard (200...299).contains(status), let data else {
                let rawBody = data.map { String(decoding: $0.prefix(300), as: UTF8.self) } ?? ""
                let scrubbed = BrainLaunch.redact(rawBody.trimmingCharacters(in: .whitespacesAndNewlines),
                                                  secrets: cleanKey.isEmpty ? [] : [cleanKey])
                DispatchQueue.main.async { completion(.failure(ClientError.http(status, scrubbed))) }
                return
            }
            let parsed = parseModelsResponse(data: data, kind: connection.effectiveKind)
            DispatchQueue.main.async { completion(.success(parsed)) }
        }.resume()
    }

    public static func parseModelsResponse(data: Data, kind: ProviderKind) -> [ProviderModelInfo] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var out: [ProviderModelInfo] = []

        if kind == .gemini, let models = obj["models"] as? [[String: Any]] {
            for row in models {
                guard let rawName = row["name"] as? String else { continue }
                let id = rawName.hasPrefix("models/") ? String(rawName.dropFirst(7)) : rawName
                if let methods = row["supportedGenerationMethods"] as? [String],
                   !methods.contains("generateContent") { continue }
                let display = row["displayName"] as? String
                let ctx = row["inputTokenLimit"] as? Int
                out.append(ProviderModelInfo(id: id, name: display, contextLength: ctx, vision: true))
            }
        } else if let rows = (obj["data"] as? [[String: Any]]) ?? (obj["models"] as? [[String: Any]]) {
            for row in rows {
                guard let id = (row["id"] as? String) ?? (row["name"] as? String), !id.isEmpty else { continue }
                let display = (row["display_name"] as? String) ?? (row["name"] as? String)
                let ctx = (row["context_length"] as? Int) ?? (row["max_context_length"] as? Int)
                var vision: Bool? = nil
                if let arch = row["architecture"] as? [String: Any],
                   let inputs = arch["input_modalities"] as? [String] {
                    vision = inputs.contains("image")
                }
                out.append(ProviderModelInfo(id: id, name: display, contextLength: ctx, vision: vision))
            }
        }
        return out.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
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
