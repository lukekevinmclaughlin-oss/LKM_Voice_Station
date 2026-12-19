import CoreAudio
import Foundation
import VoiceStationCore

/// Both routes use the already selected screen planner. Only the second
/// sends audio to the app's local Python process.
public enum LocalLive: String {
    case device = "local-live:device"
    case planner = "local-live:planner"
}

/// Endpoint detection for Apple's on-device recognizer. MicStreamer supplies
/// 24 kHz mono PCM16, normally 40 ms per callback. Keep a little sound before
/// the first syllable. Discard overlong speech until the next pause instead
/// of splitting a spoken instruction into two independent commands.
struct LocalUtterance {
    private var buffer = Data()
    private var noise = -62.0
    // Estimate a sustained voice peak and the level before it. Some Mac
    // inputs sit ABOVE -45 dBFS at idle, so the usual start threshold alone
    // would leave a recognized phrase waiting forever for a pause.
    private var previousEnergy = -100.0
    private var voicePeak = -100.0
    private var onsetLevels: [Double] = []
    private var startupLevels: [Double] = []
    private var calibrated = false
    private var roomLevel = -100.0
    private var voiced = 0
    private var onsetGap = 0
    private let allowSoftSpeech: Bool
    private var quiet = 0
    private var transientBytes = 0
    private var quietTail = 0
    private var quietLead = 0
    private var softTail = 0
    private(set) var recording = false
    var leadIn: Data { buffer }
    var exceededLimit: Bool { overflow }
    private var overflow = false
    private let pause: Int
    private static let ms = 48

    init(fast: Bool, allowSoftSpeech: Bool = false) {
        self.allowSoftSpeech = allowSoftSpeech
        pause = (fast ? 320 : 520) * Self.ms
    }

    enum Result: Equatable { case waiting, speech(Data), tooLong }

    mutating func append(_ chunk: Data) -> Result {
        guard !chunk.isEmpty, chunk.count.isMultiple(of: 2) else { return .waiting }
        let energy = chunk.withUnsafeBytes { bytes in
            var sum = 0.0
            for i in stride(from: 0, to: bytes.count, by: 2) {
                let v = Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: Int16.self))) / 32768
                sum += v * v
            }
            return 10 * log10(max(1e-10, sum / Double(bytes.count / 2)))
        }
        // An open microphone keeps its noise estimate across replies. A
        // quiet next speaker can sit only 5–10 dB above that floor. Do not
        // relax the independent headphone interruption detector.
        if allowSoftSpeech && !calibrated {
            // An immediately loud but fluctuating background can start a
            // recording that never ends. Estimate it from the first 400 ms
            // only when the lower and upper quartiles agree. Retain the
            // lead-in so a real first syllable is still present.
            startupLevels.append(energy)
            if startupLevels.count == 10 {
                calibrated = true
                let ordered = startupLevels.sorted()
                if ordered[2] > -47, ordered[7] < -28, ordered[7] - ordered[2] < 4.5,
                   ordered[9] - ordered[2] < 8 {
                    noise = ordered[4]
                }
                startupLevels.removeAll()
            }
        }
        // Open on a softer contrast in a noisy room. Once open, allow a
        // marginal fan noise spike to count as background during a pause.
        let margin = noise > -51 ? (recording ? 4.5 : 3.0) : 5.5
        let threshold = allowSoftSpeech ? max(-50, noise + margin) : max(-45, noise + 11)
        if !recording && voiced == 0 {
            roomLevel = -100
            onsetLevels.removeAll(keepingCapacity: true)
            voicePeak = -100
            previousEnergy = -100
        }
        // A noisy room can trigger the detector before speech starts. Use
        // the lower half of the first few buffers to avoid learning either
        // a single click or the muted first buffer as the room level.
        if onsetLevels.count < 7 {
            onsetLevels.append(energy)
            if onsetLevels.count == 7 {
                let ordered = onsetLevels.sorted()
                let baseline = ordered[2]
                if baseline < -30 || (allowSoftSpeech && baseline < -17 && ordered[4] - ordered[1] < 3) {
                    roomLevel = baseline
                }
            }
        }
        // Require two adjacent buffers for a peak and an 8 dB drop to
        // consider a pause. A quiet room keeps the normal threshold.
        voicePeak = max(voicePeak, min(previousEnergy, energy))
        previousEnergy = energy
        var idle = min(-30, voicePeak - 8, roomLevel + 8)
        // Hot inputs can have a steady floor above −30 dBFS. Only
        // accept a higher endpoint after a sustained rise and drop.
        if allowSoftSpeech, roomLevel > -43, voicePeak >= roomLevel + 6 {
            idle = max(idle, min(-15, voicePeak - 4, roomLevel + 3))
        }
        let loud = energy > (recording ? max(threshold, idle) : threshold)
        if !overflow { buffer.append(chunk) }
        if !recording {
            if allowSoftSpeech && !loud && voiced == 0 {
                quietLead = energy < -52 ? min(quietLead + chunk.count, 240 * Self.ms) : 0
            }
            if loud {
                voiced += chunk.count
            } else if allowSoftSpeech, voiced > 0,
                      onsetGap + chunk.count <= (noise > -51 ? 80 : 40) * Self.ms,
                      energy > noise - 3 {
                // A consonant can interrupt the first syllable. Count
                // only voiced time and never bridge a silent dropout.
                onsetGap += chunk.count
            } else {
                noise += 0.08 * (max(-70, energy) - noise)
                voiced = 0
                onsetGap = 0
            }
            let lead = (allowSoftSpeech ? 640 : 300) * Self.ms
            if buffer.count > lead { buffer.removeFirst(buffer.count - lead) }
            // A steady low hum just above the absolute threshold can
            // otherwise start an endless recording. Learn only a narrow,
            // level floor. Keep the entire check within the pre-roll.
            if allowSoftSpeech, voiced >= 90 * Self.ms, onsetGap == 0,
               let low = onsetLevels.min(), let high = onsetLevels.max(),
               high < -18, high - low <= 2.5, energy >= low - 1.5, energy <= high + 1.5 {
                if voiced >= 200 * Self.ms {
                    noise = low
                    voiced = 0
                }
                return .waiting
            }
            recording = voiced >= 90 * Self.ms
            return .waiting
        }
        if buffer.count > 30_000 * Self.ms { overflow = true; buffer.removeAll() }
        // A brief, marginal noise spike in a loud room should not reset
        // a whole pause. Require actual quiet on both sides, and never
        // count the spike itself toward the endpoint.
        if loud {
            softTail = 0
            quietTail = 0
            if idle > threshold, quiet >= 120 * Self.ms, energy <= idle + 3,
               transientBytes + chunk.count <= 80 * Self.ms {
                transientBytes += chunk.count
            } else {
                quiet = 0
                transientBytes = 0
            }
        } else {
            // A word at the end of a question can be much quieter than its
            // opening syllables. In an established quiet room, protect up
            // to 160 ms of a sustained, audible tail. Do not extend true
            // silence, react to a single click or wait forever on a fan.
            if quietLead >= 240 * Self.ms, quiet < 160 * Self.ms,
               energy > max(-53, noise + 8) {
                softTail += chunk.count
            } else if softTail < 80 * Self.ms {
                softTail = 0
            }
            quiet += chunk.count
            quietTail += chunk.count
        }
        let extensionBytes = softTail >= 80 * Self.ms ? min(softTail, 160 * Self.ms) : 0
        guard quiet >= pause + extensionBytes, quietTail >= 120 * Self.ms else { return .waiting }
        defer {
            // After a loud-room endpoint, learn the background so it
            // cannot immediately open another recording on its own.
            if idle > threshold { noise = min(allowSoftSpeech ? -19 : -43, energy) }
            buffer = Data()
            recording = false
            overflow = false
            quiet = 0
            quietLead = 0
            softTail = 0
            quietTail = 0
            transientBytes = 0
            onsetGap = 0
            voiced = 0
        }
        return overflow ? .tooLong : .speech(buffer)
    }
}

/// Accessed on the main queue. Every end, mute, typed correction or takeover
/// invalidates pending results, including callbacks already inside Speech.
final class LocalDictation {
    private let recognizer: OnDeviceRecognizer
    private let locale: Locale
    private let fast: Bool
    private var detector: LocalUtterance
    private var work: Task<Void, Never>?
    private var revision = 0
    private var ready = false
    private var stream: LocalSpeechStream?
    private var endBuffer: Data?
    private var prefix = Data()
    private static let maxBytes = 30 * 24_000 * 2
    private var lastPartial = ""
    var prepared: () -> Void = {}
    var abandonPreview: () -> Void = {}
    var preview: (String) -> Void = { _ in }
    var transcript: (String) -> Void = { _ in }
    var problem: (String) -> Void = { _ in }

    init(_ recognizer: OnDeviceRecognizer, locale: Locale, fast: Bool) {
        self.recognizer = recognizer
        self.locale = locale
        self.fast = fast
        detector = LocalUtterance(fast: fast, allowSoftSpeech: true)
    }

    func reset() {
        prefix = Data()
        discardRecognition()
        detector = LocalUtterance(fast: fast, allowSoftSpeech: true)
    }

    private func discardRecognition(submitting: Bool = false) {
        revision &+= 1
        work?.cancel()
        work = nil
        let pending = stream
        stream = nil
        endBuffer = nil
        pending?.cancel()
        if !lastPartial.isEmpty {
            lastPartial = ""
            if !submitting { abandonPreview() }
            preview("")
        }
    }

    func prepare() {
        guard !ready, work == nil else { return }
        let token = revision
        work = Task { @MainActor [weak self, recognizer, locale] in
            let supported = recognizer.supportsOnDevice(locale)
            let granted = supported ? await recognizer.authorize() : false
            guard let self, self.revision == token else { return }
            self.work = nil
            self.ready = granted
            if granted { self.prepared() }
            else {
                self.problem(supported
                    ? "Allow Speech Recognition in System Settings or select a speech model in Settings → Voice."
                    : "On-device speech is unavailable for this language. Choose a speech model in Settings → Voice.")
            }
        }
    }

    func feed(_ chunk: Data) {
        guard ready else { prepare(); return }
        let wasRecording = detector.recording
        let result = detector.append(chunk)
        if detector.recording && !wasRecording {
            // A second onset can beat the recognizer's final callback. Join
            // the PCM once so neither a cough nor a continuation drops the
            // first phrase or submits an incomplete instruction.
            prefix = endBuffer ?? Data()
            discardRecognition()
            let token = revision
            stream = (recognizer as? StreamingOnDeviceRecognizer)?.stream(locale: locale) { [weak self] result in
                guard let self, self.revision == token, self.stream != nil else { return }
                self.receive(result)
            }
            if !prefix.isEmpty { stream?.append(prefix) }
            stream?.append(detector.leadIn)
        } else if detector.exceededLimit || result == .tooLong {
            if stream != nil { discardRecognition() }
        } else if wasRecording {
            stream?.append(chunk)
        }
        switch result {
        case .waiting: return
        case .tooLong:
            reset()
            problem("Please pause between requests. Local Live heard over 30 seconds without a pause.")
        case .speech(let tail):
            guard prefix.count + tail.count <= Self.maxBytes else {
                reset()
                problem("Please pause between requests. The combined recording exceeded 30 seconds.")
                return
            }
            let pcm = prefix.isEmpty ? tail : prefix + tail
            prefix = Data()
            guard let stream else { recognizeBuffer(pcm); return }
            endBuffer = pcm
            let token = revision
            // A stalled Speech callback must not leave the bar stuck on a
            // tentative caption. Retry the complete recording on device.
            work = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled, let self, self.revision == token, let pcm = self.endBuffer else { return }
                self.recognizeBuffer(pcm)
            }
            stream.finish()
        }
    }

    private func receive(_ result: LocalSpeechResult) {
        switch result {
        case .partial(let text):
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty, words != lastPartial else { return }
            lastPartial = words
            preview(words)
        case .final(let text) where endBuffer != nil:
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // A final result can drop a quiet qualifier, such as "tomorrow"
            // or "except ...". Never promote a preview to a command. Ask
            // Speech once about the complete PCM before submitting anything.
            if let pcm = endBuffer, !lastPartial.isEmpty,
               words.isEmpty || Self.lostEnding(final: words, partial: lastPartial) {
                recognizeBuffer(pcm)
                return
            }
            complete(words)
        case .final, .failed:
            // Speech can finish early (for instance during an internal
            // pause). Never execute a fragment. Wait for the full recording.
            if let pcm = endBuffer { recognizeBuffer(pcm) }
            else { discardRecognition() }
        }
    }

    static func lostEnding(final: String, partial: String) -> Bool {
        func tokens(_ text: String) -> [Substring] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }
        }
        let done = tokens(final), preview = tokens(partial)
        return !done.isEmpty && preview.count > done.count && preview.starts(with: done)
    }

    private func complete(_ text: String) {
        let last = text.lowercased().split(whereSeparator: { !$0.isLetter }).last
        if locale.language.languageCode?.identifier == "en", let last,
           ["a", "an", "the", "and", "or", "to", "with", "my", "do", "does", "can", "could", "would"].contains(last) {
            // An apparent final may be a pause in the middle of a question.
            // Keep the original PCM available to the next onset. Mute,
            // Stop and a new utterance all invalidate this delayed callback.
            work?.cancel()
            stream = nil
            let token = revision
            work = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 470_000_000)
                guard !Task.isCancelled, let self, self.revision == token else { return }
                self.discardRecognition(submitting: true)
                self.transcript(text)
            }
        } else {
            discardRecognition(submitting: !text.isEmpty)
            if !text.isEmpty { transcript(text) }
        }
    }

    private func recognizeBuffer(_ pcm: Data, retry: Bool = true) {
        discardRecognition()
        endBuffer = pcm
        let token = revision
        work = Task { @MainActor [weak self, recognizer, locale] in
            do {
                try Task.checkCancellation()
                let result = try await recognizer.transcribe(pcm, locale: locale)
                guard let self, self.revision == token else { return }
                self.work = nil
                self.complete(result.trimmingCharacters(in: .whitespacesAndNewlines))
            } catch {
                guard let self, self.revision == token else { return }
                self.work = nil
                self.endBuffer = nil
                if error as? OnDeviceSpeechError == .nothingHeard || (error as NSError).code == 1110 { return }
                let failure = error as NSError
                if retry && failure.domain == "kAFAssistantErrorDomain" && [1101, 1107].contains(failure.code) {
                    // A short-lived interruption of Apple's speech service.
                    // Retry the same audio once, unless a newer utterance,
                    // manual correction or mute has taken precedence.
                    self.endBuffer = pcm
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    guard !Task.isCancelled, self.revision == token else { return }
                    self.recognizeBuffer(pcm, retry: false)
                    return
                }
                self.problem("On-device recognition failed. Check your language or pick a speech model in Settings → Voice.")
            }
        }
    }
}

/// A wired headset can share a device ID with the built-in speakers.
/// Include the selected data source when the output device reports one.
public struct LocalOutput: Equatable {
    let device: AudioDeviceID
    let source: UInt32?

    public static func current() -> LocalOutput? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                         &size, &device) == noErr, device != kAudioObjectUnknown else { return nil }
        address.mSelector = kAudioDevicePropertyDataSource
        address.mScope = kAudioDevicePropertyScopeOutput
        var source: UInt32 = 0
        if AudioObjectHasProperty(device, &address) {
            guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &source) == noErr else { return nil }
            return LocalOutput(device: device, source: source)
        }
        return LocalOutput(device: device, source: nil)
    }
}
