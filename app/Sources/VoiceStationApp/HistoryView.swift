import VoiceStationClient
import SwiftUI

/// History: tasks by day, each action with its six clocks
/// (See, Send, Think, Act, App, Check) rendered as a machinist's gauge ledger. 820 x 540.
struct HistoryView: View {
    @ObservedObject var state: AppState
    @ViewState var selection: String?
    @ViewState var query = ""

    var filtered: [TaskRecord] {
        Self.filter(state.tasks, matching: query)
    }

    private static func searchTerm(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func filter(_ tasks: [TaskRecord], matching query: String) -> [TaskRecord] {
        let term = searchTerm(query)
        return term.isEmpty ? tasks : tasks.filter { $0.title.localizedCaseInsensitiveContains(term) }
    }

    var groups: [(String, [TaskRecord])] {
        let cal = Calendar.current
        var today: [TaskRecord] = [], yesterday: [TaskRecord] = [], earlier: [TaskRecord] = []
        for t in filtered {
            if cal.isDateInToday(t.started) { today.append(t) } else if cal.isDateInYesterday(t.started) { yesterday.append(t) } else { earlier.append(t) }
        }
        return [("Today", today), ("Yesterday", yesterday), ("Earlier", earlier)].filter { !$0.1.isEmpty }
    }

    static func detailTask(from tasks: [TaskRecord], matching query: String, selection: String?) -> TaskRecord? {
        let visible = filter(tasks, matching: query)
        return visible.first { $0.id == selection } ?? visible.first { $0.state != "active" } ?? visible.first
    }

    var body: some View {
        let _ = state.accent
        let activeTask = Self.detailTask(from: state.tasks, matching: query, selection: selection)
        HStack(spacing: 0) {
            sidebar(selectedID: activeTask?.id)
                .frame(width: 244)
                .background(P.surfaceChrome)
            Rectangle().fill(P.hairline).frame(width: 1)
            Group {
                if let t = activeTask {
                    detail(t)
                } else {
                    VStack(spacing: 6) {
                        Text(Self.searchTerm(query).isEmpty ? "No tasks yet" : "No tasks match your search")
                            .font(T.headline).foregroundStyle(P.ink)
                        Text(Self.searchTerm(query).isEmpty ? "Tasks you run with Voice Station appear here with their step timings." : "Try a shorter search term.")
                            .font(T.callout).foregroundStyle(P.ink3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(P.surface)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(P.action)
        .frame(width: 820, height: 540)
        .onAppear {
            if selection == nil { selection = Self.detailTask(from: state.tasks, matching: query, selection: nil)?.id }
        }
    }

    func sidebar(selectedID: String?) -> some View {
        VStack(spacing: 0) {
            // Room for the hidden macOS title-bar buttons
            HStack {
                Spacer()
                Text("History").font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.ink3)
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)

            // Pill search field matching AI Station Alpha `.workspace-pill-search`
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(P.ink3)
                TextField("Search tasks…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(P.ink)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(P.ink3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Capsule().fill(P.surface))
            .overlay(Capsule().stroke(P.hairlineStrong, lineWidth: 1))
            .padding(.horizontal, 10).padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(groups, id: \.0) { g in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(g.0)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(P.ink3)
                                .padding(.horizontal, 8)
                            ForEach(g.1) { t in
                                row(t, selected: t.id == selectedID)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 12)
            }
        }
    }

    func row(_ t: TaskRecord, selected: Bool) -> some View {
        let dotColor: Color = t.state == "active" ? P.action : (t.landed ? P.success : P.danger)
        return Button { selection = t.id } label: {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(dotColor).frame(width: 6.5, height: 6.5).padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? P.ink : P.ink2)
                        .lineLimit(1)
                    Text("\(t.started.formatted(date: .omitted, time: .shortened)) · \(t.mode.capitalized)")
                        .font(.system(size: 11))
                        .foregroundStyle(P.ink3)
                }
                Spacer(minLength: 4)
                Text(formatDuration(t.duration))
                    .font(T.mono.monospacedDigit())
                    .foregroundStyle(P.ink3)
                    .padding(.top, 1)
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
                .fill(selected ? P.surfaceMuted : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func detail(_ t: TaskRecord) -> some View {
        let scale = max(1, t.steps.map(\.totalMs).max() ?? 1)
        let waited = t.steps.compactMap(\.waitedMs).reduce(0, +)
        let tagSpec: (String, StatusTag.Tone) = t.state == "active" ? ("Running", .accent)
            : (t.mode == "dry-run" ? ("Dry-run", .accent) : (t.landed ? ("Completed", .good) : ("Stopped", .bad)))
        return VStack(spacing: 0) {
            // Sticky page header matching AI Station Alpha `.page-head`
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(t.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(P.ink).lineLimit(1)
                        StatusTag(text: tagSpec.0, tone: tagSpec.1)
                    }
                    Text(meta(t, waited: waited)).font(T.callout).foregroundStyle(P.ink3)
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Button("Replay in Dry-run") {
                        state.mode = .dryRun
                        state.ask(t.title, replay: true)  // never remembered: the title may be model text
                    }.buttonStyle(SecondaryButton())
                    Button("Copy log") {
                        let log = t.steps.map { "\($0.line)\t\(String(format: "%.2f s", $0.totalMs / 1000))" }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(log, forType: .string)
                    }.buttonStyle(SecondaryButton())
                }
            }
            .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 14)
            .background(P.surface)
            Divider().overlay(P.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !t.notes.isEmpty {
                        Text(t.notes.joined(separator: " ")).font(T.body).foregroundStyle(P.ink2)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surfaceSubtle))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hairline, lineWidth: 1))
                    }
                    legend
                    VStack(spacing: 0) {
                        Divider().overlay(P.hairline)
                        ForEach(Array(t.steps.enumerated()), id: \.1.id) { i, s in
                            actionRow(i + 1, s, scale: scale)
                            Divider().overlay(P.hairline)
                        }
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(P.surface)
        }
    }

    func meta(_ t: TaskRecord, waited: Double) -> String {
        let cal = Calendar.current
        let day = cal.isDateInToday(t.started) ? "Today" : cal.isDateInYesterday(t.started) ? "Yesterday"
            : t.started.formatted(.dateTime.day().month(.abbreviated))
        var s = "\(day) \(t.started.formatted(date: .omitted, time: .shortened)) · \(t.mode.capitalized) · \(t.steps.count) actions · \(String(format: "%.1f s", t.duration))"
        if waited > 0 { s += String(format: ", %.1f s of it waiting for you", waited / 1000) }
        return s
    }

    static let clockNames = ["See", "Send", "Think", "Act", "App", "Check"]
    static var clockColors: [Color] {
        [P.slate, P.slate.opacity(0.45), P.action, P.action.opacity(0.55), P.success, P.success.opacity(0.45)]
    }

    var legend: some View {
        HStack(spacing: 12) {
            ForEach(0..<6, id: \.self) { i in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Self.clockColors[i]).frame(width: 9, height: 7)
                    Text(Self.clockNames[i]).font(T.caption).foregroundStyle(P.ink3)
                }
            }
            HStack(spacing: 5) {
                Hatch().frame(width: 9, height: 7).clipShape(RoundedRectangle(cornerRadius: 2))
                Text("Waited for you").font(T.caption).foregroundStyle(P.ink3)
            }
        }
        .accessibilityHidden(true)
    }

    func actionRow(_ n: Int, _ s: Step, scale: Double) -> some View {
        let values = [s.see, s.send, s.think, s.act, s.app, s.check].map { $0 ?? 0 }
        let width: Double = 216
        return HStack(spacing: 10) {
            Text("\(n)").font(T.mono.monospacedDigit()).foregroundStyle(P.ink3).frame(width: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.line).font(T.mono).foregroundStyle(P.ink).lineLimit(1)
                Text(s.text).font(T.caption).foregroundStyle(P.ink3).lineLimit(1)
            }
            .frame(width: 160, alignment: .leading)
            Image(systemName: s.ok ? "checkmark" : "xmark")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(s.ok ? P.success : P.danger)
            VStack(alignment: .leading, spacing: 3) {
                // Machinist's scale timing gauge (inspired by AI Station Alpha's FitGauge)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(P.surfaceMuted)
                    HStack(spacing: 0.5) {
                        ForEach(0..<6, id: \.self) { i in
                            let w = max(0, values[i] / scale * width)
                            if w > 0 {
                                if i == 3, let waited = s.waitedMs, waited > 0 {
                                    let ww = min(w, waited / scale * width)
                                    HStack(spacing: 0) {
                                        Rectangle().fill(Self.clockColors[3]).frame(width: max(1, w - ww))
                                        Hatch().frame(width: ww)
                                    }
                                } else {
                                    Rectangle().fill(Self.clockColors[i]).frame(width: max(1.5, w))
                                }
                            }
                        }
                    }
                    GaugeTicks()
                }
                .frame(width: width, height: 9, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(P.hairline, lineWidth: 0.75))
                if let waited = s.waitedMs, waited > 0 {
                    Text(String(format: "waited %.1f s for you", waited / 1000)).font(.system(size: 10, weight: .medium)).foregroundStyle(P.warning)
                }
            }
            .help(zip(Self.clockNames, values).map { "\($0) \(Int($1)) ms" }.joined(separator: "  "))
            Spacer()
            Text(String(format: "%.2f s", s.totalMs / 1000)).font(T.monoStrong.monospacedDigit()).foregroundStyle(P.ink)
                .fixedSize().frame(width: 54, alignment: .trailing)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Action \(n), \(s.text), \(String(format: "%.1f", s.totalMs / 1000)) seconds: think \(Int(s.think ?? 0)) milliseconds, act \(Int(s.act ?? 0))")
    }
}

/// Machinist's scale vertical tick marks overlaid across timing gauges.
private struct GaugeTicks: View {
    var body: some View {
        Canvas { ctx, size in
            let step = size.width / 12
            var x = step
            while x < size.width - 1 {
                var p = Path()
                p.move(to: CGPoint(x: x, y: 0))
                p.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(p, with: .color(P.hairlineStrong.opacity(0.45)), lineWidth: 0.75)
                x += step
            }
        }
        .allowsHitTesting(false)
    }
}

/// Amber diagonal stripes for time spent waiting on a confirmation.
struct Hatch: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(P.warning.opacity(0.22)))
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                ctx.stroke(p, with: .color(P.warning), lineWidth: 1.5)
                x += 4.5
            }
        }
    }
}
