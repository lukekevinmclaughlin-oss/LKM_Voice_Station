import AppKit
import VoiceStationClient
import VoiceStationCore

// voice-station-client: headless Voice Station client. Same stack as the app, no menu-bar UI.
//
//   voice-station-client connect [--brain URL] [--mode background|dry-run|drive|guide] [--target-app NAME] [--capture screen|app]
//               [--confirmations on|off] [--fps 4] [--text "task"] [--overlay] [--drive-consent] [--once SECONDS]
//               [--tts system|openai|off]
//               [--live [--live-provider gemini-live:gemini-4-live] [--speak]]
//   voice-station-client sidecar [--brain URL] [--owner-token-env NAME] [--mode ...] [--capture ...] [--target-app NAME]
//               [--listen-mode wake_phrase|open_mic|push_to_talk|live] [--wake-phrase "Hey Voice Station"]
//               [--auto-allow] [--tts system|openai|off] [--overlay] [--host-app NAME] [--host-chat-delegate]
//   voice-station-client act [--mode ...] [--target-app NAME] LINE...      run lines locally (no brain)
//   voice-station-client ax --app NAME [--depth N]                         print the AX tree
//   voice-station-client locate --app NAME --id IDENT [--in-app-frame] [--rect]   element center (or x y w h) in frame pixels
//   voice-station-client read --app NAME --id IDENT                        element value or title
//   voice-station-client elements --app NAME [--mode ...] [LINE...]        the element table; run `press #N` lines on it
//   voice-station-client overlay-demo [--seconds N] [--state all|...]      show the overlay states
//   voice-station-client draw-shots --fixture PNG [--fixture-dark PNG] --out DIR   render every drawing offscreen
//   voice-station-client doctor                                            permissions and displays
//   voice-station-client update check|install|brain|rollback --app APP [--profile DIR] [--python PY]   built-in updates, no UI

struct Args {
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    init(_ argv: [String]) {
        var i = 0
        let flagNames: Set<String> = [
            "overlay", "drive-consent", "json", "no-capture", "help", "no-ax", "sheet",
            "in-app-frame", "full-display", "live", "speak", "rect",
            "auto-allow", "host-chat-delegate",
        ]
        while i < argv.count {
            let a = argv[i]
            if a == "-h" {
                flags.insert("help")
            } else if a.hasPrefix("--") {
                let key = String(a.dropFirst(2))
                if let eq = key.firstIndex(of: "=") {
                    options[String(key[..<eq])] = String(key[key.index(after: eq)...])
                } else if flagNames.contains(key) {
                    flags.insert(key)
                } else if i + 1 < argv.count {
                    options[key] = argv[i + 1]
                    i += 1
                } else {
                    flags.insert(key)
                }
            } else {
                positional.append(a)
            }
            i += 1
        }
    }

    func mode(default d: InputMode = .dryRun) -> InputMode {
        guard let m = options["mode"] else { return d }
        guard let mode = InputMode(rawValue: m) else { fail("unknown mode '\(m)' (dry-run|background|drive|guide)") }
        return mode
    }

    var app: String? { options["app"] ?? options["target-app"] }

    func boolFlag(_ name: String) -> Bool? {
        if let v = options[name]?.lowercased() {
            if ["1", "true", "yes", "on"].contains(v) { return true }
            if ["0", "false", "no", "off"].contains(v) { return false }
            fail("expected boolean for --\(name), got '\(v)'")
        }
        return flags.contains(name) ? true : nil
    }
}

let usage = """
usage: voice-station-client <command> [options]
  connect       stream to a brain and execute its commands
  sidecar       run JSON-lines stdin/stdout sidecar for an embedding host app
  act           run command lines locally, no brain
  ax            print an app's accessibility tree
  locate        print an element's center in frame pixels
  read          print an element's value
  elements      print the element table the client sends; act on it by id
  overlay-demo  show the overlay states (companion, bubble, pill, ink)
  draw-shots    render every drawing over FixtureApp offscreen (PNG files)
  doctor       check permissions and displays
  update       check, download, install or roll back an update
"""

var argv = Array(CommandLine.arguments.dropFirst())
guard let sub = argv.first else {
    print(usage)
    exit(2)
}
argv.removeFirst()
let args = Args(argv)

switch sub {
case "ax":
    guard let app = args.app else { fail("ax needs --app") }
    Probe.dump(app: app, depth: Int(args.options["depth"] ?? "12") ?? 12)
case "locate":
    guard let app = args.app, let id = args.options["id"] else { fail("locate needs --app and --id") }
    let appFrame = args.flags.contains("in-app-frame")
    if args.flags.contains("rect") {
        let r = Probe.locateRect(app: app, id: id, appFrame: appFrame)
        print("\(r.x) \(r.y) \(r.w) \(r.h)")
    } else {
        let r = Probe.locate(app: app, id: id, appFrame: appFrame)
        print("\(r.x) \(r.y)")
    }
case "read":
    guard let app = args.app, let id = args.options["id"] else { fail("read needs --app and --id") }
    print(Probe.read(app: app, id: id))
case "act":
    if args.positional.isEmpty { fail("act needs at least one command line") }
    let mode = args.mode()
    if mode == .drive { fail("act refuses drive mode; use the app with explicit consent") }
    Probe.act(lines: args.positional, mode: mode, app: args.app, preferAX: !args.flags.contains("no-ax"))
case "hit":
    // voice-station-client hit --app NAME X Y (frame pixels): what AX sees at a point.
    guard let app = args.app, args.positional.count == 2, let x = Double(args.positional[0]), let y = Double(args.positional[1]) else {
        fail("hit needs --app NAME X Y")
    }
    let root = AXNode.application(pid: Probe.app(app).processIdentifier)
    let g = Displays.mapping(for: Displays.main).toGlobal(x, y)
    let p = CGPoint(x: g.x, y: g.y)
    print("global \(Probe.fmt(p))")
    print("hit test: \(root.element(at: p)?.description ?? "nil")")
    if let n = root.elementOrDeepest(at: p) {
        print("refined:  \(n.description) actions=\(n.actions) focusSettable=\(n.isSettable(kAXFocusedAttribute))")
    }
case "elements":
    // voice-station-client elements --app NAME [--mode dry-run|background] ['press #2' ...]
    guard let app = args.app else { fail("elements needs --app") }
    let mode = args.mode()
    if mode == .drive { fail("elements refuses drive mode") }
    Probe.elements(app: app, lines: args.positional, mode: mode)
case "doctor":
    Doctor.run()
case "connect":
    Connect.run(args)
case "sidecar":
    Sidecar.run(args)
case "overlay-demo":
    OverlayDemo.run(args)
case "draw-shots":
    DrawShotsCommand.run(args)
case "update":
    UpdateCommand.run(args)
case "-h", "--help", "help":
    print(usage)
default:
    print(usage)
    exit(2)
}
