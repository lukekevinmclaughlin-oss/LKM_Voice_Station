import AVFoundation
import Foundation
import Speech

/// Push to talk's last speech path: Apple's speech recognizer, on this Mac
/// only. The brain tries the configured speech-to-text, then a speech model
/// downloaded on this computer. When neither can transcribe (no key, voice
/// kept local, model not ready, the service failed), its `audio` error carries
/// `speech_fallback`, and the app transcribes its own copy of the recording
/// here. `requiresOnDeviceRecognition` is always set, and a language macOS
/// cannot recognize on device is never sent to Apple's servers instead: the
/// original error stands.
public protocol OnDeviceRecognizer: AnyObject {
    /// macOS can recognize `locale` on this Mac without the network.
    func supportsOnDevice(_ locale: Locale) -> Bool
    /// Speech Recognition is allowed (asks macOS once when undecided).
    func authorize() async -> Bool
    /// 24 kHz mono PCM16 (what push to talk records) to text, on device.
    func transcribe(_ pcm: Data, locale: Locale) async throws -> String
}

public enum SpeechFallback {
    /// What push to talk does after the brain's own speech paths failed.
    public enum Choice: Equatable {
        case appleOnDevice
        /// Nothing on this Mac can transcribe it: show the brain's message,
        /// which names what to set up.
        case setUp
    }

    /// The paths in the order they are tried. The first two run in the brain.
    public enum Path: String, CaseIterable {
        case configured, downloadedLocal, appleOnDevice, setUp
    }

    public static let order: [Path] = [.configured, .downloadedLocal, .appleOnDevice, .setUp]

    /// Said once per session the first time Apple's speech is used.
    public static let notice = "Using Apple's on-device speech until your speech setting works (Settings > Voice)."

    /// The most audio kept for the fallback: the brain's own cap (120 s at
    /// 24 kHz PCM16).
    public static let maxBytes = 120 * 24_000 * 2

    public static func choose(brainAsked: Bool, recognizer: OnDeviceRecognizer?, locale: Locale,
                              hasAudio: Bool) async -> Choice {
        guard brainAsked, hasAudio, let r = recognizer, r.supportsOnDevice(locale) else { return .setUp }
        return await r.authorize() ? .appleOnDevice : .setUp
    }

    /// The language to recognize: the one set in Settings > Voice, else the
    /// Mac's own.
    public static func locale(voiceLanguage: String) -> Locale {
        voiceLanguage.isEmpty ? Locale.current : Locale(identifier: voiceLanguage)
    }
}

public enum OnDeviceSpeechError: Error, Equatable {
    case notOnDevice
    case noAudio
    case nothingHeard
    case recognitionTimedOut
}

/// The real recognizer. Tests use a fake: nothing here touches the microphone,
/// and recognition only runs on audio push to talk already recorded.
public final class AppleOnDeviceSpeech: OnDeviceRecognizer {
    public init() {}

    public func supportsOnDevice(_ locale: Locale) -> Bool {
        SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
    }

    public func authorize() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }

    /// Never a server request: on device, final result only.
    public static func request() -> SFSpeechAudioBufferRecognitionRequest {
        request(locale: .current)
    }

    static func request(locale: Locale) -> SFSpeechAudioBufferRecognitionRequest {
        let r = SFSpeechAudioBufferRecognitionRequest()
        // General interface vocabulary only. Never feed screen content,
        // personal names, command phrases or the expected answer to Speech.
        if locale.language.languageCode?.identifier == "en" {
            r.contextualStrings = [
                "menu bar", "sidebar", "toolbar", "text field", "checkbox",
                "tab", "window", "Dock", "Finder", "screen", "screenshot",
                "trackpad", "keyboard shortcut", "Command key", "scroll bar",
                "dialog", "button", "Voice Station", "current screen",
                "previous screen", "screen changes", "previous window"
            ]
        }
        r.taskHint = .dictation
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = false
        return r
    }

    /// Push to talk's PCM16 as a buffer the recognizer takes.
    public static func buffer(_ pcm: Data) -> AVAudioPCMBuffer? {
        let frames = pcm.count / 2
        guard frames > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true),
              let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let dst = b.int16ChannelData?[0] else { return nil }
        b.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            for i in 0..<frames { dst[i] = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)) }
        }
        return b
    }

    /// Fixed gain for quiet microphones with a smooth knee. Keep this
    /// downstream of endpoint detection so it never amplifies a trigger.
    /// The same curve is used for chunks and a full recording retry.
    static func recognitionBuffer(_ pcm: Data) -> AVAudioPCMBuffer? {
        guard let audio = buffer(pcm), let samples = audio.int16ChannelData?[0] else { return nil }
        for index in 0..<Int(audio.frameLength) {
            let input = Int(samples[index])
            samples[index] = Int16(clamping: input * 4 * 32768 / (32768 + 3 * abs(input)))
        }
        return audio
    }

    public func transcribe(_ pcm: Data, locale: Locale) async throws -> String {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw OnDeviceSpeechError.notOnDevice
        }
        guard let buffer = Self.recognitionBuffer(pcm) else { throw OnDeviceSpeechError.noAudio }
        let request = Self.request(locale: locale)
        request.append(buffer)
        request.endAudio()
        let operation = RecognitionOperation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard operation.begin(continuation) else { return }
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let error {
                        operation.finish(.failure(error))
                    } else if let result, result.isFinal {
                        let text = result.bestTranscription.formattedString
                        operation.finish(text.isEmpty ? .failure(OnDeviceSpeechError.nothingHeard) : .success(text))
                    }
                }
                operation.attach(task)
                // Cancellation, Speech and this deadline all compete for
                // the same one-shot continuation. A hung local service
                // cannot keep a stale command alive indefinitely.
                let seconds = min(45.0, max(8.0, Double(buffer.frameLength) / 24000 + 5))
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds) { [weak operation] in
                    operation?.finish(.failure(OnDeviceSpeechError.recognitionTimedOut), cancel: true)
                }
            }
        } onCancel: {
            operation.finish(.failure(CancellationError()), cancel: true)
        }
    }
}

/// Cancellation can race with authorization, task creation and the final
/// callback. Release the task and resume exactly once outside the lock.
private final class RecognitionOperation: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var task: SFSpeechRecognitionTask?
    private var continuation: CheckedContinuation<String, Error>?

    func begin(_ c: CheckedContinuation<String, Error>) -> Bool {
        lock.lock()
        if done {
            lock.unlock()
            c.resume(throwing: CancellationError())
            return false
        }
        continuation = c
        lock.unlock()
        return true
    }

    func attach(_ t: SFSpeechRecognitionTask) {
        lock.lock()
        let ended = done
        if !ended { task = t }
        lock.unlock()
        if ended { t.cancel() }
    }

    func finish(_ result: Result<String, Error>, cancel: Bool = false) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        let current = task
        let c = continuation
        task = nil
        continuation = nil
        lock.unlock()
        if cancel { current?.cancel() }
        c?.resume(with: result)
    }
}

/// Streaming is optional. A recognizer that only accepts complete utterances
/// continues to use the buffered on-device path.
protocol LocalSpeechStream: AnyObject {
    func append(_ pcm: Data)
    func finish()
    func cancel()
}

enum LocalSpeechResult {
    case partial(String)
    case final(String)
    case failed
}

protocol StreamingOnDeviceRecognizer: OnDeviceRecognizer {
    func stream(locale: Locale, report: @escaping (LocalSpeechResult) -> Void) -> LocalSpeechStream?
}

extension AppleOnDeviceSpeech: StreamingOnDeviceRecognizer {
    static func streamingRequest(locale: Locale = .current) -> SFSpeechAudioBufferRecognitionRequest {
        let request = Self.request(locale: locale)
        request.shouldReportPartialResults = true
        return request
    }

    func stream(locale: Locale, report: @escaping (LocalSpeechResult) -> Void) -> LocalSpeechStream? {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else { return nil }
        return AppleUtteranceStream(recognizer, report: report)
    }
}

/// One Speech task per utterance. This never opens an audio device. Speech
/// receives only the PCM that the user has already elected to capture.
private final class AppleUtteranceStream: LocalSpeechStream {
    private let recognizer: SFSpeechRecognizer
    private let request: SFSpeechAudioBufferRecognitionRequest
    private var task: SFSpeechRecognitionTask?
    private var ended = false

    init(_ recognizer: SFSpeechRecognizer, report: @escaping (LocalSpeechResult) -> Void) {
        self.recognizer = recognizer
        request = AppleOnDeviceSpeech.streamingRequest(locale: recognizer.locale)
        task = recognizer.recognitionTask(with: request) { result, error in
            let update: LocalSpeechResult
            if let result {
                let text = result.bestTranscription.formattedString
                update = result.isFinal ? .final(text) : .partial(text)
            } else if error != nil { update = .failed }
            else { return }
            DispatchQueue.main.async { report(update) }
        }
    }

    func append(_ pcm: Data) {
        if !ended, let buffer = AppleOnDeviceSpeech.recognitionBuffer(pcm) { request.append(buffer) }
    }

    func finish() {
        guard !ended else { return }
        ended = true
        request.endAudio()
    }

    func cancel() {
        ended = true
        task?.cancel()
        task = nil
    }

    deinit { cancel() }
}
