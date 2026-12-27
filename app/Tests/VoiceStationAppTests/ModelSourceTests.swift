import Foundation
import Testing
@testable import VoiceStationApp
import VoiceStationClient
import VoiceStationCore

@MainActor @Test func unloadedLocalFileNeverUsesStoredCloudSettings() {
    let s = onboardingState()
    s.provider = "OpenAI"
    s.voiceEngine = .openai
    s.voiceLocal = false
    s.activePlanner = .localModel(modelID: "gguf:/missing.gguf", displayName: "Example")
    s.keyIsSaved = { _ in true }
    #expect(s.brainAccounts.isEmpty)
    #expect(s.brainProviderSpec == "local-engine:unloaded")
    #expect(s.brainArguments.suffix(4) == ["--decider", "local", "--stt", "off"])
    #expect(s.voiceKeptLocal && s.speechSettings.engine == .system)
    #expect(s.recipients(includeLive: true).isEmpty)
    s.acceptDisclosure()
    s.ensureBrain = { _, _ in Issue.record("Launched with an unloaded model") }
    s.connect()
    #expect(s.session == nil && s.brainNote?.contains("Load & use") == true)
    s.unloadLocalModel()
    #expect(s.directModelID != nil)
    var switched = false
    s.applyBrainSettings = { switched = true }
    s.chooseModel("OpenAI")
    #expect(switched && s.activePlanner == .builtin)
    #expect(s.speechSettings.engine == .openai)
}

@MainActor @Test func explicitCustomEndpointUsesSelectedModelAndNoUnrelatedKey() throws {
    let s = onboardingState()
    var api = ProviderConnection.from(preset: try #require(ProviderPreset.named("custom")))
    api.baseUrl = "https://api.example.test/v1"
    api.wireProtocol = .responses
    api.keyless = false
    s.connections = [api]
    s.activePlanner = .connection(connectionID: api.id, modelID: "unlisted-vision")
    #expect(s.providerSpec == "openai:unlisted-vision")
    #expect(s.brainArguments.suffix(2) == ["--provider", "openai:unlisted-vision"])
    #expect(!s.brainAccounts.contains("OPENAI_API_KEY"))
    #expect(s.recipients(includeLive: false).contains("api.example.test"))
}

@MainActor @Test func builtInSpeechCanReplaceDownloadedAndWhisperChoices() {
    let state = onboardingState()
    state.activePlanner = .localModel(modelID: "gguf:vision", displayName: "Example")
    state.voiceLocal = true
    state.speechModel = LocalSpeechModel.defaultID
    #expect(state.selectedLiveProvider == LocalLive.planner.rawValue)
    state.useAppleSpeech()
    #expect(!state.voiceLocal && state.speechModel.isEmpty)
    #expect(state.selectedLiveProvider == LocalLive.device.rawValue)
    #expect(state.localSpeechLabel == "Apple on-device speech")
    #expect(state.recipients(includeLive: true).isEmpty)
    state.voiceLocal = true
    state.useAppleSpeech()
    #expect(!state.voiceLocal)
}

@MainActor @Test func localLiveWaitsForAppleSpeechBeforeInvitingTheUserToSpeak() {
    let state = onboardingState()
    state.activePlanner = .localModel(modelID: "gguf:vision", displayName: "Example")
    let current = ClientSession(config: SessionConfig())
    let stale = ClientSession(config: SessionConfig())
    state.session = current
    state.wire(current)
    state.wire(stale)
    defer { current.close(); stale.close() }
    state.live = true
    #expect(state.localVoiceStartup == "Starting Local Live…")
    state.liveStarted = Date()
    stale.events.localSpeechReady()
    #expect(state.localVoiceStartup == "Preparing speech…")
    current.events.localSpeechReady()
    #expect(state.localVoiceStartup == nil)
    state.endLive(notify: false)
    current.events.localSpeechReady()
    #expect(!state.localSpeechReady)
}

@MainActor @Test func connectedCloudSpeechSpecialistValidatesEndpointEnabledModelAndDisclosure() throws {
    let state = onboardingState()
    var sf = ProviderConnection.from(preset: try #require(ProviderPreset.named("siliconflow")))
    sf.models = [ProviderModelInfo(id: "FunAudioLLM/CosyVoice2-0.5B", workflows: [.speech], chat: false)]
    sf.setModelEnabled("FunAudioLLM/CosyVoice2-0.5B", enabled: false)
    state.connections = [sf]
    state.voiceEngine = .openai
    state.voiceOn = true

    // Selecting the specialist slot automatically enables the model on its connection
    state.selectSpecialistSlot(.speech, connectionID: sf.id, modelID: "FunAudioLLM/CosyVoice2-0.5B")
    #expect(state.connections[0].isModelEnabled("FunAudioLLM/CosyVoice2-0.5B"))
    #expect(state.speechSettings.cloudEndpoint?.absoluteString == "https://api.siliconflow.com/v1/audio/speech")
    #expect(state.speechSettings.cloudModel == "FunAudioLLM/CosyVoice2-0.5B")
    #expect(state.speechSettings.isSiliconFlow)
    #expect(state.recipients(includeLive: false).contains("SiliconFlow"))

    // Unchecking the model disables activeSpeechSpecialist cleanly
    state.setConnectionModelEnabled(connectionID: sf.id, modelID: "FunAudioLLM/CosyVoice2-0.5B", enabled: false)
    #expect(state.activeSpeechSpecialist == nil)
    #expect(state.speechSettings.cloudEndpoint == nil)

    // Malformed / remote cleartext baseUrl never leaks specialist key to api.openai.com
    state.setConnectionModelEnabled(connectionID: sf.id, modelID: "FunAudioLLM/CosyVoice2-0.5B", enabled: true)
    state.connections[0].baseUrl = "http://api.siliconflow.com/v1"
    #expect(state.activeSpeechSpecialist == nil)
    #expect(state.speechSettings.cloudEndpoint == nil)
}
