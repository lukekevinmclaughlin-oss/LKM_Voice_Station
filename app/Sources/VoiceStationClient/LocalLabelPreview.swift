import Foundation
import Vision
import VoiceStationCore

/// Temporary, noninteractive feedback for a Local Live location question.
/// Only the next screen frame already approved for the session is eligible.
/// No additional capture, transcript submission, pointer motion or AX input.
final class LocalLabelPreview {
    typealias Scan = (Data, String, @escaping (CGRect?) -> Void) -> Void
    private static let queue = DispatchQueue(label: "voice_station.local.label", qos: .userInitiated)
    private let scan: Scan
    private var revision = 0
    private var label: String?
    private var deadline: Double = 0
    private var scanning = false
    private var scanID = 0
    private var nextScan = 0.0
    private var watchScope: Mapping?
    private var completion: ((WatchResult) -> Void)?
    enum WatchResult { case found, expired, cancelled }
    var watching: Bool { completion != nil }
    private var mapping: Mapping?
    private var inkID: UUID?
    private weak var model: BuddyModel?

    init(scan: @escaping Scan = LocalLabelPreview.recognize) { self.scan = scan }

    /// Keep a narrow vocabulary. An ambiguous instruction belongs to the planner.
    static func target(_ text: String) -> String? {
        guard text.utf8.count <= 200, !text.contains(where: \.isNewline) else { return nil }
        var words = text.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".?!")))
        for prefix in ["can you ", "could you ", "please "] where words.hasPrefix(prefix) {
            words.removeFirst(prefix.count)
        }
        let prefixes = ["where is ", "where's ", "where do i find ", "where can i find ",
                        "show me where to find ", "point to ", "point at ", "point out "]
        guard let prefix = prefixes.first(where: { words.hasPrefix($0) }) else { return nil }
        words.removeFirst(prefix.count)
        if words.hasPrefix("the ") { words.removeFirst(4) }
        let suffixes = [" button", " tab", " field", " menu", " link", " checkbox", " please"]
        for suffix in suffixes.reversed() where words.hasSuffix(suffix) { words.removeLast(suffix.count) }
        let name = normalized(words)
        let parts = name.split(separator: " ")
        guard (2...48).contains(name.count), parts.count <= 6,
              !parts.contains(where: { ["and", "then", "or", "instead", "it", "that", "this"].contains($0) })
        else { return nil }
        return name
    }

    static func watchTarget(_ text: String) -> String? {
        guard text.utf8.count <= 200, !text.contains(where: \.isNewline) else { return nil }
        var words = text.lowercased().trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".?!")))
        for prefix in ["can you ", "could you ", "please "] where words.hasPrefix(prefix) {
            words.removeFirst(prefix.count)
        }
        if words.hasPrefix("watch for ") {
            words.removeFirst("watch for ".count)
        } else if let prefix = ["tell me when ", "let me know when ", "notify me when "].first(where: words.hasPrefix),
                  words.hasSuffix(" appears") {
            words.removeFirst(prefix.count)
            words.removeLast(" appears".count)
        } else { return nil }
        return target("where is " + words)
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
            .lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Vision's bounding boxes are normalized with a bottom-left origin.
    static func match(_ results: [(text: String, confidence: Float, bounds: CGRect)], label: String) -> CGRect? {
        let matches = results.filter { normalized($0.text) == label }
        guard matches.count == 1, let hit = matches.first, hit.confidence >= 0.5,
              CGRect(x: 0, y: 0, width: 1, height: 1).contains(hit.bounds),
              hit.bounds.width > 0, hit.bounds.height > 0 else { return nil }
        return CGRect(x: hit.bounds.minX, y: 1 - hit.bounds.maxY, width: hit.bounds.width, height: hit.bounds.height)
    }

    static func read(_ bytes: Data, label: String) -> CGRect? {
        let request = VNRecognizeTextRequest()
        // The fast engine can return 0.5 for every line. Require one
        // complete, exact label and reject duplicates even at lower confidence.
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(data: bytes, options: [:]).perform([request])
        } catch { return nil }
        return match((request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first else { return nil }
            return (text.string, text.confidence, observation.boundingBox)
        }, label: label)
    }

    private static func recognize(_ bytes: Data, label: String, done: @escaping (CGRect?) -> Void) {
        queue.async {
            let rect = autoreleasepool { read(bytes, label: label) }
            DispatchQueue.main.async { done(rect) }
        }
    }

    // All state changes run on the main queue. A superseded scan can finish,
    // but its pixels and results never carry into the next request.
    func update(_ text: String, now: Double) {
        guard !watching else { return }  // a tentative caption is not a new task
        let target = Self.target(text)
        if target == label && now < deadline { return }
        cancel()
        label = target
        deadline = now + 2.5
    }

    /// Only shared frames are scanned. The timer also clears a watch if
    /// capture stalls, and no screenshot is kept between attempts.
    func watch(_ name: String, now: Double, completion: @escaping (WatchResult) -> Void) {
        cancel()
        label = name
        deadline = now + 45
        self.completion = completion
        let token = revision
        DispatchQueue.main.asyncAfter(deadline: .now()+45) { [weak self] in
            guard let self, self.revision == token, self.watching else { return }
            self.cancel(.expired)
        }
    }

    func cancel(_ reason: WatchResult = .cancelled) {
        let done = completion
        completion = nil
        watchScope = nil
        nextScan = 0
        revision &+= 1
        scanID &+= 1
        label = nil
        mapping = nil
        if let inkID { model?.ink.removeAll { $0.id == inkID } }
        inkID = nil
        done?(reason)
    }

    func offer(_ frame: CapturedFrame, now: @escaping () -> Double,
               render: @escaping (CGRect) -> (BuddyModel, BuddyModel.Ink)?) {
        guard let label else { return }
        let time = now()
        guard time < deadline else { cancel(.expired); return }
        let map = frame.mapping
        if let scope = watchScope, scope != map { cancel(); return }
        if watching { watchScope = map }
        if let mapping {
            if frame.mapping == mapping && frame.changedRect == [] { return }
            guard watching else { cancel(); return }
            // Invalidate a scan even if rate limiting defers its replacement.
            scanID &+= 1
            self.mapping = nil
        }
        let captured = frame.captured ?? frame.ts
        guard !scanning, time >= nextScan, time - captured < 1.25 else { return }
        let token = revision
        scanID &+= 1
        let attempt = scanID
        mapping = map
        scanning = true
        if watching { nextScan = time + 0.28 }
        scan(frame.jpeg, label) { [weak self] result in
            guard let self else { return }
            self.scanning = false
            guard self.revision == token, self.scanID == attempt else { return }
            let finished = now()
            guard finished < self.deadline else { self.cancel(.expired); return }
            guard finished - captured < 1.25 else { self.mapping = nil; return }
            guard let result else { return }
            let display = map.display
            let rect = CGRect(x: display.x + result.minX * display.widthPt,
                              y: display.y + result.minY * display.heightPt,
                              width: result.width * display.widthPt, height: result.height * display.heightPt)
            guard let (model, mark) = render(rect) else { self.cancel(); return }
            let notify = self.completion
            self.completion = nil
            self.watchScope = nil
            self.model = model
            self.inkID = mark.id
            model.draw(mark)
            notify?(.found)
        }
    }
}
