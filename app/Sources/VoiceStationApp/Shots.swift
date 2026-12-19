import AppKit
import VoiceStationClient
import VoiceStationCore
import SwiftUI

/// `VoiceStationApp --shot NAME`: render one window with sample data so the
/// design can be checked against the mock. No brain, no microphone, no prompts.
enum Shots {
    static var keep: [AnyObject] = []
    static let suite = "com.lkm.voice-station.shots"

    /// Sample settings go to a throwaway suite. They used to go to the user's
    /// own settings: a shot of the dry-run page left the real install on the
    /// Demo model, which plans and never acts.
    static func isolateSettings(store given: UserDefaults? = nil) {
        guard let store = given ?? UserDefaults(suiteName: suite) else { exit(2) }
        if given == nil { store.removePersistentDomain(forName: suite) }
        AppState.store = store
        HistoryStore.enabled = false
    }

    static func run(name: String, argv: [String]) {
        isolateSettings()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if let i = argv.firstIndex(of: "--theme"), i + 1 < argv.count {
            app.appearance = NSAppearance(named: argv[i + 1] == "dark" ? .darkAqua : .aqua)
        }
        let state = sample()
        let w: NSWindow
        switch name {
        case "popover", "popover-demo":
            if name == "popover-demo" {  // the Demo model with a Codex CLI signed in
                state.provider = "Demo"
                state.model = "demo"
                state.status = .off
                state.tasks = []
                state.chatgptSignIn = .chatgpt
                state.keyIsSaved = { _ in false }
            }
            let host = NSHostingView(rootView: PopoverView(state: state)
                .background(P.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.popover))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.popover).stroke(P.hairline, lineWidth: 0.5)))
            let size = host.fittingSize
            w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.contentView = host
        case _ where name == "onboarding" || name.hasPrefix("onboarding-"):
            // onboarding (agent), onboarding-share, -permissions, -voice, -practice (old names still work)
            let step = OnboardingRender.step(named: String(name.dropFirst("onboarding".count).drop { $0 == "-" }))
            w = AppWindows.make("onboarding", state: state)
            w.contentViewController = NSHostingController(rootView: OnboardingView(state: state, flow: .walked(to: step)))
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
        default:
            w = AppWindows.make(name, state: state)
        }
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.center()
        w.orderFrontRegardless()
        keep.append(w)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let mainH = CGDisplayBounds(CGMainDisplayID()).height
            let f = w.frame
            let s = String(format: "%.0f,%.0f,%.0f,%.0f", f.minX, mainH - f.maxY, f.width, f.height)
            // Window id for `screencapture -l` (captures only this window).
            if let i = argv.firstIndex(of: "--frame-file"), i + 1 < argv.count {
                try? String(w.windowNumber).write(toFile: argv[i + 1], atomically: true, encoding: .utf8)
            }
            print("window \(w.windowNumber) \(s)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { exit(0) }
        app.run()
    }

    /// Sample tasks shaped like the design mock. Never saved to disk.
    static func sample() -> AppState {
        let s = AppState.shared
        s.keyIsSaved = { _ in true }  // the sample has a working model: no Keychain read, no offer
        s.chatgptSignIn = .missing  // and the Codex CLI is never run for a shot
        s.status = .connected
        s.label = .waiting
        s.mode = .background
        let now = Date()
        func step(_ id: String, _ line: String, _ text: String, _ st: Step.Status, _ c: [Double], waited: Double? = nil) -> Step {
            var x = Step(id: id, line: line, text: text, status: st)
            if c.count == 6 { (x.see, x.send, x.think, x.act, x.app, x.check) = (c[0], c[1], c[2], c[3], c[4], c[5]) }
            x.waitedMs = waited
            return x
        }
        var current = TaskRecord(id: "9", title: "Search for Jev", state: "active", started: now.addingTimeInterval(-6), mode: "background")
        current.steps = [
            step("c1", "say \"search for Jev\"", "Heard \"search for Jev\"", .done, [120, 60, 520, 40, 80, 80]),
            step("c2", "click 712 116", "Clicked the search field", .done, [90, 40, 610, 60, 210, 130]),
            step("c3", "type \"Jev\"", "Typed \"Jev\"", .done, [80, 40, 430, 90, 120, 80]),
            step("c4", "click 852 116", "Press Search", .waiting, []),
            step("c5", "done \"Check the results\"", "Check the results", .todo, []),
        ]
        var t1 = TaskRecord(id: "8", title: "Search for Jev", state: "done", started: now.addingTimeInterval(-600), ended: now.addingTimeInterval(-591.6), mode: "background",
                            notes: ["Typed Jev in Directory and pressed Search after the 3 s confirm. One result, Jev Lindqvist."])
        t1.steps = [
            step("a1", "click 712 116", "Clicked the search field", .done, [90, 40, 610, 120, 180, 100]),
            step("a2", "type \"Jev\"", "Typed into the field", .done, [80, 40, 430, 90, 120, 80]),
            step("a3", "click 852 116", "Pressed Search", .done, [90, 40, 410, 3260, 120, 100], waited: 3000),
            step("a4", "check \"Results for Jev\"", "Confirmed one result", .done, [60, 30, 300, 0, 0, 70]),
        ]
        let t2 = TaskRecord(id: "7", title: "Rename the Q4 deck in Finder", state: "done", started: now.addingTimeInterval(-7200), ended: now.addingTimeInterval(-7186), mode: "background")
        let t3 = TaskRecord(id: "6", title: "Find the Kitehouse invoice in Mail", state: "done", started: now.addingTimeInterval(-14400), ended: now.addingTimeInterval(-14378), mode: "dry-run")
        let t4 = TaskRecord(id: "5", title: "Book Thursday 3 pm with Sam", state: "stopped", started: now.addingTimeInterval(-90000), ended: now.addingTimeInterval(-89991), mode: "background")
        s.tasks = [current, t1, t2, t3, t4]
        return s
    }

    /// Headless 2x PNG snapshots of Popover, Cloud & accounts, and Models & folders in Light and Manta Black Dark.
    @MainActor
    static func renderPanels(to dir: String) -> Bool {
        KeychainStore.service = "com.lkm.voice-station.panel-render"
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let out = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        isolateSettings()
        let state = sample()
        // Populate realistic sample connections & local models for visual verification
        if let orPreset = ProviderPreset.named("openrouter"),
           let antPreset = ProviderPreset.named("anthropic"),
           let lmPreset = ProviderPreset.named("lmstudio") {
            var c1 = ProviderConnection.from(preset: orPreset)
            c1.models = [ProviderModelInfo(id: "anthropic/claude-haiku-5.5", contextLength: 200_000, vision: true),
                         ProviderModelInfo(id: "google/gemini-2.5-flash", contextLength: 1_000_000, vision: true)]
            var c2 = ProviderConnection.from(preset: antPreset)
            c2.models = [ProviderModelInfo(id: "claude-sonnet-4-5", contextLength: 200_000, vision: true)]
            var c3 = ProviderConnection.from(preset: lmPreset)
            c3.models = [ProviderModelInfo(id: "qwen2.5-vl-7b-instruct", contextLength: 32_768, vision: true)]
            state.connections = [c1, c2, c3]
            state.activePlanner = .connection(connectionID: c1.id, modelID: "anthropic/claude-haiku-5.5")
        }
        let sampleMLX = LocalModelEntry(
            id: "mlx:/Users/demo/Models/Qwen2.5-VL-7B-Instruct-4bit",
            displayName: "Qwen2.5-VL-7B-Instruct-4bit",
            path: "/Users/demo/Models/Qwen2.5-VL-7B-Instruct-4bit",
            folderPath: "/Users/demo/Models/Qwen2.5-VL-7B-Instruct-4bit",
            format: .mlx, source: .custom, sizeBytes: 4_850_000_000, quantization: "4BIT", isVision: true
        )
        let sampleGGUF = LocalModelEntry(
            id: "gguf:/Users/demo/.ai-station-alpha/models/Llama-3.2-11B-Vision-Q4_K_M.gguf",
            displayName: "Llama-3.2-11B-Vision-Q4_K_M",
            path: "/Users/demo/.ai-station-alpha/models/Llama-3.2-11B-Vision-Q4_K_M.gguf",
            folderPath: "/Users/demo/.ai-station-alpha/models",
            format: .gguf, source: .aiStation, sizeBytes: 6_720_000_000, quantization: "Q4_K_M",
            isVision: true, mmprojPath: "/Users/demo/.ai-station-alpha/models/mmproj-f16.gguf"
        )
        state.localScan = LocalModelScanner.ScanResult(
            roots: [
                LocalModelRoot(path: "/Users/demo/Models/Qwen2.5-VL-7B-Instruct-4bit", source: .custom, exists: true, enabled: true, modelCount: 1),
                LocalModelRoot(path: "/Users/demo/.ai-station-alpha/models", source: .aiStation, exists: true, enabled: true, modelCount: 1),
                LocalModelRoot(path: "/Users/demo/.lmstudio/models", source: .lmStudio, exists: true, enabled: true, modelCount: 0),
            ],
            models: [sampleMLX, sampleGGUF]
        )

        func barSample(_ name: String, on: Bool, compact: Bool) -> (String, AnyView, CGSize) {
            let sample = AppState(store: state.defaults)
            sample.tasks = []
            sample.status = .connected
            sample.mode = .background
            sample.followCursor = name == "bar-follow"
            if name == "local-caption" {
                sample.localPreview = "Where do I change the font?"
            }
            sample.live = on
            if on {
                sample.liveStarted = Date()
                sample.overlay.model.setMicLevel(0.82)
                sample.overlay.model.advance(pointer: .zero)
            }
            let controller = StationBarController(state: sample)
            controller.expanded = !compact
            let size = BarPosition.center.frame(in: CGRect(x: 0, y: 0, width: 900, height: 600), expanded: !compact).size
            let view = StationBar(state: sample, controller: controller)
                .frame(width: size.width, height: size.height).shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                .padding(25).background(LinearGradient(colors: [.cyan.opacity(0.2), .indigo.opacity(0.15)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            return (name, AnyView(view), size)
        }
        let local = AppState(store: state.defaults)
        local.activePlanner = .connection(connectionID: state.connections.last?.id ?? "local", modelID: "qwen2.5-vl-7b-instruct")
        local.preferredInput = .live
        let items: [(String, AnyView, CGSize)] = [
            ("settings-local-live", AnyView(SettingsView(state: local, pane: .voice)), CGSize(width: 820, height: 640)),
            ("setup-sources", AnyView(OnboardingModelSources(state: state).environment(\.onboardingStatic, true)
                .padding(22).frame(width: 720).background(OB.surface)), CGSize(width: 720, height: 330)),
            barSample("bar", on: false, compact: false),
            barSample("bar-follow", on: false, compact: false),
            barSample("listening", on: true, compact: false),
            barSample("compact", on: true, compact: true),
            barSample("local-caption", on: true, compact: false),
            ("settings-general", AnyView(SettingsView(state: state)), CGSize(width: 820, height: 580)),
            ("settings-voice", AnyView(SettingsView(state: state, pane: .voice)), CGSize(width: 820, height: 580)),
            ("popover", AnyView(PopoverView(state: state)), CGSize(width: 360, height: 690)),
            ("settings-cloud", AnyView(SettingsView(state: state, pane: .cloud)), CGSize(width: 820, height: 580)),
            ("settings-local", AnyView(SettingsView(state: state, pane: .localModels)), CGSize(width: 820, height: 580)),
        ]
        var ok = true
        for (name, content, fallbackSize) in items {
            for scheme in [ColorScheme.dark, .light] {
                let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                app.appearance = appearance
                let host = NSHostingView(rootView: content.environment(\.colorScheme, scheme))
                host.appearance = appearance
                let fit = host.fittingSize
                let size = CGSize(width: fit.width > 10 ? fit.width : fallbackSize.width,
                                  height: fit.height > 10 ? fit.height : fallbackSize.height)
                host.setFrameSize(size)
                let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
                win.appearance = appearance
                win.contentView = host
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.08))
                host.layoutSubtreeIfNeeded()
                let bounds = host.bounds
                guard let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else {
                    ok = false
                    continue
                }
                host.cacheDisplay(in: bounds, to: rep)
                let file = out.appendingPathComponent("\(name)-\(scheme == .dark ? "dark" : "light").png")
                guard let png = rep.representation(using: .png, properties: [:]),
                      (try? png.write(to: file)) != nil else {
                    ok = false
                    continue
                }
                win.orderOut(nil)
                print(file.path)
            }
        }
        return ok
    }
}

struct VisualEffect: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
