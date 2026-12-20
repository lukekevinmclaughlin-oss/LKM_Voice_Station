import AVFoundation
import Darwin
import Foundation

/// A bundled, network-free voice. The worker keeps the weights warm across
/// turns. Its stdin and stdout are private pipes, never a socket or a file.
public enum NaturalVoices {
    public static let options: [(id: String, name: String, speaker: Int)] = [
        ("kokoro.heart", "Heart", 3), ("kokoro.bella", "Bella", 2),
        ("kokoro.sky", "Sky", 10), ("kokoro.fenrir", "Fenrir", 14)
    ]

    static var root: URL? {
        guard let brain = Bundle.main.resourceURL?.appendingPathComponent("brain"),
              FileManager.default.isExecutableFile(atPath: brain.appendingPathComponent("python/bin/python3").path),
              ["voice_worker.py", "model.onnx", "voices.bin", "tokens.txt"].allSatisfy({
                  FileManager.default.isReadableFile(atPath: brain.appendingPathComponent("kokoro/" + $0).path)
              }) else { return nil }
        return brain
    }

    public static var available: Bool { root != nil }
    public static var defaultName: String {
        if available, speaker(nil, language: AVSpeechSynthesisVoice.currentLanguageCode()) != nil { return "Heart · Neural" }
        return SystemSpeech.preferredVoice?.name ?? "System"
    }

    static func speaker(_ choice: String?, language: String) -> Int? {
        if let choice, !choice.isEmpty { return options.first { $0.id == choice }?.speaker }
        return language.lowercased().split(separator: "-").first == "en" ? 3 : nil
    }

    static func phrases(_ text: String) -> [String] {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        var result: [String] = []
        while !rest.isEmpty {
            let prefix = rest.prefix(170)
            var cut = prefix.endIndex
            if let end = prefix.indices.first(where: { index in
                let after = rest.index(after: index)
                return ".!?".contains(rest[index]) && after < rest.endIndex && rest[after].isWhitespace
                    && rest.distance(from: rest.startIndex, to: index) >= 12
            }) {
                cut = rest.index(after: end)
            } else if rest.count > 72, let clause = prefix.prefix(98).indices.first(where: { index in
                let after = rest.index(after: index)
                return ",;:—".contains(rest[index]) && after < rest.endIndex && rest[after].isWhitespace
                    && rest.distance(from: rest.startIndex, to: index) >= 26
                    && rest.distance(from: after, to: rest.endIndex) >= 20
            }) {
                // Begin a long response at a natural pause. Never split a
                // decimal, time, URL or thousands separator mid-token.
                cut = rest.index(after: clause)
            } else if rest.count > 72, let join = prefix.prefix(90).indices.first(where: { index in
                guard rest[index] == " ", rest.distance(from: rest.startIndex, to: index) >= 30,
                      rest.distance(from: index, to: rest.endIndex) >= 30 else { return false }
                let tail = rest[index...]
                return tail.hasPrefix(" and the ") || tail.hasPrefix(" while the ") || tail.hasPrefix(" but the ")
            }) {
                // Start playing a long comparison while the next clause renders.
                cut = join
            } else if prefix.endIndex != rest.endIndex, let space = prefix.lastIndex(where: { $0.isWhitespace }) {
                cut = space
            }
            result.append(String(rest[..<cut]))
            rest = rest[cut...].drop(while: { $0.isWhitespace })
        }
        return result
    }
}

private final class VoiceWorker {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    init(root: URL) throws {
        process.executableURL = root.appendingPathComponent("python/bin/python3")
        process.arguments = ["-I", "-B", root.appendingPathComponent("kokoro/voice_worker.py").path]
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    func close() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    deinit { close() }

    // The serial queue calls this away from the mic and UI threads.
    func render(_ request: Data) -> Data? {
        func read(_ count: Int) -> Data? {
            var bytes = Data()
            while bytes.count < count {
                guard let part = try? output.fileHandleForReading.read(upToCount: count - bytes.count),
                      !part.isEmpty else { return nil }
                bytes.append(part)
            }
            return bytes
        }
        do { try input.fileHandleForWriting.write(contentsOf: request) } catch { return nil }
        guard let header = read(4) else { return nil }
        let count = header.reduce(0) { ($0 << 8) | Int($1) }
        guard (45...4_400_000).contains(count), let data = read(count), data.starts(with: "RIFF".utf8) else { return nil }
        return data
    }
}

/// A quick screen reading is provisional. Even identical digits from
/// another turn require a new render. A comparison is not a single value.
struct SpokenReading: Equatable {
    let task: String
    let value: String

    init?(_ value: String, task: String) {
        guard !task.isEmpty, value.utf8.count <= 20,
              value.range(of: #"\A-?[0-9]{1,12}(\.[0-9]{1,6})?\z"#, options: .regularExpression) != nil else { return nil }
        self.task = task
        self.value = value
    }

    private init(from: SpokenReading, to: SpokenReading) {
        task = from.task
        value = "The number changed from \(from.value) to \(to.value)."
    }

    /// The local reader can provide two ordered estimates while the model
    /// is still checking the images. Predict one exact sentence in memory.
    /// No audio is queued for playback until the model supplies that line.
    static func prediction(_ text: String, task: String) -> SpokenReading? {
        guard text.utf8.count <= 45 else { return nil }
        let parts = text.components(separatedBy: " → ")
        if parts.count == 1 { return SpokenReading(text, task: task) }
        guard parts.count == 2, let from = SpokenReading(parts[0], task: task),
              let to = SpokenReading(parts[1], task: task), from != to else { return nil }
        return SpokenReading(from: from, to: to)
    }

    func matches(_ text: String, task: String?) -> Bool {
        guard self.task == task else { return false }
        // Only a generated sentence can end in a period. Single readings
        // still require identical digits, signs and decimal punctuation.
        return value == text || (value.last == "." && value.dropLast() == text)
    }
}

/// Recent completed speech, private to one voice at one rate. Retain
/// only a few short lines in RAM. Exact UTF-8 keeps different punctuation,
/// numbers and names separate. Never use a preview to fetch playback.
struct RecentSpeech {
    private struct Entry {
        let text: String
        let audio: Data
        let expires: TimeInterval
    }
    private var entries: [Entry] = []

    mutating func save(_ text: String, audio: Data, now: TimeInterval) {
        guard !text.isEmpty, text.utf8.count <= 96, !audio.isEmpty, audio.count <= 192_000 else { return }
        entries.removeAll { $0.expires <= now || $0.text.utf8.elementsEqual(text.utf8) }
        entries.append(Entry(text: text, audio: audio, expires: now + 60))
        if entries.count > 6 { entries.removeFirst() }
    }

    func contains(_ text: String, now: TimeInterval) -> Bool {
        entries.contains { $0.expires > now && $0.text.utf8.elementsEqual(text.utf8) }
    }

    mutating func lookup(_ text: String, now: TimeInterval) -> Data? {
        entries.removeAll { $0.expires <= now }
        return entries.first { $0.text.utf8.elementsEqual(text.utf8) }?.audio
    }
}

/// All queue state and playback live on main. A stopped generation cannot
/// begin playback even if the worker has already sent the whole reply.
public final class NeuralSpeech: NSObject, LocalReplySpeaker, AVAudioPlayerDelegate {
    public let name = "kokoro"
    private let root: URL
    private let speaker: Int
    private let speed: Double
    private let fallback: SystemSpeech
    private var worker: VoiceWorker?
    private var idleRelease: DispatchWorkItem?
    private let idleSeconds: TimeInterval
    private let pressure = DispatchSource.makeMemoryPressureSource(
        eventMask: [.normal, .warning, .critical], queue: .main
    )
    private var constrained = false
#if DEBUG
    var workerPID: Int32? { worker?.process.processIdentifier }
#endif
    private var player: AVAudioPlayer?
    private struct Phrase {
        let text: String
        let last: Bool
        let didStart: (() -> Void)?
        var liveGeneration: Int?
    }
    private var recent = RecentSpeech()
    private var liveGeneration = 0
    private var playingLine: String?
    private var expiry: DispatchWorkItem?

    func clearRecentSpeech() {
        liveGeneration &+= 1
        playingLine = nil
        recent = RecentSpeech()
        expiry?.cancel()
        expiry = nil
    }

    private var work: [Phrase] = []
    private var buffered: Data?
    private var lastPhrase = false
    private var failedRender = false
    private var generation = 0
    private var pending: UUID?
    private var reading: SpokenReading?
    private var fallbackActive = false
    private let queue = DispatchQueue(label: "VoiceStation.neural", qos: .userInitiated)
    var isSpeaking: Bool { player != nil || fallback.isSpeaking }
    var isPreparing: Bool { !work.isEmpty }
#if DEBUG
    public var silentReplay = false
    public var playback: ((Bool) -> Void)?
    public var predictionMatched: (() -> Void)?
    public var fallbackUsed: (() -> Void)?
#endif

    init(root: URL, speaker: Int, rate: Double, fallback: SystemSpeech, idleSeconds: TimeInterval = 45) {
        self.idleSeconds = idleSeconds
        self.root = root
        self.speaker = speaker
        self.speed = 0.6 + min(1, max(0, rate)) * 0.8
        self.fallback = fallback
        super.init()
        pressure.setEventHandler { [weak self] in
            guard let self else { return }
            self.handleMemoryPressure(self.pressure.data)
        }
        pressure.activate()
    }

    deinit { pressure.cancel() }

    // Only the renderer needs the worker. Playback and queued WAVs are independent.
    func handleMemoryPressure(_ event: DispatchSource.MemoryPressureEvent) {
        constrained = !event.intersection([.warning, .critical]).isEmpty
        guard constrained else { return }
        recent = RecentSpeech()
        if pending == nil { closeWorker() }
    }

    /// Start loading while listening, only when spoken replies are enabled.
    func prepareForSpeech() {
        guard !constrained else { return }
        if worker == nil { worker = try? VoiceWorker(root: root) }
        scheduleIdleRelease()
    }

    private func scheduleIdleRelease() {
        idleRelease?.cancel()
        idleRelease = nil
        guard let worker, pending == nil else { return }
        if constrained { closeWorker(); return }
        let release = DispatchWorkItem { [weak self, weak worker] in
            guard let self, let worker, worker === self.worker, self.pending == nil else { return }
            // Rendered WAV data can outlive the process, including a pending
            // prediction. Never interrupt playback or invalidate a queued line.
            self.closeWorker()
        }
        idleRelease = release
        DispatchQueue.main.asyncAfter(deadline: .now() + idleSeconds, execute: release)
    }

    private func closeWorker() {
        idleRelease?.cancel()
        idleRelease = nil
        worker?.close()
        worker = nil
    }

    /// Called only at a session boundary or when speech is switched off.
    /// A normal interruption can reuse the warm worker on the next turn.
    func releaseSpeech() {
        stop()
        clearRecentSpeech()
        closeWorker()
    }

    public func speak(_ text: String) { speak(text, didStart: nil) }

    // Render one possible reply on the local worker while the model
    // verifies the screen. No Phrase exists until say supplies a final.
    func prepareReading(_ text: String, task: String) {
        guard !constrained, !isSpeaking, !isPreparing, !failedRender, !fallbackActive,
              reading == nil, let candidate = SpokenReading.prediction(text, task: task) else { return }
        // Avoid launching a large worker for a recent reading. Only the
        // verified final may fetch audio, and it rechecks the expiry.
        guard !recent.contains(candidate.value, now: ProcessInfo.processInfo.systemUptime) else { return }
        reading = candidate
        render(candidate.value)
    }

    func discardReading() {
        guard reading != nil else { return }
        reading = nil
        buffered = nil
        if pending != nil {
            pending = nil
            closeWorker()
        }
    }

    func speak(_ text: String, task: String? = nil, localLive: Bool = false, didStart: (() -> Void)?) {
        if reading?.matches(text, task: task) == true {
            reading = nil
#if DEBUG
            predictionMatched?()
#endif
            work.append(Phrase(text: text, last: true, didStart: didStart, liveGeneration: localLive ? liveGeneration : nil))
            playReady() // An in-flight render will call playReady on completion.
            return
        }
        discardReading()
        let phrases = NaturalVoices.phrases(text)
        guard !phrases.isEmpty else { return }
        if fallbackActive { fallback.speak(text); return }
        for (index, phrase) in phrases.enumerated() {
            work.append(Phrase(text: phrase, last: index == phrases.count - 1,
                               didStart: index == 0 ? didStart : nil,
                               liveGeneration: localLive && phrases.count == 1 ? liveGeneration : nil))
        }
        renderNext()
    }

    public func stop() {
        reading = nil
        generation &+= 1
        work.removeAll()
        buffered = nil
        failedRender = false
        if pending != nil { closeWorker() }
        pending = nil
        playingLine = nil
        player?.stop()
        player = nil
        fallback.stop()
        fallbackActive = false
    }

    private func renderNext() {
        guard pending == nil, buffered == nil, !failedRender, let text = work.first?.text else { return }
        if work.first?.liveGeneration == liveGeneration,
           let audio = recent.lookup(text, now: ProcessInfo.processInfo.systemUptime) {
            buffered = audio
            playReady()
            return
        }
        render(text)
    }

    private func render(_ text: String) {
        idleRelease?.cancel()
        idleRelease = nil
        if worker == nil { worker = try? VoiceWorker(root: root) }
        guard let worker, var request = try? JSONSerialization.data(withJSONObject: [
            "text": text, "speaker": speaker, "speed": speed
        ]) else { fail(); return }
        request.append(10)
        let token = UUID(), current = generation
        pending = token
        queue.async { [weak self, request] in
            let data = worker.render(request)
            DispatchQueue.main.async {
                guard let self, self.generation == current, self.pending == token else { return }
                self.pending = nil
                guard let data else { self.fail(); return }
                self.buffered = data
                self.scheduleIdleRelease()
                if self.reading == nil { self.playReady() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+30) { [weak self] in
            guard let self, self.pending == token else { return }
            self.fail()
        }
    }

    private func playReady() {
        guard player == nil, let data = buffered, let phrase = work.first else { return }
        buffered = nil
        guard let sound = try? AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue) else {
            fail()
            return
        }
#if DEBUG
        if silentReplay { sound.volume = 0 }
#endif
        sound.delegate = self
        player = sound
        guard sound.play() else { player = nil; fail(); return }
        playingLine = phrase.liveGeneration == liveGeneration ? phrase.text : nil
        lastPhrase = phrase.last
        work.removeFirst()
        phrase.didStart?()
#if DEBUG
        playback?(true)
#endif
        // At most one phrase ahead. Avoid a full synthesis pause between
        // sentences without queuing an entire long answer as audio.
        renderNext()
    }

    private func fail() {
        pending = nil
        closeWorker()
        if reading != nil { discardReading(); return }
        failedRender = true
        guard player == nil else { return }
        fallbackActive = true
#if DEBUG
        fallbackUsed?()
#endif
        for line in work { fallback.speak(line.text) }
        work.removeAll()
    }

    public func audioPlayerDecodeErrorDidOccur(_ sound: AVAudioPlayer, error: Error?) {
        guard player === sound else { return }
        player = nil
        playingLine = nil
        // Discard the failed audio. Replaying a partly spoken instruction
        // can sound like a second request.
        buffered = nil
        fail()
    }

    public func audioPlayerDidFinishPlaying(_ sound: AVAudioPlayer, successfully flag: Bool) {
        guard player === sound else { return }
        player = nil
        if flag, !constrained, let line = playingLine, let audio = sound.data {
            recent.save(line, audio: audio, now: ProcessInfo.processInfo.systemUptime)
            expiry?.cancel()
            let cleanup = DispatchWorkItem { [weak self] in self?.recent = RecentSpeech() }
            expiry = cleanup
            DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: cleanup)
        }
        playingLine = nil
#if DEBUG
        if lastPhrase { playback?(false) }
#endif
        if failedRender || !flag { buffered = nil; fail() } else { playReady() }
    }
}
