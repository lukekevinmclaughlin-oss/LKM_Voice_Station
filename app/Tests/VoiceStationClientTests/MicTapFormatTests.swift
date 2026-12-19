import AVFoundation
import Testing
@testable import VoiceStationClient

/// Public #1207: a 48 kHz USB mic with a 44.1 kHz output device. The tap was
/// installed with the node's output format (44.1 kHz), the hardware ran at
/// 48 kHz, and installTap raised "format mismatch". Synthetic formats only:
/// no audio device, tap or permission prompt.
@Suite struct MicTapFormatTests {
    func format(_ rate: Double, _ channels: AVAudioChannelCount) throws -> AVAudioFormat {
        try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
    }

    @Test func theTapUsesTheInputHardwareFormat() throws {
        let hardware = try format(48_000, 1)
        let node = try format(44_100, 1)  // the output device's rate
        let tap = MicStreamer.tapFormat(hardware: hardware, node: node)
        #expect(tap.sampleRate == 48_000)
        #expect(tap == hardware)
    }

    @Test func theNodeFormatIsTheFallbackWhenTheHardwareReportsNone() throws {
        let node = try format(44_100, 1)
        #expect(MicStreamer.tapFormat(hardware: AVAudioFormat(), node: node) == node)
    }

    @Test func aNewInputFormatDoesNotReuseThePreviousConverterOrItsTail() throws {
        let mic = MicStreamer()
        var resets = 0
        mic.onDiscontinuity = { resets += 1 }
        var received = [Data]()
        mic.onChunk = { received.append($0) }
        for (rate, channels, duration, level) in [(48_000.0, 1, 0.02, Float(0.25)),
                                                   (44_100.0, 2, 0.02, Float.zero)] {
            let fmt = try format(rate, AVAudioChannelCount(channels))
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(rate * duration)))
            buf.frameLength = buf.frameCapacity
            let data = try #require(buf.floatChannelData)
            for c in 0..<channels {
                for i in 0..<Int(buf.frameLength) { data[c][i] = level }
            }
            for _ in 0..<(channels == 1 ? 1 : 8) { mic.handle(buf) }
        }
        #expect(resets == 1)
        #expect(received.count >= 3)
        #expect(received.allSatisfy { $0 == Data(count: 1920) })
    }

    /// The chosen format feeds the converter: 48 kHz hardware PCM still
    /// comes out as 24 kHz mono PCM16.
    @Test(arguments: [44_100.0, 48_000.0, 96_000.0])
    func theConverterTakesTheHardwareRate(_ rate: Double) throws {
        let hardware = try format(rate, 1)
        let tap = MicStreamer.tapFormat(hardware: hardware, node: try format(44_100, 1))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: tap, frameCapacity: AVAudioFrameCount(rate / 10)))
        input.frameLength = input.frameCapacity
        let data = try #require(input.floatChannelData)
        for i in 0..<Int(input.frameLength) { data[0][i] = 0.25 * sin(2 * .pi * 440 * Float(i) / Float(rate)) }
        let samples = try #require(PCMConverter(from: tap)).convert(input)
        #expect(samples.count >= 960)  // at least one 40 ms packet at 24 kHz
        #expect(AudioLevel.rms(samples) > 0.1)
    }
}

extension MicTapFormatTests {
    @Test func sampleClockGapsDiscardPartialPCMBeforeEmittingNewAudio() throws {
        let fmt = try format(48_000, 1)
        let tap = MicrophoneTap(converter: nil, filterRumble: false, processing: false)
        var events = [String]()
        func feed(_ time: Int64?, _ length: UInt32, _ level: Float = 0) throws {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: length))
            buffer.frameLength = length
            let data = try #require(buffer.floatChannelData)
            for i in 0..<Int(length) { data[0][i] = level }
            tap.receive(buffer, sampleTime: time, discontinuity: { events.append("reset") }, level: nil) {
                events.append($0 == Data(count: 1920) ? "silence" : "audio")
            }
        }
        try feed(0, 960, 0.6)
        try feed(9_600, 4_800)
        #expect(events == ["reset", "silence", "silence"])
        events.removeAll()
        try feed(14_401, 960)
        try feed(nil, 960)
        try feed(92_000, 960)
        #expect(!events.contains("reset"))
        events.removeAll()
        try feed(0, 960, 0.6)
        #expect(events == ["reset"])
        #expect(tap.finish() != nil)
        try feed(50_000, 4_800)
        #expect(events == ["reset"] && tap.finish() == nil)
    }
}
