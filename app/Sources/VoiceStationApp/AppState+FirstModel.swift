import Foundation
import VoiceStationClient
import VoiceStationCore
import SwiftUI

/// Initial suggestions can use saved API keys and a local Ollama model.
/// Desktop account integrations are opt-in from Settings.
extension AppState {
    func pickFirstModel(then done: @escaping () -> Void) {
        guard providerPickedForMe else { done(); return }
        let fromKeys = ModelChoice.firstWorking(keySaved: keyIsSaved, chatgpt: .unchecked, ollamaModels: [])
        applyFirstModel(fromKeys)
        guard ModelChoice.mayImprove(provider: provider) else { done(); return }
        listOllamaModels { [weak self] models in
            if let self, self.providerPickedForMe {
                self.applyFirstModel(ModelChoice.firstWorking(keySaved: self.keyIsSaved, chatgpt: .unchecked,
                                                              ollamaModels: models))
            }
            done()
        }
    }

    /// Settings left by an install from before the first-model pick (which
    /// saved the provider only when it changed). Only a fresh install with
    /// none of them gets the pick.
    static func existingInstall(_ d: UserDefaults) -> Bool {
        d.bool(forKey: "onboarded") || ["model", "disclosureRecipients", "disclosureAccepted"].contains { d.object(forKey: $0) != nil }
    }

    func applyFirstModel(_ pick: (provider: String, model: String)) {
        guard pick.provider != provider || pick.model != model else { return }
        pickingFirstModel = true
        provider = pick.provider
        model = pick.model
        pickingFirstModel = false
        applyBrainSettings()  // before the consent this only stops a brain; never sends
    }

    /// GET <base>/models on Ollama's OpenAI-compatible API, only when it runs
    /// on this Mac, with no proxy and a 1 s limit. Any failure is "none pulled".
    static func pulledOllamaModels(baseURL: String?, done: @escaping ([String]) -> Void) {
        let base = (baseURL ?? "http://127.0.0.1:11434/v1").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + "/models"), let host = url.host,
              ["127.0.0.1", "localhost", "::1"].contains(host.lowercased()) else {
            DispatchQueue.main.async { done([]) }
            return
        }
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 1
        config.timeoutIntervalForResource = 1
        let session = URLSession(configuration: config)
        session.dataTask(with: url) { data, _, _ in
            let names = data.flatMap { ollamaModelNames($0) } ?? []
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async { done(names) }
        }.resume()
    }

    /// `{"data": [{"id": "qwen3-vl:4b-instruct"}, ...]}` -> the ids.
    static func ollamaModelNames(_ data: Data) -> [String]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else { return nil }
        return rows.compactMap { $0["id"] as? String }
    }
}

/// The planner benchmark's picks for a provider, one line each: best
/// overall, best value and best local, with the numbers and why; or "not
/// measured yet". Settings > Models and onboarding's model page.
struct ModelPicksNote: View {
    let provider: String
    /// The model in use; a provider with no picks shows its measured result.
    var model: String?
    var picks: ModelPicks = .shared

    var lines: [String] {
        let p = BrainLaunch.provider(named: provider)
        guard !p.scripted, provider != "Local" || picks.providers["ollama"] != nil else { return [] }
        return picks.lines(vendor: p.vendor, providerName: p.name, model: model ?? p.defaultModel)
    }

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
}
