import AudioToolbox
import AVFoundation
import Combine
import Foundation

/// Converts any PCM buffer to 24 kHz mono 16-bit little-endian samples.
public final class PCMConverter {
    public static let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!
    let converter: AVAudioConverter

    public init?(from input: AVAudioFormat) {
        guard let c = AVAudioConverter(from: input, to: Self.outputFormat) else { return nil }
        // A discrete microphone layout has no speaker positions for a mono
        // downmix. Core Audio may return full buffers of zeros in that case.
        // Take the first input channel, leaving standard layouts unchanged.
        if input.channelCount > 1,
           input.channelLayout?.layoutTag == (kAudioChannelLayoutTag_DiscreteInOrder | input.channelCount) {
            c.channelMap = [0]
        }
        converter = c
    }

    public func convert(_ buffer: AVAudioPCMBuffer) -> [Int16] {
        let ratio = Self.outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: capacity) else { return [] }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard err == nil, let p = out.int16ChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: p[0], count: Int(out.frameLength)))
    }
}

/// Collects samples and emits fixed-size chunks (default 40 ms at 24 kHz).
public struct PCMChunker {
    public let samplesPerChunk: Int
    var pending: [Int16] = []

    public init(chunkMs: Int = 40, sampleRate: Int = 24_000) {
        precondition((20...40).contains(chunkMs), "chunks are 20-40 ms")
        samplesPerChunk = sampleRate * chunkMs / 1000
    }

    /// Little-endian PCM16 chunks ready to send.
    public mutating func push(_ samples: [Int16]) -> [Data] {
        pending += samples
        var out: [Data] = []
        while pending.count >= samplesPerChunk {
            let chunk = pending.prefix(samplesPerChunk)
            pending.removeFirst(samplesPerChunk)
            out.append(Self.littleEndian(Array(chunk)))
        }
        return out
    }

    public mutating func flush() -> Data? {
        guard !pending.isEmpty else { return nil }
        defer { pending.removeAll() }
        return Self.littleEndian(pending)
    }

    public static func littleEndian(_ s: [Int16]) -> Data {
        #if _endian(little)
        return s.withUnsafeBytes { Data($0) }
        #else
        return s.map { $0.littleEndian }.withUnsafeBytes { Data($0) }
        #endif
    }
}

/// RMS level in 0...1 (dBFS -50...0 mapped linearly), drives the listening rings.
public enum AudioLevel {
    public static func rms(_ s: [Int16]) -> Double {
        guard !s.isEmpty else { return 0 }
        var sum = 0.0
        for v in s { let f = Double(v) / 32768; sum += f * f }
        return (sum / Double(s.count)).squareRoot()
    }

    public static func level(_ s: [Int16]) -> Double {
        let r = rms(s)
        guard r > 0 else { return 0 }
        let db = 20 * log10(r)
        return min(1, max(0, (db + 50) / 50))
    }
}

/// Request access without opening an audio stream.
@MainActor
public final class MicrophonePermission: ObservableObject {
    @Published public private(set) var status: AVAuthorizationStatus
    @Published public private(set) var requesting = false
    private let readStatus: () -> AVAuthorizationStatus
    private let request: () async -> Bool

    public convenience init() {
        self.init(readStatus: { MicStreamer.permission },
                  request: { await AVCaptureDevice.requestAccess(for: .audio) })
    }

    init(readStatus: @escaping () -> AVAuthorizationStatus, request: @escaping () async -> Bool) {
        self.readStatus = readStatus
        self.request = request
        status = readStatus()
    }

    public func refresh() {
        let current = readStatus()
        if current != status { status = current }
    }

    public func resolve(openSettings: () -> Void) async {
        guard !requesting else { return }
        refresh()
        guard status == .notDetermined else {
            openSettings()
            return
        }
        requesting = true
        defer { requesting = false }
        _ = await request()
        refresh()
    }
}

/// The microphone stream `AppState` drives. `MicStreamer` is the real one;
/// tests substitute a fake that records calls and feeds synthetic PCM.
public protocol MicrophoneStreaming: AnyObject {
    var onChunk: ((Data) -> Void)? { get set }
    var onLevel: ((Double) -> Void)? { get set }
    var deviceID: UInt32? { get set }
    func start() throws
    func stop()
}

/// Remove DC, fan and desk rumble before level detection. Two-pole
/// Butterworth high pass at 220 Hz for the converted mono 24 kHz stream.
/// State belongs to one tap and is discarded on any format change.
package struct SpeechHighPass {
    private static let k = tan(Double.pi * 220 / 24_000)
    private static let b = 1 / (1 + sqrt(2.0) * k + k * k)
    private static let a1 = 2 * (k * k - 1) * b
    private static let a2 = (1 - sqrt(2.0) * k + k * k) * b
    private var z1 = 0.0, z2 = 0.0

    package init() {}

    package mutating func process(_ samples: inout [Int16]) {
        for index in samples.indices {
            let input = Self.b * Double(samples[index])
            let y = input + z1
            z1 = z2 - 2 * input - Self.a1 * y
            z2 = input - Self.a2 * y
            samples[index] = Int16(clamping: Int(y.rounded()))
        }
        if abs(z1) + abs(z2) < 1e-12 { z1 = 0; z2 = 0 }
    }
}

/// Each installed tap owns its converter, filters and PCM tail. A final
/// callback from a removed tap cannot write into its successor's buffers.
final class MicrophoneTap {
    private let lock = NSLock()
    private var finished = false
    private var converter: PCMConverter?
    private var chunker = PCMChunker()
    private var highPass = SpeechHighPass()
    private var noiseReducer: SpeechNoiseReducer?
    private let filterRumble: Bool
    private var nextSample: Double?

    init(converter: PCMConverter?, filterRumble: Bool, processing: Bool) {
        self.converter = converter
        self.filterRumble = filterRumble
        noiseReducer = filterRumble && !processing ? SpeechNoiseReducer() : nil
    }

    func finish() -> Data? {
        lock.withLock {
            finished = true
            return chunker.flush()
        }
    }

    func receive(_ buffer: AVAudioPCMBuffer, sampleTime: AVAudioFramePosition?,
                 discontinuity: (() -> Void)?, level: ((Double) -> Void)?, chunk: ((Data) -> Void)?) {
        guard buffer.frameLength > 0, buffer.format.sampleRate.isFinite, buffer.format.sampleRate > 0,
              buffer.format.channelCount > 0 else { return }
        // stop() may run on main. Never call out while holding the tap lock.
        let result: (reset: Bool, level: Double?, chunks: [Data]) = lock.withLock {
            guard !finished else { return (false, nil, []) }
            let rate = buffer.format.sampleRate
            var reset = converter.map { $0.converter.inputFormat != buffer.format } ?? false
            // The input timeline can jump even while callbacks are delivered
            // on time. Ignore rounding jitter, but discard a missing syllable
            // or a clock restart. Invalid timestamps break the comparison.
            if let sampleTime, let nextSample {
                let delta = Double(sampleTime) - nextSample
                if delta >= rate * 0.12 || delta < -rate * 0.01 { reset = true }
            }
            nextSample = sampleTime.map { Double($0) + Double(buffer.frameLength) }
            if reset {
                chunker = PCMChunker()
                highPass = SpeechHighPass()
                if noiseReducer != nil { noiseReducer = SpeechNoiseReducer() }
            }
            if reset || converter == nil { converter = PCMConverter(from: buffer.format) }
            guard var samples = converter?.convert(buffer), !samples.isEmpty else { return (reset, nil, []) }
            if filterRumble {
                highPass.process(&samples)
                noiseReducer?.process(&samples)
            }
            return (reset, AudioLevel.level(samples), chunker.push(samples))
        }
        if result.reset { discontinuity?() }
        if let value = result.level { level?(value) }
        for data in result.chunks { chunk?(data) }
    }
}

/// Microphone -> 24 kHz mono PCM16 chunks. Starting it opens the mic (and may
/// prompt for permission); nothing starts it until the user holds the talk key.
public final class MicStreamer: MicrophoneStreaming {
    let engine = AVAudioEngine()
    private var tap: MicrophoneTap?
    public var onDiscontinuity: (() -> Void)?
    public var onChunk: ((Data) -> Void)?
    public var onLevel: ((Double) -> Void)?
    public private(set) var running = false
    /// Core Audio device to open; nil = the system default input.
    public var deviceID: UInt32?
    /// Opt in only on the system route. Voice processing binds both IO
    /// nodes, so it must never override an explicitly selected input.
    public var processVoice = false
    public var filterRumble = false

    public init() {}

    public static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    public func start() throws {
        guard !running else { return }
        let input = engine.inputNode
        let processing = processVoice && deviceID == nil
        if input.isVoiceProcessingEnabled != processing {
            try input.setVoiceProcessingEnabled(processing)
        }
        defer {
            // A failed start must release the processing route too. stop()
            // cannot do that when the engine never reached running state.
            if !running && processing && input.isVoiceProcessingEnabled {
                try? input.setVoiceProcessingEnabled(false)
            }
        }
        // Voice processing can renegotiate hardware formats. Install the
        // tap only after it has selected the input and output formats.
        if var id = deviceID, let unit = input.audioUnit {
            // A device that vanished since Settings listed it: keep the default.
            _ = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                     &id, UInt32(MemoryLayout<UInt32>.size))
        }
        let fmt = processing ? input.outputFormat(forBus: 0)
            : Self.tapFormat(hardware: input.inputFormat(forBus: 0), node: input.outputFormat(forBus: 0))
        guard fmt.channelCount > 0, fmt.sampleRate.isFinite, fmt.sampleRate > 0 else {
            throw NSError(domain: "VoiceStation.Microphone", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "The microphone has no usable audio format."])
        }
        guard let fresh = PCMConverter(from: fmt) else {
            throw NSError(domain: "VoiceStation.Microphone", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "The microphone format cannot be converted to speech audio."])
        }
        let pipeline = MicrophoneTap(converter: fresh, filterRumble: filterRumble, processing: processing)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [onChunk, onLevel, onDiscontinuity] buf, when in
            pipeline.receive(buf, sampleTime: when.isSampleTimeValid ? when.sampleTime : nil,
                             discontinuity: onDiscontinuity, level: onLevel, chunk: onChunk)
        }
        do {
            try engine.start()
        } catch {
            // Left in place, this tap makes the next start install a second
            // one on bus 0, and AVAudioEngine raises an uncaught exception.
            input.removeTap(onBus: 0)
            _ = pipeline.finish()
            throw error
        }
        tap = pipeline
        running = true
    }

    /// The format the microphone tap is installed with: the input hardware's
    /// own (public #1207). After a switch to the saved device, the node's
    /// output format can still carry the output device's rate (44.1 kHz with
    /// the input at 48 kHz), and installTap then raises "format mismatch" and
    /// the mic never starts. `PCMConverter` resamples either way. The node's
    /// format stays the fallback when the hardware reports none.
    static func tapFormat(hardware: AVAudioFormat, node: AVAudioFormat) -> AVAudioFormat {
        hardware.sampleRate > 0 && hardware.channelCount > 0 ? hardware : node
    }

    public func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if engine.inputNode.isVoiceProcessingEnabled {
            try? engine.inputNode.setVoiceProcessingEnabled(false)
        }
        running = false
        let previous = tap
        tap = nil
        if let tail = previous?.finish() { onChunk?(tail) }
    }

    /// Public so tests can feed generated buffers without a microphone.
    public func handle(_ buf: AVAudioPCMBuffer) {
        if tap == nil { tap = MicrophoneTap(converter: nil, filterRumble: filterRumble, processing: processVoice) }
        tap?.receive(buf, sampleTime: nil, discontinuity: onDiscontinuity, level: onLevel, chunk: onChunk)
    }
}

/// Watches whether PCM is still arriving while capture is active. Pure and
/// clock-injected so tests can drive stalls and recoveries without waiting.
/// Any PCM counts, including silence: only missing callbacks are a stall.
public struct MicrophoneAudioWatch: Equatable, Sendable {
    public static let defaultTimeout: TimeInterval = 2.0
    public let timeout: TimeInterval
    private var startedAt: TimeInterval?
    private var lastPCM: TimeInterval?
    private var warned = false

    public init(timeout: TimeInterval = Self.defaultTimeout) { self.timeout = timeout }

    public var isActive: Bool { startedAt != nil }

    public mutating func start(now: TimeInterval) {
        startedAt = now
        lastPCM = nil
        warned = false
    }

    public mutating func stop() {
        startedAt = nil
        lastPCM = nil
        warned = false
    }

    /// A PCM callback arrived. Returns true when this ends a stall that was
    /// already warned about, so the caller can clear the warning once.
    @discardableResult
    public mutating func pcm(now: TimeInterval) -> Bool {
        guard startedAt != nil else { return false }
        lastPCM = now
        let recovered = warned
        warned = false
        return recovered
    }

    /// While a warned stall goes on: seconds since the last PCM (or since
    /// capture started). nil when there is no warned stall.
    public func stalledFor(now: TimeInterval) -> TimeInterval? {
        guard let start = startedAt, warned else { return nil }
        return now - (lastPCM ?? start)
    }

    /// True once per stall, when no PCM arrived for `timeout` seconds since
    /// capture started or the last callback.
    public mutating func check(now: TimeInterval) -> Bool {
        guard let start = startedAt, !warned else { return false }
        guard now - (lastPCM ?? start) >= timeout else { return false }
        warned = true
        return true
    }
}
