import AVFoundation
import Foundation
import Testing
@testable import VoiceStationClient

/// Spoken replies: the on-device voice renders real audio for a `say` line.
/// Rendered to buffers with AVSpeechSynthesizer.write, never played.
/// VOICE_STATION_REPLY_WAV=<path> also writes the audio to a WAV there, so a
/// speech-to-text check can compare it with the reply text (README: Voice that stays on your Mac).
@Suite struct SpokenReplyTests {
    static let reply = "I typed hello"

    /// Renders `u` and returns (frames, sample rate, peak 0...1).
    static func render(_ u: AVSpeechUtterance, to path: String?) async -> (frames: Int, rate: Double, peak: Float) {
        final class Delegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
            private let lock = NSLock()
            private var done: CheckedContinuation<Void, Never>?
            func arm(_ c: CheckedContinuation<Void, Never>) { lock.withLock { done = c } }
            func finish() {
                let c: CheckedContinuation<Void, Never>? = lock.withLock {
                    defer { done = nil }
                    return done
                }
                c?.resume()
            }
            func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { finish() }
            func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finish() }
        }
        let synth = AVSpeechSynthesizer()
        let delegate = Delegate()
        synth.delegate = delegate
        let lock = NSLock()
        var frames = 0, rate = 0.0
        var peak: Float = 0
        var file: AVAudioFile?
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            delegate.arm(done)
            synth.write(u) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    delegate.finish()
                    return
                }
                lock.lock()
                frames += Int(pcm.frameLength)
                rate = pcm.format.sampleRate
                if let ch = pcm.floatChannelData?[0] {
                    for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(ch[i])) }
                } else if let ch = pcm.int16ChannelData?[0] {
                    for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(Float(ch[i]) / 32768)) }
                }
                if let path {
                    if file == nil {
                        file = try? AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: pcm.format.settings,
                                                commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                    }
                    try? file?.write(from: pcm)
                }
                lock.unlock()
            }
        }
        withExtendedLifetime((synth, delegate)) {}
        return lock.withLock { (frames, rate, peak) }
    }

    @Test func onDeviceVoiceRendersTheReply() async throws {
        let speech = SystemSpeech()
        #expect(speech.utterance("   ") == nil)  // a blank line is never spoken
        let u = try #require(speech.utterance("  \(Self.reply)\n"))
        #expect(u.speechString == Self.reply)
        let out = ProcessInfo.processInfo.environment["VOICE_STATION_REPLY_WAV"]
        let r = await Self.render(u, to: out)
        #expect(r.rate > 0)
        let seconds = Double(r.frames) / r.rate
        // Three words at normal speed: well under a second is silence or a
        // stub, several seconds a stuck voice.
        #expect(seconds > 0.4 && seconds < 5, "rendered \(seconds) s")
        #expect(r.peak > 0.05, "peak \(r.peak): the audio is not silent")
    }
}

extension SpokenReplyTests {
    @Test func automaticNeuralVoiceRespectsLanguageAndExplicitChoices() {
        #expect(NaturalVoices.speaker(nil, language: "en-US") == 3)
        #expect(NaturalVoices.speaker("", language: "en-GB") == 3)
        #expect(NaturalVoices.speaker(nil, language: "de-DE") == nil)
        #expect(NaturalVoices.speaker("com.apple.voice.compact.en-US.Samantha", language: "en-US") == nil)
        #expect(NaturalVoices.speaker("kokoro.sky", language: "en-US") == 10)
        #expect(NaturalVoices.speaker("kokoro.fenrir", language: "en-US") == 14)
    }

    @Test func phrasesPreserveNumbersAndBoundTheWorkPerRequest() {
        #expect(NaturalVoices.phrases("   ").isEmpty)
        let example = "The price is 42.50 euros. It went up by 3.25 euros."
        #expect(NaturalVoices.phrases(example) == ["The price is 42.50 euros.", "It went up by 3.25 euros."])
        let long = String(repeating: "A", count: 405)
        let phrases = NaturalVoices.phrases(long)
        #expect(phrases.count == 3 && phrases.allSatisfy { $0.count <= 170 })
        #expect(phrases.joined() == long)
    }
}
