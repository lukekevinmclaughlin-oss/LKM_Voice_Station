import Darwin
import Foundation
import VoiceStationCore

/// Detected local inference runtimes on this Mac (reuses AI Station Alpha's installed runtimes or system binaries).
public struct RuntimeAvailability: Equatable, Sendable {
    public var llamaServerPath: String?
    public var llamaServerSource: String?
    public var mlxPythonPath: String?
    public var mlxSource: String?
    public var mlxHasVLM: Bool
    public var mlxHasLM: Bool

    public init(llamaServerPath: String? = nil, llamaServerSource: String? = nil,
                mlxPythonPath: String? = nil, mlxSource: String? = nil,
                mlxHasVLM: Bool = false, mlxHasLM: Bool = false) {
        self.llamaServerPath = llamaServerPath
        self.llamaServerSource = llamaServerSource
        self.mlxPythonPath = mlxPythonPath
        self.mlxSource = mlxSource
        self.mlxHasVLM = mlxHasVLM
        self.mlxHasLM = mlxHasLM
    }

    public var hasLlamaServer: Bool { llamaServerPath != nil }
    public var hasMLX: Bool { mlxPythonPath != nil && (mlxHasVLM || mlxHasLM) }
}

/// A currently loaded local model running on loopback (`127.0.0.1`).
public struct LoadedLocalModel: Equatable, Sendable {
    public var model: LocalModelEntry
    public var port: Int
    public var baseURL: String
    public var apiKey: String
    public var servedModelID: String
    public var contextLimit: Int
    public var startedAt: Date
    public var engineLabel: String

    public init(model: LocalModelEntry, port: Int, baseURL: String, apiKey: String,
                servedModelID: String, contextLimit: Int, startedAt: Date, engineLabel: String) {
        self.model = model
        self.port = port
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.servedModelID = servedModelID
        self.contextLimit = contextLimit
        self.startedAt = startedAt
        self.engineLabel = engineLabel
    }

    /// Brain launch spec & environment for the locally spawned server (always `127.0.0.1`).
    public var brainLaunch: (spec: String, env: [String: String]) {
        var env: [String: String] = [
            "VOICE_STATION_LOCAL_ENGINE_BASE_URL": baseURL,
        ]
        if !apiKey.isEmpty {
            env["LOCAL_ENGINE_API_KEY"] = apiKey
        }
        return ("local-engine:\(servedModelID)", env)
    }
}

/// Spawns and supervises local `llama-server` (`.gguf`) and Apple Silicon MLX (`mlx_vlm.server` / `mlx_lm server`)
/// inference servers on loopback (`127.0.0.1:<ephemeral_port>`), matching AI Station Alpha's runtime model.
public final class LocalEngineSupervisor: ObservableObject {
    public enum EngineState: Equatable {
        case idle
        case loading(model: LocalModelEntry, message: String)
        case running(LoadedLocalModel)
        case failed(model: LocalModelEntry?, message: String)
    }

    public enum EngineError: LocalizedError {
        case runtimeMissing(String)
        case noFreePort
        case cancelled
        case startFailed(String)

        public var errorDescription: String? {
            switch self {
            case .runtimeMissing(let msg), .startFailed(let msg): return msg
            case .noFreePort: return "Could not allocate a free loopback port for the local engine."
            case .cancelled: return "Model loading was cancelled."
            }
        }
    }

    @Published public private(set) var state: EngineState = .idle
    @Published public private(set) var runtimes: RuntimeAvailability = RuntimeAvailability()
    @Published public private(set) var recentLogs: [String] = []

    public var loaded: LoadedLocalModel? {
        if case .running(let info) = state { return info }
        return nil
    }

    private let queue = DispatchQueue(label: "com.lkm.voice-station.local-engine")
    private let logLock = NSLock()
    private var logBuffer: [String] = []
    private var process: Process?
    private var outPipe: Pipe?
    // Loading polls on the engine queue. Cancellation has to reach that loop
    // immediately, even while the queue is waiting for the server to start.
    private let generationLock = NSLock()
    private var generationCounter: UInt64 = 0
    private var loadGeneration: UInt64 { generationLock.withLock { generationCounter } }
    @discardableResult private func newGeneration() -> UInt64 {
        generationLock.withLock {
            generationCounter &+= 1
            return generationCounter
        }
    }
    private var idleTimer: DispatchWorkItem?
    private var liveActive = false
    private var currentTTLMinutes: Int = 30

    public init(autoDetect: Bool = true) {
        if autoDetect { refreshRuntimes() }
    }

    deinit {
        stopProcessSync()
    }

    // MARK: - Runtime Discovery

    /// Re-scan for `llama-server` and MLX Python runtimes (AI Station Alpha runtimes, Voice Station runtimes, Homebrew, PATH).
    public func refreshRuntimes(completion: ((RuntimeAvailability) -> Void)? = nil) {
        queue.async { [weak self] in
            let detected = Self.detectRuntimes()
            DispatchQueue.main.async {
                self?.runtimes = detected
                completion?(detected)
            }
        }
    }

    public static func detectRuntimes() -> RuntimeAvailability {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let env = ProcessInfo.processInfo.environment

        // 1. Discover llama-server
        let llamaRoots: [(path: String, label: String, depth: Int)] = [
            ("\(home)/Library/Application Support/Voice Station/runtimes", "Voice Station", 4),
            ("\(home)/Library/Application Support/AI Station Alpha/runtimes", "AI Station Alpha", 4),
            ("\(home)/Library/Application Support/ai-station-alpha/runtimes", "AI Station Alpha", 4),
            ("/Applications/AI Station Alpha.app/Contents/Resources/runtimes", "AI Station Alpha app", 4),
            ("\(home)/Applications/AI Station Alpha.app/Contents/Resources/runtimes", "AI Station Alpha app", 4),
        ]

        var llamaPath: String?
        var llamaSource: String?
        for root in llamaRoots {
            if let found = findExecutable(named: "llama-server", under: root.path, maxDepth: root.depth) {
                llamaPath = found
                llamaSource = root.label
                break
            }
        }
        if llamaPath == nil {
            let directCandidates: [(String, String)] = [
                ("/opt/homebrew/bin/llama-server", "Homebrew"),
                ("/usr/local/bin/llama-server", "Local bin"),
                ("\(home)/.local/bin/llama-server", "User bin"),
            ]
            for (candidate, label) in directCandidates where fm.isExecutableFile(atPath: candidate) {
                llamaPath = candidate
                llamaSource = label
                break
            }
        }
        if llamaPath == nil, let pathVar = env["PATH"] {
            for dir in pathVar.split(separator: ":") {
                let candidate = "\(dir)/llama-server"
                if fm.isExecutableFile(atPath: candidate) {
                    llamaPath = candidate
                    llamaSource = "PATH"
                    break
                }
            }
        }

        // 2. Discover MLX Python environment (fast site-packages inspection first)
        let mlxRoots: [(path: String, label: String)] = [
            ("\(home)/Library/Application Support/Voice Station/runtimes", "Voice Station"),
            ("\(home)/Library/Application Support/AI Station Alpha/runtimes", "AI Station Alpha"),
            ("\(home)/Library/Application Support/ai-station-alpha/runtimes", "AI Station Alpha"),
            ("/Applications/AI Station Alpha.app/Contents/Resources/runtimes", "AI Station Alpha app"),
            ("\(home)/Applications/AI Station Alpha.app/Contents/Resources/runtimes", "AI Station Alpha app"),
        ]

        var mlxPython: String?
        var mlxSource: String?
        var hasVLM = false
        var hasLM = false

        for root in mlxRoots {
            if let match = findMLXPython(under: root.path) {
                mlxPython = match.python
                mlxSource = root.label
                hasVLM = match.hasVLM
                hasLM = match.hasLM
                break
            }
        }

        // Fallback: check common venvs / Homebrew / PATH python3
        if mlxPython == nil {
            var pythonCandidates: [(String, String)] = [
                ("\(home)/.ai-station-alpha/venv/bin/python3", "AI Station Alpha"),
                ("/opt/homebrew/bin/python3", "Homebrew Python"),
                ("/usr/local/bin/python3", "System Python"),
            ]
            if let pathVar = env["PATH"] {
                for dir in pathVar.split(separator: ":") {
                    let p = "\(dir)/python3"
                    if !pythonCandidates.contains(where: { $0.0 == p }) {
                        pythonCandidates.append((p, "PATH Python"))
                    }
                }
            }
            for (py, label) in pythonCandidates where fm.isExecutableFile(atPath: py) {
                let probe = probeMLXModules(python: py)
                if probe.hasVLM || probe.hasLM {
                    mlxPython = py
                    mlxSource = label
                    hasVLM = probe.hasVLM
                    hasLM = probe.hasLM
                    break
                }
            }
        }

        return RuntimeAvailability(
            llamaServerPath: llamaPath,
            llamaServerSource: llamaSource,
            mlxPythonPath: mlxPython,
            mlxSource: mlxSource,
            mlxHasVLM: hasVLM,
            mlxHasLM: hasLM
        )
    }

    private static func findExecutable(named name: String, under root: String, maxDepth: Int) -> String? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else { return nil }
        guard let entries = try? fm.contentsOfDirectory(atPath: root) else { return nil }
        for entry in entries where entry == name {
            let full = "\(root)/\(entry)"
            if fm.isExecutableFile(atPath: full) { return full }
        }
        guard maxDepth > 0 else { return nil }
        for entry in entries where !entry.hasPrefix(".") {
            let full = "\(root)/\(entry)"
            var subDir: ObjCBool = false
            if fm.fileExists(atPath: full, isDirectory: &subDir), subDir.boolValue {
                if let found = findExecutable(named: name, under: full, maxDepth: maxDepth - 1) {
                    return found
                }
            }
        }
        return nil
    }

    private static func findMLXPython(under root: String) -> (python: String, hasVLM: Bool, hasLM: Bool)? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else { return nil }
        guard let entries = try? fm.contentsOfDirectory(atPath: root) else { return nil }

        // Check direct venv under `root` or subdirectories (e.g. `runtimes/mlx`, `runtimes/mlx-venv`, `runtimes/python-mlx`)
        let candidateDirs = [root] + entries.filter { !$0.hasPrefix(".") }.map { "\(root)/\($0)" }
        for dir in candidateDirs {
            let py3 = "\(dir)/bin/python3"
            let py = "\(dir)/bin/python"
            let exec = fm.isExecutableFile(atPath: py3) ? py3 : (fm.isExecutableFile(atPath: py) ? py : nil)
            guard let python = exec else { continue }
            let mods = inspectVenvSitePackages(venvDir: dir)
            if mods.hasVLM || mods.hasLM {
                return (python, mods.hasVLM, mods.hasLM)
            }
        }
        return nil
    }

    private static func inspectVenvSitePackages(venvDir: String) -> (hasVLM: Bool, hasLM: Bool) {
        let fm = FileManager.default
        let libDir = "\(venvDir)/lib"
        guard let pyDirs = try? fm.contentsOfDirectory(atPath: libDir) else { return (false, false) }
        for pyDir in pyDirs where pyDir.hasPrefix("python") {
            let sp = "\(libDir)/\(pyDir)/site-packages"
            let hasVLM = fm.fileExists(atPath: "\(sp)/mlx_vlm")
            let hasLM = fm.fileExists(atPath: "\(sp)/mlx_lm")
            if hasVLM || hasLM { return (hasVLM, hasLM) }
        }
        return (false, false)
    }

    /// Neither runtime probes nor inference need the user's provider
    /// credentials, proxy settings, shell hooks or inherited model options.
    static func runtimeEnvironment(_ source: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        let allowed: Set<String> = ["HOME", "PATH", "TMPDIR", "LANG", "LC_CTYPE", "LC_ALL", "USER",
                                    "HF_HOME", "HF_HUB_CACHE", "XDG_CACHE_HOME", "MLX_METAL_CACHE_DIR"]
        var environment = source.filter { allowed.contains($0.key) }
        environment["HF_HUB_OFFLINE"] = "1"
        environment["TRANSFORMERS_OFFLINE"] = "1"
        environment["HF_HUB_DISABLE_TELEMETRY"] = "1"
        return environment
    }

    /// Older llama.cpp releases reject unknown flags. Probe only the selected
    /// runtime on the engine queue, without the model path or server key.
    static func supportsIdleSleep(_ binary: String) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: binary)
        task.arguments = ["--help"]
        task.environment = runtimeEnvironment()
        task.standardInput = FileHandle.nullDevice
        let output = Pipe()
        task.standardOutput = output
        task.standardError = output
        do { try task.run() } catch { return false }
        let fd = output.fileHandleForReading.fileDescriptor
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        // Drain while running. The help text may exceed the pipe capacity.
        while bytes.count < 512 * 1024, ProcessInfo.processInfo.systemUptime < deadline {
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 100)
            if ready < 0 { break }
            if ready == 0 { continue }
            let count = read(fd, &buffer, buffer.count)
            guard count > 0 else { break }
            bytes.append(contentsOf: buffer.prefix(count))
        }
        if task.isRunning { task.terminate() }
        return String(decoding: bytes, as: UTF8.self).split(whereSeparator: { $0.isWhitespace })
            .contains("--sleep-idle-seconds")
    }

    private static func probeMLXModules(python: String) -> (hasVLM: Bool, hasLM: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.environment = runtimeEnvironment()
        p.arguments = ["-c", "import importlib.util as u; print(int(bool(u.find_spec('mlx_vlm'))), int(bool(u.find_spec('mlx_lm'))))"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (false, false) }
        let deadline = Date().addingTimeInterval(2.5)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); return (false, false) }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.split(separator: " ")
        guard parts.count == 2 else { return (false, false) }
        return (parts[0] == "1", parts[1] == "1")
    }

    // MARK: - Load / Unload

    /// Load `model` on an ephemeral loopback port. Unloads any currently loaded local model first.
    public func load(model: LocalModelEntry, settings: LocalRuntimeSettings,
                     completion: @escaping (Result<LoadedLocalModel, Error>) -> Void) {
        let gen = newGeneration()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.loadGeneration == gen else { return }
            self.state = .loading(model: model, message: "Starting \(model.format.engineLabel)…")
        }
        queue.async { [weak self] in
            guard let self, self.loadGeneration == gen else {
                DispatchQueue.main.async { completion(.failure(EngineError.cancelled)) }
                return
            }
            self.currentTTLMinutes = settings.ttlMinutes
            self.cancelIdleTimer()
            self.stopProcessSync()
            self.clearLogs()

            let avail = Self.detectRuntimes()
            DispatchQueue.main.async {
                self.runtimes = avail
            }

            let ctx = max(2048, settings.contextLimit)
            self.attemptStart(model: model, settings: settings, avail: avail, contextLimit: ctx,
                              allowOOMRetry: settings.autoRecoverOOM, generation: gen, completion: completion)
        }
    }

    /// Stop the running local inference engine, if any.
    public func unload() {
        let gen = newGeneration()
        queue.async { [weak self] in
            guard let self, self.loadGeneration == gen else { return }
            self.cancelIdleTimer()
            self.stopProcessSync()
            DispatchQueue.main.async {
                if self.loadGeneration == gen { self.state = .idle }
            }
        }
    }

    /// Stop synchronously (for `applicationWillTerminate`).
    public func stopSync() {
        newGeneration()
        queue.sync {
            cancelIdleTimer()
            stopProcessSync()
        }
    }

    /// Keep the endpoint available during Live. In low memory mode the
    /// server can still sleep between requests without losing its port.
    public func setLiveActive(_ on: Bool) {
        queue.async { [weak self] in
            guard let self, self.liveActive != on else { return }
            self.liveActive = on
            if on { self.cancelIdleTimer() }
            else if self.process?.isRunning == true { self.scheduleIdleTimer(minutes: self.currentTTLMinutes) }
        }
    }

    /// Reset the idle unload timer when the model is used.
    public func touchActivity() {
        queue.async { [weak self] in
            guard let self, self.process?.isRunning == true else { return }
            self.scheduleIdleTimer(minutes: self.currentTTLMinutes)
        }
    }

    // MARK: - Internal Supervision

    private func attemptStart(model: LocalModelEntry, settings: LocalRuntimeSettings, avail: RuntimeAvailability,
                              contextLimit: Int, allowOOMRetry: Bool, generation: UInt64,
                              completion: @escaping (Result<LoadedLocalModel, Error>) -> Void) {
        guard generation == loadGeneration else {
            DispatchQueue.main.async { completion(.failure(EngineError.cancelled)) }
            return
        }
        guard let port = Self.findFreeLoopbackPort() else {
            finishFailure(model: model, error: EngineError.noFreePort, generation: generation, completion: completion)
            return
        }

        let executable: String
        let args: [String]
        var env = Self.runtimeEnvironment()
        let token: String
        let engineLabel: String

        switch model.format {
        case .gguf:
            guard let bin = avail.llamaServerPath else {
                let err = EngineError.runtimeMissing(
                    "llama-server was not found. Install llama.cpp (brew install llama.cpp) or install a runtime in AI Station Alpha."
                )
                finishFailure(model: model, error: err, generation: generation, completion: completion)
                return
            }
            if model.path.lowercased().hasSuffix(".gguf"), !LocalModelScanner.completeGGUF(model) {
                finishFailure(model: model, error: EngineError.startFailed(
                    "A model file changed or is missing. Check all GGUF parts and the vision file, then rescan."
                ), generation: generation, completion: completion)
                return
            }
            executable = bin
            token = Self.randomToken()
            engineLabel = "llama.cpp"
            var a = [
                "--model", model.path,
                "--host", "127.0.0.1",
                "--port", String(port),
                "--ctx-size", String(contextLimit),
                "--parallel", "1",
                "--alias", model.displayName,
            ]
            env["LLAMA_API_KEY"] = token
            env["LLAMA_ARG_OFFLINE"] = "1"
            // Bound saved prompts between requests, leaving the active context,
            // model precision and single-slot prefix reuse intact. Older servers
            // that predate this optional cache ignore the environment variable.
            env["LLAMA_ARG_CACHE_RAM"] = "128"
            if settings.sleepWhenIdle {
                if Self.supportsIdleSleep(bin) {
                    a += ["--sleep-idle-seconds", "90"]
                    appendLogs("Idle sleep enabled after 90 seconds without model requests.")
                } else {
                    appendLogs("Idle sleep is unavailable on this runtime. Using the normal unload timer.")
                }
            }
            if model.displayName.lowercased().contains("qwen") {
                env["LLAMA_ARG_REASONING"] = "off"
            }
            if let mm = model.mmprojPath {
                guard FileManager.default.fileExists(atPath: mm) else {
                    finishFailure(model: model, error: EngineError.startFailed("The vision file is missing. Restore it and rescan."),
                                  generation: generation, completion: completion)
                    return
                }
                a += ["--mmproj", mm]
            }
            if settings.politeMode {
                let threads = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
                a += ["--threads", String(threads)]
            }
            args = a

        case .mlx:
            guard let py = avail.mlxPythonPath, avail.hasMLX else {
                let err = EngineError.runtimeMissing(
                    "No Apple Silicon MLX runtime was found. Install MLX in AI Station Alpha (Models & folders → Runtimes) or install mlx-vlm / mlx-lm."
                )
                finishFailure(model: model, error: err, generation: generation, completion: completion)
                return
            }
            guard !model.isVision || avail.mlxHasVLM else {
                finishFailure(model: model, error: EngineError.runtimeMissing("This vision model needs mlx-vlm."),
                              generation: generation, completion: completion)
                return
            }
            executable = py
            token = ""
            let useVLM = (model.isVision && avail.mlxHasVLM) || (!avail.mlxHasLM && avail.mlxHasVLM)
            if useVLM {
                engineLabel = "MLX VLM"
                args = [
                    "-m", "mlx_vlm.server",
                    "--model", model.path,
                    "--host", "127.0.0.1",
                    "--port", String(port),
                    "--max-tokens", "32768",
                ]
                env["APC_ENABLED"] = "1"
                env["APC_DISK_ENABLED"] = "0"
                env["APC_CHECKPOINT_ENTRIES"] = "8"
            } else {
                engineLabel = "MLX LM"
                args = [
                    "-m", "mlx_lm", "server",
                    "--model", model.path,
                    "--host", "127.0.0.1",
                    "--port", String(port),
                    "--max-tokens", "32768",
                ]
            }
            env["PYTHONUNBUFFERED"] = "1"
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        p.environment = env
        p.currentDirectoryURL = URL(fileURLWithPath: executable).deletingLastPathComponent()
        p.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            self?.appendLogs(String(decoding: data, as: UTF8.self))
        }

        appendLogs("Launching \(engineLabel): \(URL(fileURLWithPath: executable).lastPathComponent) on 127.0.0.1:\(port)")
        do {
            try p.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            let err = EngineError.startFailed("Could not launch \(engineLabel): \(error.localizedDescription)")
            finishFailure(model: model, error: err, generation: generation, completion: completion)
            return
        }

        process = p
        outPipe = pipe

        let baseURL = "http://127.0.0.1:\(port)/v1"
        let deadline = Date().addingTimeInterval(120)
        var servedID: String?

        while Date() < deadline {
            guard generation == loadGeneration else {
                stopProcessSync()
                DispatchQueue.main.async { completion(.failure(EngineError.cancelled)) }
                return
            }
            if !p.isRunning { break }
            if let id = Self.probeReady(port: port, format: model.format, apiKey: token, fallbackID: model.servedModelID) {
                servedID = id
                break
            }
            Thread.sleep(forTimeInterval: 0.35)
        }

        guard generation == loadGeneration else {
            stopProcessSync()
            DispatchQueue.main.async { completion(.failure(EngineError.cancelled)) }
            return
        }

        if let servedID, p.isRunning {
            let loaded = LoadedLocalModel(
                model: model,
                port: port,
                baseURL: baseURL,
                apiKey: token,
                servedModelID: servedID,
                contextLimit: contextLimit,
                startedAt: Date(),
                engineLabel: engineLabel
            )
            p.terminationHandler = { [weak self] proc in
                guard let self else { return }
                self.queue.async {
                    guard self.loadGeneration == generation, self.process === proc else { return }
                    let tail = self.lastLogLine() ?? "The local model server exited unexpectedly (code \(proc.terminationStatus))."
                    self.stopProcessSync()
                    DispatchQueue.main.async {
                        if self.loadGeneration == generation { self.state = .failed(model: model, message: tail) }
                    }
                }
            }
            scheduleIdleTimer(minutes: settings.ttlMinutes)
            DispatchQueue.main.async {
                guard self.loadGeneration == generation else { completion(.failure(EngineError.cancelled)); return }
                self.state = .running(loaded)
                completion(.success(loaded))
            }
            return
        }

        // Failed to become ready — check for OOM recovery
        let combinedLogs = allLogsText()
        let lastLine = lastLogLine() ?? "The local model server stopped before it became ready."
        stopProcessSync()

        if allowOOMRetry && model.format == .gguf && contextLimit > 4096 && Self.looksLikeOOM(combinedLogs) {
            let smallerCtx = max(4096, contextLimit / 2)
            appendLogs("Detected memory pressure — retrying with \(smallerCtx) token context…")
            DispatchQueue.main.async {
                guard self.loadGeneration == generation else { return }
                self.state = .loading(model: model, message: "Memory pressure — retrying with \(smallerCtx) context…")
            }
            attemptStart(model: model, settings: settings, avail: avail, contextLimit: smallerCtx,
                         allowOOMRetry: false, generation: generation, completion: completion)
            return
        }

        finishFailure(model: model, error: EngineError.startFailed(lastLine), generation: generation, completion: completion)
    }

    private func finishFailure(model: LocalModelEntry, error: Error, generation: UInt64,
                               completion: @escaping (Result<LoadedLocalModel, Error>) -> Void) {
        DispatchQueue.main.async {
            guard self.loadGeneration == generation else { completion(.failure(EngineError.cancelled)); return }
            self.state = .failed(model: model, message: error.localizedDescription)
            completion(.failure(error))
        }
    }

    private func stopProcessSync() {
        outPipe?.fileHandleForReading.readabilityHandler = nil
        try? outPipe?.fileHandleForReading.close()
        outPipe = nil
        guard let p = process else { return }
        process = nil
        if p.isRunning {
            p.terminate()
            let deadline = Date().addingTimeInterval(2.5)
            while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }

    private func scheduleIdleTimer(minutes: Int) {
        cancelIdleTimer()
        guard !liveActive, minutes > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.appendLogs("Idle timeout (\(minutes) min) reached — unloading local model to free memory.")
            self.stopProcessSync()
            DispatchQueue.main.async {
                self.state = .idle
            }
        }
        idleTimer = work
        queue.asyncAfter(deadline: .now() + Double(minutes) * 60.0, execute: work)
    }

    private func cancelIdleTimer() {
        idleTimer?.cancel()
        idleTimer = nil
    }

    // MARK: - Probes & Helpers

    private static func probeReady(port: Int, format: LocalModelFormat, apiKey: String, fallbackID: String) -> String? {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 1.2
        cfg.timeoutIntervalForResource = 1.2
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        // llama-server exposes /health returning 200 when model weights finish loading (503 while loading)
        if format == .gguf, let healthURL = URL(string: "http://127.0.0.1:\(port)/health") {
            let (status, _) = syncGet(url: healthURL, apiKey: apiKey, session: session)
            guard status == 200 else { return nil }
        }

        guard let modelsURL = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return nil }
        let (status, data) = syncGet(url: modelsURL, apiKey: apiKey, session: session)
        if status == 200 {
            if let data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rows = obj["data"] as? [[String: Any]],
               let first = rows.first?["id"] as? String, !first.isEmpty {
                return first
            }
            return fallbackID
        }
        // mlx_vlm.server may expose /health or /models without /v1/models on some versions
        if format == .mlx, let healthURL = URL(string: "http://127.0.0.1:\(port)/health") {
            let (hs, _) = syncGet(url: healthURL, apiKey: apiKey, session: session)
            if hs == 200 { return fallbackID }
        }
        return nil
    }

    private static func syncGet(url: URL, apiKey: String, session: URLSession) -> (Int, Data?) {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        let sem = DispatchSemaphore(value: 0)
        var statusCode = 0
        var body: Data?
        let task = session.dataTask(with: req) { data, resp, _ in
            statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
            body = data
            sem.signal()
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 1.5)
        return (statusCode, body)
    }

    public static func findFreeLoopbackPort() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else { return nil }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard nameRes == 0 else { return nil }
        return Int(UInt16(bigEndian: bound.sin_port))
    }

    private static func randomToken() -> String {
        var rng = SystemRandomNumberGenerator()
        return (0..<24).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &rng)) }.joined()
    }

    private static func looksLikeOOM(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("out of memory") || lower.contains("failed to allocate")
            || lower.contains("ggml_metal") && lower.contains("alloc")
            || lower.contains("not enough memory") || lower.contains("kiogpucommandbuffercallbackerroroutofmemory")
    }

    private func clearLogs() {
        logLock.lock()
        logBuffer.removeAll()
        logLock.unlock()
        DispatchQueue.main.async { self.recentLogs = [] }
    }

    private func appendLogs(_ chunk: String) {
        let lines = chunk.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        logLock.lock()
        logBuffer.append(contentsOf: lines)
        if logBuffer.count > 120 { logBuffer = Array(logBuffer.suffix(120)) }
        let snapshot = logBuffer
        logLock.unlock()
        DispatchQueue.main.async { self.recentLogs = snapshot }
    }

    private func lastLogLine() -> String? {
        logLock.lock()
        defer { logLock.unlock() }
        return logBuffer.reversed().first { !$0.isEmpty }
    }

    private func allLogsText() -> String {
        logLock.lock()
        defer { logLock.unlock() }
        return logBuffer.joined(separator: "\n")
    }
}
