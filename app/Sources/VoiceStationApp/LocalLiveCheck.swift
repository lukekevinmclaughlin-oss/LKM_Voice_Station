#if DEBUG
import AppKit
import AVFoundation
import Speech
import VoiceStationClient
import VoiceStationCore

/// Developer checks run inside Voice Station so macOS can show the app's own
/// permission prompts. Never open a microphone or a screen during preflight.
@MainActor
enum LocalLiveCheck {
    static func report(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }

    static func checkPermissions(request: Bool) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let speech = AppleOnDeviceSpeech()
            let locale = Locale(identifier: "en-US")
            report("On-device en-US supported: \(speech.supportsOnDevice(locale))")
            report("Default audio input available: \(AVCaptureDevice.default(for: .audio) != nil)")
            report("Mic status: \(MicStreamer.permission.rawValue), speech status: \(SFSpeechRecognizer.authorizationStatus().rawValue)")
            if request {
                if MicStreamer.permission == .notDetermined {
                    report("Waiting for macOS microphone permission")
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                }
                if SFSpeechRecognizer.authorizationStatus() == .notDetermined && speech.supportsOnDevice(locale) {
                    report("Waiting for macOS Speech Recognition permission")
                    _ = await speech.authorize()
                }
            }
            report("Microphone authorized: \(MicStreamer.permission == .authorized)")
            report("Speech recognition authorized: \(SFSpeechRecognizer.authorizationStatus() == .authorized)")
            exit(0)
        }
        app.run()
    }
}
#endif
