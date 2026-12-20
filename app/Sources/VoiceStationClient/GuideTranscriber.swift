import AVFoundation
import Foundation
import Speech

/// A full-utterance second pass for Local Live Guide. Use only a model
/// already installed for this language. Never request an asset download.
struct GuideTranscriber {
    let recognize: (Data) async throws -> String

    /// Bounded gain for a confirmed but truncated question. Never change
    /// the audio used by the speech detector, echo guard or microphone meter.
    static func liftQuietSpeech(_ pcm: Data) -> Data {
        guard !pcm.isEmpty, pcm.count.isMultiple(of: 2) else { return pcm }
        let peak = pcm.withUnsafeBytes { bytes in
            var peak = 0
            for i in stride(from: 0, to: bytes.count, by: 2) {
                let v = Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: Int16.self))
                peak = max(peak, abs(Int(v)))
                if peak >= 4096 { break }
            }
            return peak
        }
        guard peak > 0, peak < 4096 else { return pcm }
        let gain = min(6, 8192 / peak)
        var copy = pcm
        copy.withUnsafeMutableBytes { bytes in
            for i in stride(from: 0, to: bytes.count, by: 2) {
                let v = Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: Int16.self))
                bytes.storeBytes(of: Int16(Int(v) * gain).littleEndian, toByteOffset: i, as: Int16.self)
            }
        }
        return copy
    }

    static func installed(for locale: Locale) async -> Self? {
#if compiler(>=6.2)
        if #available(macOS 26, *),
           SFSpeechRecognizer.authorizationStatus() == .authorized,
           SpeechTranscriber.isAvailable,
           let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
           await SpeechTranscriber.installedLocales.contains(supported) {
            return Self { try await transcribe($0, locale: supported) }
        }
#endif
        return nil
    }

#if compiler(>=6.2)
    @available(macOS 26, *)
    private static func transcribe(_ pcm: Data, locale: Locale) async throws -> String {
        try Task.checkCancellation()
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              pcm.count <= 30 * 48_000, let source = AppleOnDeviceSpeech.recognitionBuffer(pcm) else {
            throw OnDeviceSpeechError.noAudio
        }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
              let converter = AVAudioConverter(from: source.format, to: format) else {
            throw OnDeviceSpeechError.notOnDevice
        }
        let frames = Double(source.frameLength) * format.sampleRate / source.format.sampleRate
        guard frames.isFinite, frames > 0, frames <= 30 * 192_000,
              let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames.rounded(.up)) + 512)
        else { throw OnDeviceSpeechError.noAudio }
        var sent = false
        var error: NSError?
        let status = converter.convert(to: audio, error: &error) { _, flag in
            if sent { flag.pointee = .endOfStream; return nil }
            sent = true
            flag.pointee = .haveData
            return source
        }
        guard status != .error, audio.frameLength > 0 else { throw OnDeviceSpeechError.noAudio }
        try Task.checkCancellation()
        let analyzer = SpeechAnalyzer(modules: [module])
        let stream = AsyncStream<AnalyzerInput>.makeStream()
        stream.continuation.yield(AnalyzerInput(buffer: audio))
        stream.continuation.finish()
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        let timeout = Task {
            try await Task.sleep(until: deadline, clock: .continuous)
            await analyzer.cancelAndFinishNow()
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            let collector = Task {
                var text = ""
                for try await result in module.results where result.isFinal {
                    text += String(result.text.characters)
                }
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            defer { collector.cancel() }
            do {
                try await analyzer.start(inputSequence: stream.stream)
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                let result = try await collector.value
                try Task.checkCancellation()
                // A cancelled analyzer can still yield a finalized prefix.
                guard ContinuousClock.now < deadline else { throw OnDeviceSpeechError.recognitionTimedOut }
                return result
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
#endif
}
