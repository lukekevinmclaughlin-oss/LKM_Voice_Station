import Foundation
import Testing
@testable import VoiceStationClient

struct SpeechNoiseReducerTests {
    @Test func continuousOutputIsIndependentOfTapSize() throws {
        let signal = (0..<9600).map { Int16(truncatingIfNeeded: $0 * 2027) }
        var whole = signal
        try #require(SpeechNoiseReducer()).process(&whole)
        let reducer = try #require(SpeechNoiseReducer())
        var pieces = [Int16]()
        for width in [1, 23, 512, 427, 7680, 957] {
            var piece = Array(signal[pieces.count..<(pieces.count + width)])
            reducer.process(&piece)
            pieces += piece
        }
        #expect(pieces == whole)
        #expect(whole.prefix(512).allSatisfy { $0 == 0 })
        // A newly started tap must not leak overlap from the last route.
        var silence = [Int16](repeating: 0, count: 3000)
        try #require(SpeechNoiseReducer()).process(&silence)
        #expect(silence.allSatisfy { $0 == 0 })
    }

    @Test func quietSignalHasUnityGainAndFixedDelay() throws {
        var signal = [Int16](repeating: 0, count: 6000)
        signal[3880] = 900
        try #require(SpeechNoiseReducer()).process(&signal)
        #expect(signal[4392] == 900)
        #expect(signal.filter { $0 != 0 }.count == 1)
    }

    @Test func reducesStationaryHumButPassesANewTone() throws {
        var signal = (0..<24000).map { i in
            let time = Double(i) * 2 * Double.pi / 24000
            let voice = (18000..<20400).contains(i) ? 3000 * sin(time * 1090) : 0
            return Int16(700 * sin(time * 290) + voice)
        }
        try #require(SpeechNoiseReducer()).process(&signal)
        func rms(_ span: Range<Int>) -> Double {
            sqrt(signal[span].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(span.count))
        }
        #expect(rms(10000..<17000) < 150)
        #expect(rms(19000..<20800) > 1600)
    }
}
