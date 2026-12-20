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
    private var cue = Process()
    private var cuePlayer: AVAudioPlayer?
    private let conversation = CommandLine.arguments.contains("--conversation")
    private let sustained = CommandLine.arguments.contains("--sustained")
    private let replay = CommandLine.arguments.contains("--replay-fixtures")
    private let extended = CommandLine.arguments.contains("--extended")
    private let longReplay = CommandLine.arguments.contains("--long-replay")
    private var cueEnded: Double?
    private var onsetSamples = [Double]()
    private var expectingCue = false
    private var lastChunk: Double?
    private var maxGap = 0.0
    private let questions = [
        "What number do you see?", "What color is it?", "What changed on the screen?",
        "What was the previous number?", "What was the very first number?", "What number do you see now?"
    ]
    private let practiceQuestions = [
        "Which project is about packaging?",
        "Which project is about photography?",
        "What changed on the screen?",
        "What was the first answer?",
        "Which filter is selected?",
        "Which project is about brand identity?",
        "What changed here?",
        "What was my first question?",
        "Which filter is selected now?",
        "And now?",
        "How about now?",
        "What did I ask you first?",
    ]
    private var projectReplay: Bool { replay && practicePages != nil }
    private var turnCount: Int { projectReplay ? practiceQuestions.count : cards.count }
    private var spokenStep: Bool {
        useMic && (sustained ? (0..<turnCount).contains(step) : (step == 1 || (conversation && step == 3)))
    }
    private var question: String {
        if projectReplay && practiceQuestions.indices.contains(step) { return practiceQuestions[step] }
        if sustained { return questions[step % questions.count] }
        if conversation && step == 3 { return "Compare this screen with the previous one." }
        return "What changed on the screen?"
    }
    private let started = ProcessInfo.processInfo.systemUptime
    private var now: Double { ProcessInfo.processInfo.systemUptime - started }
    private var session: ClientSession?
    private var step = -1
    private var submitted: Double?
    private var firstReply = false
    private var sawPreview = false
    private var watching = false
    private var watchStart: Double?
    private var followStart: Double?
    private var followCount = 0
    private let checkResume = CommandLine.arguments.contains("--check-resume")
    private var resumedCheck = false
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
    private var cueStartIndex = 0
    private var accepted = false
    private var matches = 0
    private var variants = 0
    private var errors = 0
    private var frames = 0
    private var cards: [[Int]] {
        if sustained {
            let first = [[284], [284], [438,762], [762], [762], [375]]
            guard extended || longReplay else { return first }
            let short = first + [[516], [516], [937,246], [246], [246], [831]]
            guard longReplay else { return short }
            // Cross the twelve-exchange window twice without resetting Live.
            return short + [[913], [913], [302,685], [685], [685], [491],
                            [638], [638], [842,359], [359], [359], [721]]
        }
        return [[284], [438,762], [591,762], [762,438], [225,375], [410,762,230]]
    }

    static func run(modelName: String, microphone: Bool) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let test = LocalLiveBenchmark()
        let args = CommandLine.arguments
        if (test.extended || test.longReplay) && (!test.sustained || !test.replay) {
            test.log("Extended runs require --sustained --replay-fixtures.")
            exit(2)
        }
        if test.replay && (microphone || !test.sustained || !args.contains("--spoken-fixtures")) {
            test.log("Replay requires --sustained and --spoken-fixtures DIR without --microphone.")
            exit(2)
        }
        if test.sustained && (!(microphone || test.replay) || test.conversation || args.contains("--comparison-variants")) {
            test.log("Use --sustained with --microphone and no conversation variants.")
            exit(2)
        }
        if let index = args.firstIndex(of: "--practice-pages") {
            guard index + 1 < args.count, !microphone, !test.windowCapture, !args.contains("--check-watch"),
                  !(test.replay && (test.checkResume || test.longReplay || test.extended || args.contains("--check-follow")))
            else { test.log("Practice pages require a directory and no mic, window capture or label watch"); exit(2) }
            test.practicePages = URL(fileURLWithPath: args[index+1], isDirectory: true)
        }
        if test.checkResume && test.practicePages == nil {
            test.log("Use --check-resume with --practice-pages DIR.")
            exit(2)
        }
        test.useMic = microphone || test.replay
        if test.replay { test.log("Fixture audio replay. No microphone.") }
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
        cuePlayer?.stop()
        if let reads = session?.guideReadCount { log("Guide full-utterance passes=\(reads)") }
        session?.stopLive()
        session?.close()
        brain.stop()
        engine.stopSync()
        try? FileManager.default.removeItem(at: brain.logURL)
        if sustained {
            log(String(format: "sustained exact=%d/%d longest PCM gap=%.3fs", matches, turnCount, maxGap))
            if !onsetSamples.isEmpty {
                let sorted = onsetSamples.sorted()
                let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
                log(String(format: "cue end to playback median=%.3fs samples=%d", median, sorted.count))
            }
        }
        log("end code=\(code) errors=\(errors) mic_match=\(!replay && matches == (sustained ? turnCount : conversation ? 2 : 1)) variants=\(variants) frames=\(frames)")
        exit(code)
    }

    private func load(_ name: String) {
        brain.logURL = FileManager.default.temporaryDirectory.appendingPathComponent("vs-\(UUID().uuidString).log")
        DispatchQueue.main.asyncAfter(deadline: .now() + (longReplay ? 600 : 300)) { self.log("timeout"); self.finish(10) }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              AppleOnDeviceSpeech().supportsOnDevice(Locale(identifier: "en-US")),
              replay || !useMic || MicStreamer.permission == .authorized else {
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
            let speaker = Speech.make(SpeechSettings(enabled: true), openAIKey: { nil })
            let silent = replay && CommandLine.arguments.contains("--silent-replay")
            if let neural = speaker as? NeuralSpeech {
                neural.silentReplay = silent
                log(silent ? "neural voice selected, silent replay" : "neural voice selected")
                neural.predictionMatched = { [weak self] in self?.log("prepared speech matched final") }
                neural.playback = { [weak self] playing in
                    guard let self else { return }
                    if playing {
                        if !self.playbackBegan, let cueEnded = self.cueEnded {
                            let delay = self.now - cueEnded
                            self.onsetSamples.append(delay)
                            self.log(String(format: "cue end to playback +%.3fs", delay))
                        }
                        self.playbackBegan = true
                        self.log("synthesizer started")
                    } else {
                        self.pendingLines = max(0, self.pendingLines - 1)
                        self.log("synthesizer finished")
                    }
                }
                neural.fallbackUsed = { [weak self] in self?.log("neural speech failed"); self?.finish(13) }
            } else {
                if silent { log("Silent replay requires the bundled neural voice"); finish(13); return }
                (speaker as? SystemSpeech)?.observeBenchmarkPlayback(self)
            }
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
            else { self.afterWatch() }
        }
        client.events.localWatch = { name in self.watching = name != nil }
        client.events.localPreview = { text in
            if !self.firstPreview && !text.isEmpty { self.firstPreview = true; self.log("speech partial") }
        }
        client.events.localReading = { text in
            if !text.isEmpty, let start = self.followStart ?? self.submitted {
                self.log(String(format: "quick read +%.3fs ", self.now - start) + text)
            }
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
            if let start = self.followStart {
                let elapsed = self.now - start
                self.followStart = nil
                self.log(String(format: "follow caption +%.3fs ", elapsed) + String(line.prefix(320)))
                let caption = line.lowercased()
                if self.resumedCheck {
                    // A real caption after the answer demonstrates that the
                    // new subscription made it through the service too.
                    let ok = caption.contains("star") && caption.contains("bluebird")
                    self.log("follow_resume_check=\(ok)")
                    if !ok { self.errors += 1 }
                    self.session?.setScreenFollowing(false)
                    DispatchQueue.main.asyncAfter(deadline: .now()+0.5) { self.next() }
                    return
                }
                let matched: Bool
                if self.practicePages != nil {
                    matched = self.followCount == 0 ? caption.contains("star") :
                        ["orchard", "three", "3 projects", "all projects"].contains(where: { caption.contains($0) })
                } else {
                    matched = line.contains(self.followCount == 0 ? "762" : "946")
                }
                self.log("follow_keyword_check=\(matched)")
                if !matched { self.errors += 1 }
                self.followCount += 1
                if self.followCount == 1 {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        guard await self.followFrame(2) else { self.finish(9); return }
                        self.followStart = self.now
                    }
                } else {
                    self.session?.setScreenFollowing(false)
                    self.log("follow complete without planner task")
                    DispatchQueue.main.asyncAfter(deadline: .now()+0.5) { self.next() }
                }
                return
            }
            if self.step == -1 {
                guard let start = self.watchStart, line.contains("675"), !self.watching else { self.finish(11); return }
                self.log(String(format: "watch matched +%.3fs with no task", self.now - start))
                self.watchStart = nil
                DispatchQueue.main.asyncAfter(deadline: .now()+0.3) { self.afterWatch() }
                return
            }
            guard let start = self.submitted else { return }
            self.firstReply = true
            self.reply += " " + line
            if self.spokenStep { self.pendingLines += 1 }
            self.log(String(format: "reply +%.3fs ", self.now-start) + String(line.prefix(350)))
        }
        client.events.localAnswerCompleted = {
            guard self.submitted != nil, self.sustained else { return }
            self.log("local history reply")
            // Apply the same content checks as a planner reply. A missing
            // observation still fails even if the app explained why.
            self.completeTurn(done: true)
        }
        client.events.task = { task in
            if self.step == -1 { self.log("unexpected planner task while watching"); self.finish(11); return }
            self.log("task \(task.state)")
            guard ["done", "stopped", "failed"].contains(task.state), self.submitted != nil else { return }
            self.completeTurn(done: task.state == "done")
        }
        client.start()
    }

    private func completeTurn(done: Bool) {
        let digits = self.reply.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let correct: Bool
        let line = self.reply.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["$say ", "$answer ", "§say ", "§answer "].contains(where: line.hasPrefix) {
            self.log("unexpected speech label")
            correct = false
        } else if self.projectReplay {
            correct = self.projectAnswerMatches()
        } else if self.practicePages != nil {
            let text = self.reply.lowercased()
            correct = self.step == 0 ? text.contains("orchard") :
                text.contains("bluebird") && text.contains("star")
        } else if self.sustained {
            // The second set changes values and direction without resetting
            // the conversation. First always refers to the original view.
            let index = self.step % self.questions.count
            switch index {
            case 1: correct = self.reply.lowercased().contains("blue")
            case 2: correct = digits.starts(with: self.cards[self.step])
            case 3: correct = digits.first == self.cards[self.step - 1].first
            case 4: correct = digits.first == self.cards.first?.first
            default: correct = digits.first == self.cards[self.step].first
            }
        } else if self.step == 4 {
            correct = digits.contains(150) && !self.reply.lowercased().contains("decreas")
        } else {
            let pair = self.cards[self.step]
            let delta = abs(pair.last! - pair[0])
            correct = digits == pair || (pair.count == 2 && digits == pair + [delta])
        }
        let check = self.sustained ? "conversation_check" :
            (self.practicePages == nil ? "numeric_check" : "practice_keyword_check")
        self.log("\(check)=\(correct)")
        if !done || !self.firstReply || !correct { self.errors += 1 }
        self.submitted = nil
        if self.checkResume && self.step == 0 {
            self.resumedCheck = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard await self.followFrame(1) else { self.finish(9); return }
                self.followStart = self.now
                try? await Task.sleep(nanoseconds: 35_000_000_000)
                if self.followStart != nil { self.log("follow did not resume"); self.finish(12) }
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now()+0.8) { self.next() }
        }
    }

    private func followFrame(_ index: Int) async -> Bool {
        if let practicePages {
            return practiceFrame(practicePages, name: index == 1 ? "after.png" : "before.png")
        }
        return await show([310, 762, 946][index])
    }

    private func afterWatch() {
        guard CommandLine.arguments.contains("--check-follow") else { next(); return }
        Task { @MainActor in
            guard await followFrame(0) else { finish(9); return }
            session?.sendText("Follow screen changes")
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard await followFrame(1) else { finish(9); return }
            followStart = now
            try? await Task.sleep(nanoseconds: 65_000_000_000)
            if followCount != 2 { log("follow timed out"); finish(12) }
        }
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
        if spokenStep && accepted && !playbackBegan { errors += 1 }
        step += 1
        reply = ""
        session?.speakLive = spokenStep
        firstReply = false
        sawPreview = false
        if let practicePages {
            if projectReplay {
                guard step < turnCount else { finish(errors == 0 ? 0 : 8); return }
                log("project trial \(step)")
                let views: [String]
                switch step {
                case 2: views = ["before.png", "after.png"]
                case 6: views = ["after.png", "before.png"]
                case 3...5, 9: views = ["after.png"]
                default: views = ["before.png"]
                }
                Task { @MainActor in
                    for (i, view) in views.enumerated() {
                        if i > 0 { try? await Task.sleep(nanoseconds: 350_000_000) }
                        guard !finished, practiceFrame(practicePages, name: view) else { finish(9); return }
                    }
                    listen()
                }
                return
            }
            guard step < 2 else { finish(errors == 0 ? 0 : 8); return }
            Task { @MainActor in await practice(practicePages) }
            return
        }
        guard step < cards.count else { finish(errors == 0 ? 0 : 8); return }
        log("trial \(step) \(cards[step])")
        if !sustained && step >= 2 { session?.muteLocalLive(!spokenStep) }
        Task { @MainActor in
            for (index, card) in cards[step].enumerated() {
                if index > 0 { try? await Task.sleep(nanoseconds: 330_000_000) }
                guard await show(card) else { finish(9); return }
            }
            if spokenStep { listen() } else { typePrompt() }
        }
    }

    // The test uses known renders. Only the scorer sees the answer key.
    // Reject ambiguous lists on a question asking for a single project.
    private func projectAnswerMatches() -> Bool {
        let text = reply.lowercased()
        let names = ["bluebird", "orchard", "summit"].filter { text.contains($0) }
        switch step {
        case 0, 3: return names == ["orchard"]
        case 1: return names == ["summit"]
        case 2: return text.contains("bluebird") && text.contains("star")
        case 4, 9: return text.contains("starred") && !text.contains("unstarred") && !text.contains("all projects")
        case 8, 10: return text.contains("all projects") && !text.contains("starred")
        case 5: return names == ["bluebird"]
        case 6: return text.contains("all projects") || (text.contains("orchard") && text.contains("summit"))
        case 7, 11: return text.contains("packaging")
        default: return false
        }
    }

    private func practiceFrame(_ directory: URL, name: String) -> Bool {
        let path = directory.appendingPathComponent(name)
        guard let size = try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size < 4_000_000, let data = try? Data(contentsOf: path),
              let image = NSBitmapImageRep(data: data), image.pixelsWide == 1024, image.pixelsHigh == 810,
              let jpeg = image.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        else { log("Missing or invalid practice image"); return false }
        session?.benchmarkFrame(jpeg, width: 1024, height: 810)
        return true
    }

    /// Two offline renders of the practice desk, at the same viewport.
    /// No browser automation, input monitoring or capture in this process.
    private func practice(_ directory: URL) async {
        log("practice trial \(step)")
        for name in (step == 0 ? ["before.png"] : ["before.png", "after.png"]) {
            guard practiceFrame(directory, name: name) else { finish(9); return }
            if step == 1 && name == "before.png" { try? await Task.sleep(nanoseconds: 350_000_000) }
        }
        if checkResume && step == 0 {
            session?.setScreenFollowing(true, throughQuestions: true)
            try? await Task.sleep(nanoseconds: 500_000_000)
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
        ([762, 246, 685, 359].contains(value) ? NSColor.systemOrange : NSColor.systemBlue).setFill()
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
        cuePlayer?.stop()
        cuePlayer = nil
        cue = Process()
        let currentStep = step
        accepted = false
        firstPreview = false
        playbackBegan = false
        cueEnded = nil
        if replay {
            Task { @MainActor in await self.replayAudio(currentStep) }
            return
        }
        if !mic.running {
            levels.removeAll()
            peak = -100
            lastSound = 0
            mic.onDiscontinuity = { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.mic.running, self.sustained || self.step == currentStep else { return }
                    self.log("input timeline reset")
                    self.session?.localInputDiscontinuity()
                }
            }
            mic.onChunk = { [weak self] data in
                let capturedAt = ProcessInfo.processInfo.systemUptime
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.sustained || self.step == currentStep else { return }
                    self.audio(data, capturedAt: capturedAt)
                }
            }
            mic.filterRumble = true
            mic.processVoice = CommandLine.arguments.contains("--voice-processing")
            do { try mic.start() } catch { log("microphone failed"); fallback(); return }
            log("microphone started fast=\(fast)")
        }
        heartbeat(currentStep)
        DispatchQueue.main.asyncAfter(deadline: .now()+0.45) {
            guard self.mic.running, self.step == currentStep else { return }
            let args = CommandLine.arguments
            if self.sustained, let i = args.firstIndex(of: "--spoken-fixtures"), i + 1 < args.count {
                let folder = URL(fileURLWithPath: args[i+1], isDirectory: true)
                let prompt = folder.appendingPathComponent("prompt" + String(currentStep) + ".wav")
                guard FileManager.default.isReadableFile(atPath: prompt.path) else { self.finish(9); return }
                if args.contains("--boost-cues") {
                    self.cue.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
                    self.cue.arguments = ["-v", "2", prompt.path]
                } else {
                    guard let player = try? AVAudioPlayer(contentsOf: prompt),
                          player.duration > 0, player.duration <= 5, player.prepareToPlay()
                    else { self.finish(9); return }
                    self.cuePlayer = player
                }
            } else {
                self.cue.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                self.cue.arguments = ["-v","Samantha","-r","175", self.question]
            }
            let ended = {
                guard self.step == currentStep, !self.finished else { return }
                if self.cueEnded == nil { self.cueEnded = self.now }
                self.log("cue ended")
                if self.sustained, self.levels.count > self.cueStartIndex {
                    let db = self.levels[self.cueStartIndex...].sorted()
                    self.log("cue dBFS p10/p50/p90/max \(db[db.count/10]) \(db[db.count/2]) \(db[9*db.count/10]) \(db.last!)")
                }
            }
            self.cueStartIndex = self.levels.count
            self.expectingCue = true
            if self.levels.count >= 8 {
                let ambient = self.levels.suffix(8).sorted()
                self.log("pre-cue median dBFS \(ambient[4])")
            }
            self.log("cue started")
            if let player = self.cuePlayer {
                // Use scheduled audio time. afplay process teardown used to
                // shift the start of the latency measurement well past speech.
                let anchor = self.now
                let target = player.deviceCurrentTime + 0.1
                guard player.play(atTime: target) else { self.finish(9); return }
                self.cueEnded = anchor + 0.1 + player.duration
                DispatchQueue.main.asyncAfter(deadline: .now()+0.1+player.duration, execute: ended)
            } else {
                self.cue.terminationHandler = { _ in DispatchQueue.main.async(execute: ended) }
                do { try self.cue.run() } catch { self.fallback() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+8.0) {
            if self.mic.running && self.step == currentStep && !self.accepted { self.fallback() }
        }
    }

    /// Fixed 24 kHz mono fixtures isolate the recognizer from room noise.
    /// The normal dictation path and exact transcript allowlist still apply.
    private func replayAudio(_ index: Int) async {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--spoken-fixtures"), i + 1 < args.count else { finish(2); return }
        let fileIndex = longReplay || projectReplay ? index : index % questions.count
        let url = URL(fileURLWithPath: args[i+1], isDirectory: true).appendingPathComponent("prompt\(fileIndex).wav")
        guard let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true),
              file.processingFormat.sampleRate == 24000, file.processingFormat.channelCount == 1,
              (1...120000).contains(file.length),
              let audio = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: audio)) != nil, let samples = audio.int16ChannelData?[0] else { finish(9); return }
        var filter = SpeechHighPass()
        var signal = Array(UnsafeBufferPointer(start: samples, count: Int(audio.frameLength)))
        if args.contains("--soft-endings") {
            // Fixed end-of-phrase fade, independent of the words, replay
            // speaker and expected answer. Leave timing and pauses intact.
            let span = max(1, signal.count / 2)
            for i in signal.indices {
                let fraction = Double(min(span, signal.count - i)) / Double(span)
                let gain = 0.04 + 0.28 * fraction
                signal[i] = Int16((Double(signal[i]) * gain).rounded())
            }
            log("Added deterministic soft ending")
        }
        var input = [Int16](repeating: 0, count: 12000) + signal + [Int16](repeating: 0, count: 72000)
        if args.contains("--room-noise") {
            // Fixed hardware-independent challenge. The expected transcript
            // is never used for synthesis or passed to speech recognition.
            var seed = UInt64(index + 11)
            for i in input.indices {
                seed = seed &* 6364136223846793005 &+ 1
                let t = Double(i) / 24000
                let hum = 620 * sin(2 * Double.pi * 293 * t) + 390 * sin(2 * Double.pi * 586 * t)
                let noise = Double(Int(seed >> 48) - 32768) / 135
                input[i] = Int16(clamping: Int((Double(input[i]) * 0.21 + hum + noise).rounded()))
            }
            log("Added deterministic room noise")
        }
        filter.process(&input)
        if !args.contains("--unfiltered-replay") { SpeechNoiseReducer()?.process(&input) }
        var chunker = PCMChunker()
        let chunks = chunker.push(input)
        expectingCue = true
        for (i, chunk) in chunks.enumerated() {
            guard step == index, !finished, !accepted else { return }
            if cueEnded == nil && (i + 1) * 960 >= signal.count + 12000 {
                cueEnded = now
                log("fixture cue ended")
            }
            seq &+= 1
            session?.localLiveAudio(chunk, seq: seq)
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        if step == index && !accepted && !finished {
            // Discard any delayed recognizer callbacks before the next cue.
            // Count every miss even when the first question was not heard.
            session?.muteLocalLive(true)
            session?.muteLocalLive(false)
            fallback()
        }
    }

    // Repeat the current image at the same idle cadence as ScreenCaptureKit.
    // The earlier one is sent only once, before the spoken question starts.
    private func heartbeat(_ currentStep: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now()+1) {
            guard self.mic.running, self.step == currentStep else { return }
            guard let jpeg = self.currentJPEG else { return }
            self.session?.benchmarkFrame(jpeg, width: 512, height: 288)
            self.heartbeat(currentStep)
        }
    }

    private func audio(_ data: Data, capturedAt: TimeInterval) {
        guard mic.running else { return }
        if let lastChunk { maxGap = max(maxGap, now - lastChunk) }
        lastChunk = now
        let rms = data.withUnsafeBytes { AudioLevel.rms(Array($0.bindMemory(to: Int16.self))) }
        let db = 20 * log10(max(0.00001,rms))
        levels.append(Int(db.rounded()))
        peak = max(peak,db)
        if db > -45 { lastSound = now }
        seq &+= 1
        let wasRecording = session?.detectingSpeech
        session?.localLiveAudio(data, seq: seq, capturedAt: capturedAt)
        if let active = session?.detectingSpeech, active != wasRecording {
            log(active ? "speech onset" : "speech endpoint")
        }
    }

    private func stopMic() {
        guard mic.running else { return }
        mic.stop()
        mic.onChunk = nil
        mic.onDiscontinuity = nil
        if !levels.isEmpty {
            let sorted = levels.sorted()
            log("level percentiles (10,50,90) in dBFS: \([1,5,9].map { sorted[sorted.count * $0 / 10] })")
        }
        log(String(format: "microphone stopped chunks=%d peak=%.1fdBFS last_active=%.3fs",seq,peak,lastSound))
    }

    private func accept(_ text: String) -> Bool {
        guard mic.running || replay, spokenStep, !accepted, expectingCue else {
            if sustained { log("unprompted recognition blocked"); errors += 1 }
            return false
        }
        let trim = CharacterSet(charactersIn: " .?!")
        let sentence = text.lowercased().trimmingCharacters(in: trim)
        let words = sentence.split(separator: " ")
        let expected = question.lowercased().trimmingCharacters(in: trim).split(separator: " ")
        let matching = zip(words, expected).filter { $0 == $1 }.count
        log("recognition finalized words=\(words.count) matching_positions=\(matching)")
        if words != expected {
            // Report positions in the fixed cue only. Never log the room transcript.
            let misses = expected.indices.filter { !words.indices.contains($0) || words[$0] != expected[$0] }
            log("unmatched cue positions (zero-based) \(misses)")
            // The optional routing check accepts only these two complete,
            // read-only requests. Report them separately from exact matches.
            guard step == 3, CommandLine.arguments.contains("--comparison-variants"),
                  ["compare the screen with the previous one", "compare my screen with the previous one"]
                      .contains(sentence) else { return false }
            variants += 1
            log("spoken comparison variant")
        } else {
            matches += 1
            log("spoken exact match")
        }
        accepted = true
        expectingCue = false
        if !sustained { stopMic() }
        submitted = now
        return true
    }

    private func fallback() {
        expectingCue = false
        if sustained {
            log("speech miss, no keyboard retry")
            errors += 1
            guard mic.running || replay else { finish(8); return }
            DispatchQueue.main.asyncAfter(deadline: .now()+0.6) { self.next() }
            return
        }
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
