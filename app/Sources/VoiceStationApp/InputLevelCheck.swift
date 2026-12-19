import AVFoundation
import Combine
import Foundation
import VoiceStationClient

/// Five seconds of level measurements. Do not retain, transcribe or transmit audio.
@MainActor
final class InputLevelCheck: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var level = 0.0
    @Published private(set) var message = "Measure room noise, then speak for four seconds. No recording is saved."
    private var stream: MicrophoneStreaming?
    private var deadline: Task<Void, Never>?
    private var generation = 0
    private var room: [Double] = []
    private var speech: [Double] = []
    private var measuringSpeech = false

    static func result(room: [Double], speech: [Double]) -> String {
        guard room.count >= 5, speech.count >= 20 else {
            return "Too few microphone samples. Check your input device and try again."
        }
        let floor = room.sorted()[room.count / 2]
        let loud = speech.sorted()[9 * speech.count / 10]
        guard loud > 0 else { return "Input is very quiet. Move closer or check the input level." }
        guard loud < 0.98 else { return "Input is very loud. Move back or lower the input level." }
        // AudioLevel maps −50…0 dBFS to 0…1. A floor below −50 is clipped.
        let contrast = Int((50 * (loud - floor)).rounded())
        guard contrast >= 6 else { return "Voice and background levels are close. Move closer or reduce room noise." }
        let qualifier = floor == 0 ? "at least " : ""
        return "Louder sounds were \(qualifier)\(contrast) dB above the room level."
    }

    func start(device: UInt32?, process: Bool, input: MicrophoneStreaming = MicStreamer()) {
        guard !running else { return }
        generation &+= 1
        let token = generation
        input.deviceID = device
        if let mic = input as? MicStreamer {
            mic.filterRumble = true
            mic.processVoice = process && device == nil
        }
        input.onLevel = { [weak self] value in
            DispatchQueue.main.async {
                guard let self, self.running, self.generation == token else { return }
                self.level = value
                if self.measuringSpeech { self.speech.append(value) }
                else { self.room.append(value) }
            }
        }
        do { try input.start() } catch {
            input.onLevel = nil
            input.stop()
            message = "Couldn’t open this microphone. Check the input and microphone permission."
            return
        }
        stream = input
        running = true
        message = "Stay quiet for one second while the room level is measured."
        deadline = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, self?.generation == token else { return }
            self?.measuringSpeech = true
            self?.message = "Speak in your usual voice for four seconds."
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, self?.generation == token else { return }
            self?.stop(completed: true)
        }
    }

    func stop(completed: Bool = false) {
        guard running else { return }
        generation &+= 1
        deadline?.cancel()
        deadline = nil
        running = false
        stream?.onLevel = nil
        stream?.stop()
        stream = nil
        message = completed ? Self.result(room: room, speech: speech) : "Microphone check stopped."
        level = 0
        measuringSpeech = false
        room.removeAll()
        speech.removeAll()
    }
}
