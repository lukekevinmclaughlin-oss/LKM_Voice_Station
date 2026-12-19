#if DEBUG
import AppKit
import AVFoundation
import Speech
import ScreenCaptureKit
import VoiceStationClient
import VoiceStationCore

/// Runs against a real, already-installed vision model and the bundled brain.
/// No desktop capture, input monitoring, dictation history or cloud speech.
@MainActor
final class LocalLiveBenchmark: NSObject, AVSpeechSynthesizerDelegate {
    private let engine = LocalEngineSupervisor(autoDetect: false)
    private let brain = BrainProcess()
    private let mic = MicStreamer()
    private let cue = Process()
    private let question = "What changed on the screen?"
    private let started = ProcessInfo.processInfo.systemUptime
    private var now: Double { ProcessInfo.processInfo.systemUptime - started }
    private var session: ClientSession?
    private var step = -1
    private var submitted: Double?
    private var firstReply = false
    private var sawPreview = false
    private var watching = false
    private var watchStart: Double?
    private var finished = false
    private var practicePages: URL?
    private var ready = false
    private var pendingLines = 0
    private var playbackBegan = false
    private var reply = ""
    private let windowCapture = CommandLine.arguments.contains("--fixture-window")
    private var panel: NSPanel?
    private var currentJPEG: Data?
    private let fast = CommandLine.arguments.contains("--fast")
    private var useMic = false
    private var firstPreview = false
    private var seq: UInt32 = 0
    private var peak = -100.0
    private var lastSound = 0.0
    private var levels = [Int]()
    private var accepted = false
    private var errors = 0
    private var frames = 0
    private let cards = [[284], [438,762], [591,762], [762,438], [225,375], [410,762,230]]

    static func run(modelName: String, microphone: Bool) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let test = LocalLiveBenchmark()
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--practice-pages") {
            guard index + 1 < args.count, !microphone, !test.windowCapture, !args.contains("--check-watch")
            else { test.log("Practice pages require a directory and typed input only"); exit(2) }
            test.practicePages = URL(fileURLWithPath: args[index+1], isDirectory: true)
        }
        test.useMic = microphone
        DispatchQueue.main.async { test.load(modelName) }
        withExtendedLifetime(test) { app.run() }
        exit(1)
    }

    private func log(_ message: String) {
        LocalLiveCheck.report(String(format: "%8.3fs  ", now) + message)
    }

    private func finish(_ code: Int32) {
        guard !finished else { return }
        finished = true
        stopMic()
        panel?.orderOut(nil)
        if cue.isRunning { cue.terminate() }
        session?.stopLive()
        session?.close()
        brain.stop()
        engine.stopSync()
        try? FileManager.default.removeItem(at: brain.logURL)
        log("end code=\(code) errors=\(errors) mic_match=\(accepted) frames=\(frames)")
        exit(code)
    }

    private func load(_ name: String) {
        brain.logURL = FileManager.default.temporaryDirectory.appendingPathComponent("vs-\(UUID().uuidString).log")
        DispatchQueue.main.asyncAfter(deadline: .now()+300) { self.log("timeout"); self.finish(10) }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              AppleOnDeviceSpeech().supportsOnDevice(Locale(identifier: "en-US")),
              !useMic || MicStreamer.permission == .authorized else {
            log("Missing permission or offline speech pack")
            finish(2)
            return
        }
        let settings = UserDefaults.standard.data(forKey: "localRuntimeSettings")
            .flatMap { try? JSONDecoder().decode(LocalRuntimeSettings.self, from: $0) } ?? LocalRuntimeSettings()
        let models = LocalModelScanner.scan(settings: settings).models.filter { $0.displayName == name && $0.isVision }
        guard models.count == 1, let model = models.first else {
            log("Expected one installed vision model with this name")
            finish(3)
            return
        }
        log("loading \(name) bytes=\(model.sizeBytes)")
        engine.load(model: model, settings: settings) { result in
            guard case .success(let loaded) = result else { self.log("Load failed"); self.finish(4); return }
            self.engine.setLiveActive(true)
            self.log("model ready")
            let launch = loaded.brainLaunch
            let url = "ws://127.0.0.1:\(SelfTest.freePort())/v1/session"
            self.brain.ensure(brainURL: url, providerSpec: launch.spec, arguments: ["--decider","local","--stt","off"],
                              extraEnv: launch.env, keys: { [:] }) { outcome in
                guard case .started = outcome, let owner = self.brain.ownerConnection(for: URL(string: url)!) else {
                    self.log("Private local service failed to start")
                    self.finish(5)
                    return
                }
                self.connect(owner.url, token: owner.token)
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.playbackBegan = true
            self.log("synthesizer started")
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.pendingLines = max(0, self.pendingLines - 1)
            self.log("synthesizer finished")
        }
    }

    private func connect(_ url: URL, token: String) {
        var config = SessionConfig()
        config.brainURL = url
        config.ownerToken = token
        config.mode = .guide
        config.inputTap = false
        config.captureEnabled = false
        config.onDeviceSpeech = AppleOnDeviceSpeech()
        config.speechLocale = Locale(identifier: "en-US")
        config.benchmarkSpeech = { [weak self] text in self?.accept(text) ?? false }
        let client = ClientSession(config: config, overlay: OverlayController())
        session = client
        if useMic {
            let speaker = SystemSpeech()
            speaker.observeBenchmarkPlayback(self)
            client.speaker = speaker
        }
        client.events.connected = { [weak client] _ in
            self.log("session open")
            client?.startLive(provider: LocalLive.device.rawValue, responsive: self.fast)
        }
        client.events.disconnected = { _ in self.finish(6) }
        client.events.frame = { _ in self.frames += 1 }
        client.events.localSpeechReady = {
            guard !self.ready else { return }
            self.ready = true
            self.log("local speech ready")
            if CommandLine.arguments.contains("--check-watch") { self.testWatch() }
            else { self.next() }
        }
        client.events.localWatch = { name in self.watching = name != nil }
        client.events.localPreview = { text in
            if !self.firstPreview && !text.isEmpty { self.firstPreview = true; self.log("speech partial") }
        }
        client.events.localReplyDraft = { text in
            if !text.isEmpty, !self.sawPreview, let start = self.submitted {
                self.sawPreview = true
                self.log(String(format: "first draft +%.3fs", self.now - start))
            }
        }
        client.events.liveTranscript = { t in
            if t.role == "user", t.final == true { self.log("user final") }
        }
        client.events.liveState = { state in
            self.log("live on=\(state.on) error=\(state.error != nil)")
            if state.error != nil { self.finish(7) }
        }
        client.events.error = { e in self.errors += 1; self.log("error \(e.code)") }
        client.events.clock = { t in self.log("inference \(t.inf ?? -1) line \(t.line ?? -1)") }
        client.events.say = { line in
            if self.step == -1 {
                guard let start = self.watchStart, line.contains("675"), !self.watching else { self.finish(11); return }
                self.log(String(format: "watch matched +%.3fs with no task", self.now - start))
                self.watchStart = nil
                DispatchQueue.main.asyncAfter(deadline: .now()+0.3) { self.next() }
                return
            }
            guard let start = self.submitted else { return }
            self.firstReply = true
            self.reply += " " + line
            if self.useMic && self.step == 1 { self.pendingLines += 1 }
            self.log(String(format: "reply +%.3fs ", self.now-start) + String(line.prefix(350)))
        }
        client.events.task = { task in
            if self.step == -1 { self.log("unexpected planner task while watching"); self.finish(11); return }
            self.log("task \(task.state)")
            guard ["done", "stopped", "failed"].contains(task.state), self.submitted != nil else { return }
            let digits = self.reply.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            let correct: Bool
            if self.practicePages != nil {
                let text = self.reply.lowercased()
                correct = self.step == 0 ? text.contains("orchard") :
                    text.contains("bluebird") && text.contains("star")
            } else if self.step == 4 {
                correct = digits.contains(150) && !self.reply.lowercased().contains("decreas")
            } else {
                let pair = self.cards[self.step]
                let delta = abs(pair.last! - pair[0])
                correct = digits == pair || (pair.count == 2 && digits == pair + [delta])
            }
            let check = self.practicePages == nil ? "numeric_check" : "practice_keyword_check"
            self.log("\(check)=\(correct)")
            if task.state != "done" || !self.firstReply || !correct { self.errors += 1 }
            self.submitted = nil
            DispatchQueue.main.asyncAfter(deadline: .now()+0.8) { self.next() }
        }
        client.start()
    }

    private func testWatch() {
        session?.sendText("Watch for 675")
        guard watching else { log("watch did not start"); finish(11); return }
        Task { @MainActor in
            guard await show(420) else { finish(9); return }
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard watching, await show(675) else { finish(11); return }
            watchStart = now
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if watchStart != nil { log("watch missed the change"); finish(11) }
        }
    }

    private func next() {
        if pendingLines > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now()+0.2) { self.next() }
            return
        }
        if step == 1 && accepted && !playbackBegan { errors += 1 }
        step += 1
        reply = ""
        session?.speakLive = useMic && step == 1
        firstReply = false
        sawPreview = false
        if let practicePages {
            guard step < 2 else { finish(errors == 0 ? 0 : 8); return }
            Task { @MainActor in await practice(practicePages) }
            return
        }
        guard step < cards.count else { finish(errors == 0 ? 0 : 8); return }
        log("trial \(step) \(cards[step])")
        if step >= 2 { session?.muteLocalLive(true) }
        Task { @MainActor in
            for (index, card) in cards[step].enumerated() {
                if index > 0 { try? await Task.sleep(nanoseconds: 330_000_000) }
                guard await show(card) else { finish(9); return }
            }
            if step == 1 && useMic { listen() } else { typePrompt() }
        }
    }

    /// Two offline renders of the practice desk, at the same viewport.
    /// No browser automation, input monitoring or capture in this process.
    private func practice(_ directory: URL) async {
        log("practice trial \(step)")
        for name in (step == 0 ? ["before.png"] : ["before.png", "after.png"]) {
            let path = directory.appendingPathComponent(name)
            guard let size = try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size < 4_000_000, let data = try? Data(contentsOf: path),
                  let image = NSBitmapImageRep(data: data), image.pixelsWide == 1024, image.pixelsHigh == 810,
                  let jpeg = image.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
            else { log("Missing or invalid practice image"); finish(9); return }
            session?.benchmarkFrame(jpeg, width: 1024, height: 810)
            if step == 1 && name == "before.png" { try? await Task.sleep(nanoseconds: 350_000_000) }
        }
        log("typed submit")
        submitted = now
        session?.sendText(step == 0 ? "Which project is about packaging? Give just the project name." : question)
    }

    /// The optional capture source is our own borderless panel. A missing
    /// permission, wrong window, or capture error ends the check immediately.
    private func captureCard(_ card: NSBitmapImageRep) async -> NSBitmapImageRep? {
        guard #available(macOS 14.4, *) else {
            log("Capturing only this process requires macOS 14.4 or newer")
            return nil
        }
        let bounds = NSRect(x: 0, y: 0, width: 512, height: 288)
        if panel == nil {
            let window = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            window.ignoresMouseEvents = true
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.title = "Local Live test card"
            window.contentView = NSImageView(frame: bounds)
            window.center()
            panel = window
        }
        guard let panel, let view = panel.contentView as? NSImageView else { return nil }
        let image = NSImage(size: bounds.size)
        image.addRepresentation(card)
        view.image = image
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        do {
            try await Task.sleep(nanoseconds: 150_000_000)
            let content = try await SCShareableContent.currentProcess
            guard let window = content.windows.first(where: {
                Int($0.windowID) == panel.windowNumber && $0.owningApplication?.processID == getpid()
            }) else { log("Could not verify the test window and owner"); return nil }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            config.showsCursor = false
            config.width = 512
            config.height = 288
            config.ignoreShadowsSingleWindow = true
            let snapshot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard snapshot.width == 512 && snapshot.height == 288 else { return nil }
            log("ScreenCaptureKit captured test panel")
            return NSBitmapImageRep(cgImage: snapshot)
        } catch { log("Fixture capture failed"); return nil }
    }

    private func show(_ value: Int) async -> Bool {
        let w = 512, h = 288
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        (value == 762 ? NSColor.systemOrange : NSColor.systemBlue).setFill()
        NSBezierPath(roundedRect: NSRect(x: 46,y: 30,width: 420,height: 228), xRadius: 16,yRadius: 16).fill()
        let number = NSAttributedString(string: String(value), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 102, weight: .bold), .foregroundColor: NSColor.white])
        number.draw(at: NSPoint(x: (512-number.size().width)/2, y: (288-number.size().height)/2))
        NSGraphicsContext.restoreGraphicsState()
        let pixels = windowCapture ? await captureCard(image) : image
        guard let jpeg = pixels?.representation(using: .jpeg, properties: [.compressionFactor: 0.93]) else {
            return false
        }
        currentJPEG = jpeg
        session?.benchmarkFrame(jpeg, width: w, height: h)
        return true
    }

    private func typePrompt() {
        log("typed submit")
        submitted = now
        let text: String
        switch step {
        case 0: text = "Read the number on this card. Answer with the digits exactly as displayed."
        case 4: text = "How much did the number increase from the previous screen?"
        case 5: text = "Walk me through the last few screen changes."
        default: text = question
        }
        session?.sendText(text)
    }

    private func listen() {
        mic.onChunk = { [weak self] data in
            DispatchQueue.main.async { [weak self] in self?.audio(data) }
        }
        do { try mic.start() } catch { log("microphone failed"); fallback(); return }
        log("microphone started fast=\(fast)")
        heartbeat()
        DispatchQueue.main.asyncAfter(deadline: .now()+0.45) {
            guard self.mic.running else { return }
            self.cue.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            self.cue.arguments = ["-v","Samantha","-r","175", self.question]
            self.cue.terminationHandler = { _ in DispatchQueue.main.async { self.log("cue ended") } }
            self.log("cue started")
            do { try self.cue.run() } catch { self.fallback() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+8.0) {
            if self.mic.running { self.fallback() }
        }
    }

    // Repeat the current image at the same idle cadence as ScreenCaptureKit.
    // The earlier one is sent only once, before the spoken question starts.
    private func heartbeat() {
        DispatchQueue.main.asyncAfter(deadline: .now()+1) {
            guard self.mic.running else { return }
            guard let jpeg = self.currentJPEG else { return }
            self.session?.benchmarkFrame(jpeg, width: 512, height: 288)
            self.heartbeat()
        }
    }

    private func audio(_ data: Data) {
        guard mic.running else { return }
        let rms = data.withUnsafeBytes { AudioLevel.rms(Array($0.bindMemory(to: Int16.self))) }
        let db = 20 * log10(max(0.00001,rms))
        levels.append(Int(db.rounded()))
        peak = max(peak,db)
        if db > -45 { lastSound = now }
        seq &+= 1
        session?.localLiveAudio(data, seq: seq)
    }

    private func stopMic() {
        guard mic.running else { return }
        mic.stop()
        mic.onChunk = nil
        if !levels.isEmpty {
            let sorted = levels.sorted()
            log("level percentiles (10,50,90) in dBFS: \([1,5,9].map { sorted[sorted.count * $0 / 10] })")
        }
        log(String(format: "microphone stopped chunks=%d peak=%.1fdBFS last_active=%.3fs",seq,peak,lastSound))
    }

    private func accept(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter })
        let expected = question.lowercased().split(whereSeparator: { !$0.isLetter })
        let matching = zip(words, expected).filter { $0 == $1 }.count
        log("recognition finalized words=\(words.count) matching_positions=\(matching)")
        guard mic.running, step == 1, !accepted, words == expected else { return false }
        accepted = true
        stopMic()
        submitted = now
        log("spoken exact match")
        return true
    }

    private func fallback() {
        stopMic()
        log("speech unavailable or did not match, repeat via keyboard")
        errors += 1
        session?.muteLocalLive(true)
        Task { @MainActor in
            for card in cards[step] {
                guard await show(card) else { finish(9); return }
            }
            typePrompt()
        }
    }
}
#endif
