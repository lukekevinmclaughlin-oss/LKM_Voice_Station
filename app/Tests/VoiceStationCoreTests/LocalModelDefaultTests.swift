import Foundation
import Testing
@testable import VoiceStationCore

/// X, 16 Dec: "overhyped, lots of options but not working very well". Picking
/// Local gave a 7B Qwen2.5-VL that clicks in pixels, while the README already
/// recommends the smaller Qwen3-VL 4B (0-1000 grid, mapped by the brain), and
/// onboarding only said "pull the model once" without naming it.
@Suite struct LocalModelDefaultTests {
    @Test func localDefaultsToTheModelTheReadmeRecommends() {
        #expect(BrainLaunch.provider(named: "Local").defaultModel == "qwen3-vl:4b-instruct")
        #expect(BrainLaunch.spec(provider: "Local", model: "") == "ollama:qwen3-vl:4b-instruct")
        #expect(BrainLaunch.spec(provider: "Local", model: "llava") == "ollama:llava", "a chosen model still wins")
    }

    @Test func onboardingNamesTheExactPullCommand() {
        let empty = BrainLaunch.localPullHint(model: "")
        #expect(empty.contains("ollama pull qwen3-vl:4b-instruct once in Terminal (a 3.3 GB download)"))
        #expect(empty.contains("Voice Station never downloads it for you."))
        #expect(BrainLaunch.localPullHint(model: "qwen3-vl:4b-instruct") == empty)
        let other = BrainLaunch.localPullHint(model: " llava:13b ")
        #expect(other.contains("ollama pull llava:13b once in Terminal."))
        #expect(!other.contains("GB"), "the size is known only for the default")
    }
}

@Test func lowMemoryPresetCapsContextAndEnablesIdleSleep() {
    var original = LocalRuntimeSettings(extraFolders: ["/models"], disabledSources: ["external"],
                                        ttlMinutes: 0, politeMode: true, autoRecoverOOM: false)
    let preset = original.lowMemoryPreset
    #expect(original.ttlMinutes == 0)
    original.sleepWhenIdle = true
    original.contextLimit = 4096
    original.ttlMinutes = 5
    #expect(preset == original)
    #expect(preset.lowMemoryPreset == preset)
    original.contextLimit = 2048
    original.ttlMinutes = 2
    #expect(original.lowMemoryPreset == original)
}

@Test func localIdleSleepPreservesOlderModelSettings() throws {
    let legacy = Data(#"{"downloadDir":"/models","extraFolders":["/more"],"disabledSources":["jan"],"contextLimit":8192,"ttlMinutes":30,"politeMode":true,"autoRecoverOOM":false}"#.utf8)
    let original = try JSONDecoder().decode(LocalRuntimeSettings.self, from: legacy)
    #expect(!original.sleepWhenIdle && original.downloadDir == "/models")
    var current = original
    current.sleepWhenIdle = true
    let restored = try JSONDecoder().decode(LocalRuntimeSettings.self, from: JSONEncoder().encode(current))
    #expect(restored == current)
    current.sleepWhenIdle = false
    #expect(current == original)
}
