import SwiftUI

enum Span: String, CaseIterable, Identifiable {
    case day = "Next 24 h", two = "Last 24 h + next 24 h", week = "Week"
    var id: String { rawValue }

    func range(now: Date) -> DateInterval {
        let hour = cal.dateInterval(of: .hour, for: now)?.start ?? now
        switch self {
        case .day: return DateInterval(start: hour.addingTimeInterval(-2 * 3600), duration: 24 * 3600)
        case .two: return DateInterval(start: hour.addingTimeInterval(-24 * 3600), duration: 48 * 3600)
        case .week: return DateInterval(start: cal.startOfDay(for: now).addingTimeInterval(-86400), duration: 8 * 86400)
        }
    }
    var tickHours: Int { self == .day ? 2 : (self == .two ? 4 : 24) }
    var key: String { self == .day ? "day" : (self == .two ? "two" : "week") }
}

struct Row: Identifiable {
    let job: Job
    let next: DateInterval?
    let outcome: Outcome
    var id: String { job.id }
}

struct Group: Identifiable {
    let id: String
    let title: String
    let hint: String
    let rows: [Row]
}

private let titleW: CGFloat = 310
private let whenW: CGFloat = 235

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var selection: String? = UserDefaults.standard.string(forKey: "select")
    @State private var span: Span = Span.allCases.first { $0.key == UserDefaults.standard.string(forKey: "span") } ?? .day
    @State private var search = UserDefaults.standard.string(forKey: "search") ?? ""
    @State private var hidden: Set<Source> = []
    @State private var showMinor = false
    @State private var collapsed: Set<String> = Set((UserDefaults.standard.string(forKey: "collapse") ?? "background,paused").split(separator: ",").map(String.init))
    @AppStorage("view") private var mode = "day"           // "day": the day calendar, "list": the task list, "results"
    @AppStorage("noon") private var noon = false           // day calendar from noon to noon (the night in one piece)
    @State private var dayOffset = UserDefaults.standard.integer(forKey: "day")   // 0 = today
    @State private var didOpenResult = false
    @FocusState private var searchFocused: Bool
    @Environment(\.openWindow) private var openWindow

    private var searching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Posted by the menu command Search Everything (⌘F).
    static let focusSearch = Notification.Name("oversight.focus-search")

    var body: some View {
        let range = span.range(now: store.now)
        let groups = makeGroups(range: range)
        let flagged = flags()
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                topBar
                Divider()
                if mode != "results" && mode != "compare" && !searching { WarningsPanel(overlaps: store.overlaps, showMinor: $showMinor, selection: $selection) }
                if searching {
                    SearchView(selection: $selection, query: search) { view in mode = view; search = "" }
                } else if mode == "results" {
                    ResultsList(selection: $selection)
                } else if mode == "compare" {
                    CompareView(selection: $selection)
                } else if mode == "day" {
                    dayHeader
                    Divider()
                    DayCalendar(start: dayStart, hidden: hidden, flags: flagged, selection: $selection,
                                trailing: AnyView(sourceChips))
                } else {
                AxisHeader(range: range, now: store.now, tickHours: span.tickHours) { sourceChips }
                Divider()
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(groups) { g in
                            Section {
                                if !collapsed.contains(g.id) {
                                    ForEach(g.rows) { row in
                                        JobRow(row: row, range: range, now: store.now, tickHours: span.tickHours,
                                               flag: flagged[row.id], selected: selection == row.id, jobs: store.jobs)
                                            .onTapGesture(count: 2) { selection = row.id; ClaudeLink.open(row.job) }
                                            .simultaneousGesture(TapGesture().onEnded { selection = row.id })
                                            .contextMenu {
                                                Button("Open in Claude") { ClaudeLink.open(row.job) }
                                                Button("Start a new Claude session about it") { ClaudeLink.open(row.job, forceNew: true) }
                                            }
                                        Divider().opacity(0.4)
                                    }
                                }
                            } header: {
                                groupHeader(g)
                            }
                        }
                        if groups.isEmpty {
                            Text(store.loadedAt == nil ? "Loading…" : "Nothing matches.")
                                .foregroundStyle(.secondary).padding(40)
                        }
                    }
                }
                }
                if !store.problems.isEmpty {
                    Text(store.problems.joined(separator: " · ")).font(.caption).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
            }
            Divider()
            Inspector(job: store.job(selection), result: store.result(selection), selection: $selection)
                .frame(width: 350)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            // `Oversight -openResult 12` opens that result's large window right after launch (used by tests)
            if let id = UserDefaults.standard.string(forKey: "openResult"), !didOpenResult { didOpenResult = true; openWindow(id: "result", value: id) }
        }
    }

    // MARK: top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "eye.fill").font(.system(size: 17)).foregroundStyle(.tint)
            Text("Oversight").font(.system(size: 17, weight: .semibold)).fixedSize()
            // While a search is shown, it is a segment of its own; a click on another segment leaves the search.
            Picker("", selection: Binding(get: { searching ? "search" : mode }, set: { v in if v != "search" { mode = v; search = "" } })) {
                Text("Day calendar").tag("day"); Text("List").tag("list"); Text("Results").tag("results"); Text("Compare").tag("compare")
                if searching { Text("Search").tag("search") }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Day calendar: one day in half-hour slots, open or taken. List: every task with a timeline. Results: what came out of each run and test. Compare: the numbers of speed tests across runs. Search: what the search field found.")
            if mode == "list" && !searching {
                // A pop-up, not segments: segments all take the width of the longest name and push the window wide.
                Picker("", selection: $span) { ForEach(Span.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                    .help("How much time the timeline of the list shows")
            }
            Spacer(minLength: 8)
            searchField
            Button { store.reload() } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh (⌘R). Oversight also refreshes every 30 seconds.")
            if let t = store.loadedAt {
                Text(Fmt.time(t)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    /// Searches everything: every task, every calendar entry ever, saved results with their reports, the whole run log.
    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("Search everything", text: $search).textFieldStyle(.plain).font(.system(size: 12))
                .focused($searchFocused)
                .onExitCommand { search = ""; searchFocused = false }
            if searching {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Clear the search (Esc)")
            }
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .frame(minWidth: 150, idealWidth: 240, maxWidth: 260)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(searchFocused ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.15), lineWidth: searchFocused ? 2 : 1))
        .onReceive(NotificationCenter.default.publisher(for: Self.focusSearch)) { _ in searchFocused = true }
        .help("Search every task, past run and result: names, descriptions, sessions, notes, reports and the whole run log (⌘F). Esc clears it.")
    }

    // MARK: day calendar

    /// Start of the day shown. Noon to noon: the stretch that holds now when dayOffset is 0.
    private var dayStart: Date {
        var base = cal.startOfDay(for: store.now)
        if noon { base = base.addingTimeInterval((cal.component(.hour, from: store.now) < 12 ? -12 : 12) * 3600) }
        return cal.date(byAdding: .day, value: dayOffset, to: base) ?? base
    }

    private var dayTitle: String {
        let s = dayStart
        if noon { return "\(Fmt.dayShort(s)) 12:00 → \(Fmt.dayShort(s.addingTimeInterval(86400))) 12:00" + (dayOffset == 0 ? "  ·  now" : "") }
        let rel = dayOffset == 0 ? "  ·  Today" : (dayOffset == 1 ? "  ·  Tomorrow" : (dayOffset == -1 ? "  ·  Yesterday" : ""))
        return Fmt.dayLong.string(from: s) + rel
    }

    private var dayHeader: some View {
        HStack(spacing: 8) {
            Button { dayOffset -= 1 } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut(.leftArrow, modifiers: .command).help("The day before (⌘←)")
            Button("Today") { dayOffset = 0 }.disabled(dayOffset == 0)
            Button { dayOffset += 1 } label: { Image(systemName: "chevron.right") }
                .keyboardShortcut(.rightArrow, modifiers: .command).help("The day after (⌘→)")
            Text(dayTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1).padding(.leading, 4)
            Spacer(minLength: 8)
            Picker("", selection: $noon) { Text("00–24").tag(false); Text("12–12").tag(true) }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("00–24: midnight to midnight. 12–12: noon to noon, so a whole night is in one piece.")
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var sourceChips: some View {
        HStack(spacing: 6) {
            ForEach(Source.allCases) { s in
                let on = !hidden.contains(s)
                Button {
                    if on { hidden.insert(s) } else { hidden.remove(s) }
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(on ? s.color : Color.gray.opacity(0.4)).frame(width: 8, height: 8)
                        Text(s.chip).font(.system(size: 11)).foregroundStyle(on ? .primary : .secondary).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(on ? 0.07 : 0.02)))
                }
                .buttonStyle(.plain)
                .help(on ? "Hide \(s.label) tasks" : "Show \(s.label) tasks")
            }
        }
    }

    private func groupHeader(_ g: Group) -> some View {
        Button {
            if collapsed.contains(g.id) { collapsed.remove(g.id) } else { collapsed.insert(g.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: collapsed.contains(g.id) ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .bold))
                    .frame(width: 10)
                Text(g.title).font(.system(size: 11, weight: .semibold))
                Text("\(g.rows.count)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).background(Capsule().fill(Color.primary.opacity(0.08)))
                Text(g.hint).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(.bar)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: grouping

    private func flags() -> [String: Overlap.Level] {
        var out: [String: Overlap.Level] = [:]
        for o in store.overlaps where o.level != .sameTime {
            for id in o.jobIds where (out[id]?.rawValue ?? 9) > o.level.rawValue { out[id] = o.level }
        }
        return out
    }

    private func makeGroups(range: DateInterval) -> [Group] {
        let now = store.now
        var running: [Row] = [], soon: [Row] = [], later: [Row] = [], history: [Row] = [], background: [Row] = [], paused: [Row] = []
        var attention: [Row] = []
        for j in store.jobs {
            if hidden.contains(j.source) || j.coveredBy != nil { continue }
            let outcome = j.outcome(now: now)
            if [.failed, .partial, .unclosed].contains(outcome) { attention.append(Row(job: j, next: nil, outcome: outcome)); continue }
            if !j.closed.isEmpty { history.append(Row(job: j, next: nil, outcome: outcome)); continue }
            if !j.enabled { paused.append(Row(job: j, next: nil, outcome: outcome)); continue }
            if j.isFrequent { background.append(Row(job: j, next: nil, outcome: outcome)); continue }
            let next = j.nextOccurrence(after: now)
            let row = Row(job: j, next: next, outcome: outcome)
            guard let n = next else { later.append(row); continue }
            if n.start <= now { running.append(row) } else if n.start < range.end { soon.append(row) } else { later.append(row) }
        }
        func byNext(_ a: Row, _ b: Row) -> Bool { (a.next?.start ?? .distantFuture) < (b.next?.start ?? .distantFuture) }
        func start(_ r: Row) -> Date { if case .fixed(let s, _) = r.job.schedule { return s }; return .distantPast }
        var out: [Group] = []
        if !attention.isEmpty {
            out.append(Group(id: "attention", title: "NEEDS A LOOK", hint: "failed, partly done, or over without a recorded result",
                             rows: attention.sorted { start($0) > start($1) }))
        }
        if !running.isEmpty { out.append(Group(id: "running", title: "RUNNING NOW", hint: "", rows: running.sorted(by: byNext))) }
        if !soon.isEmpty { out.append(Group(id: "soon", title: "COMING UP", hint: "until \(Fmt.dayShort(range.end)) \(Fmt.time(range.end))", rows: soon.sorted(by: byNext))) }
        if !later.isEmpty { out.append(Group(id: "later", title: "LATER", hint: "", rows: later.sorted(by: byNext))) }
        if !history.isEmpty {
            out.append(Group(id: "history", title: "FINISHED OR CANCELLED", hint: "last \(Int(Store.historyDays)) days, newest first",
                             rows: history.sorted { start($0) > start($1) }))
        }
        if !background.isEmpty { out.append(Group(id: "background", title: "BACKGROUND", hint: "watchers that run many times a day", rows: background.sorted { $0.job.title < $1.job.title })) }
        if !paused.isEmpty { out.append(Group(id: "paused", title: "PAUSED OR SWITCHED OFF", hint: "", rows: paused.sorted { $0.job.title < $1.job.title })) }
        return out
    }
}

// MARK: - Row

struct JobRow: View {
    let row: Row
    let range: DateInterval
    let now: Date
    let tickHours: Int
    let flag: Overlap.Level?
    let selected: Bool
    let jobs: [Job]

    var body: some View {
        let j = row.job
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(iconColor).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(j.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    if let f = flag {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
                            .foregroundStyle(f == .conflict ? .red : .yellow)
                            .help(f == .conflict ? "Conflicts with another task" : "Overlaps another task")
                    }
                }
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: titleW, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(whenText).font(.system(size: 12).monospacedDigit()).lineLimit(1)
                statusLine
            }
            .frame(width: whenW, alignment: .leading)
            TrackView(range: range, now: now, tickHours: tickHours, bars: bars).frame(height: 28)
        }
        .padding(.leading, 12).padding(.vertical, 5)
        .background(selected ? Color.accentColor.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
        .opacity(j.enabled ? 1 : 0.55)
    }

    private var icon: String { row.job.source == .calendar && row.outcome != .upcoming ? row.outcome.symbol : row.job.source.symbol }
    private var iconColor: Color { row.job.source == .calendar && row.outcome != .upcoming ? row.outcome.color : row.job.source.color }

    private var subtitle: String {
        let j = row.job
        switch j.source {
        case .calendar:
            var s = "#\(j.dbId ?? 0) · \(j.owner)"
            if !j.uses.isEmpty { s += " · uses \(j.uses.sorted().joined(separator: ", "))" }
            if !j.restarts.isEmpty { s += " · restarts \(j.restarts.sorted().joined(separator: ", "))" }
            return s
        case .claude: return "Claude scheduled task" + (j.cwd.isEmpty ? "" : " · \((j.cwd as NSString).lastPathComponent)")
        case .cron: return j.detail.isEmpty ? "cron" : "cron · \(j.detail)"
        case .launchd: return "launchd · \(j.raw)"
        }
    }

    private var whenText: String {
        let j = row.job
        if let n = row.next { return Fmt.window(n, estimated: j.estimated, now: now) }
        if case .fixed(let s, .none) = j.schedule { return Fmt.window(DateInterval(start: s, duration: j.duration), estimated: j.estimated, now: now) }
        return j.scheduleText
    }

    @ViewBuilder private var statusLine: some View {
        let j = row.job
        if j.source == .calendar && (row.outcome != .upcoming || j.retryOf != nil) {
            HStack(spacing: 5) {
                if row.outcome != .upcoming {
                    Text(row.outcome.label).font(.system(size: 11, weight: .medium)).foregroundStyle(row.outcome.color)
                }
                if let later = j.retriedBy, let l = jobs.first(where: { $0.dbId == later }) {
                    Label(rerunText(l), systemImage: "arrow.clockwise").font(.system(size: 11)).foregroundStyle(.blue).labelStyle(.titleAndIcon)
                        .help("This task was registered again as #\(later)")
                } else if let earlier = j.retryOf {
                    Label("repeat of #\(earlier)", systemImage: "arrow.clockwise").font(.system(size: 11)).foregroundStyle(.blue).labelStyle(.titleAndIcon)
                }
            }
            .lineLimit(1)
        } else {
            Text(j.isRecurring ? j.scheduleText : (j.enabled ? "Once" : "Off")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func rerunText(_ l: Job) -> String {
        guard case .fixed(let s, _) = l.schedule else { return "repeated as #\(l.dbId ?? 0)" }
        let verb = l.closed.isEmpty && s > now ? "repeats" : "repeated"
        return "\(verb) \(Fmt.window(DateInterval(start: s, duration: 60), estimated: true, now: now)) (#\(l.dbId ?? 0))"
    }

    private var bars: [TrackBar] {
        let j = row.job
        guard !j.isFrequent, j.enabled || !j.closed.isEmpty else { return [] }
        let color: Color
        if j.source == .calendar && (!j.closed.isEmpty || row.outcome == .unclosed) { color = row.outcome.color.opacity(0.75) }
        else if flag == .conflict { color = .red }
        else { color = j.source.color }
        return j.occurrences(from: range.start, to: range.end).map {
            TrackBar(interval: $0, color: color, hollow: row.outcome == .cancelled || row.outcome == .moved)
        }
    }
}

// MARK: - Timeline

struct TrackBar { let interval: DateInterval; let color: Color; let hollow: Bool }

struct TrackView: View {
    let range: DateInterval
    let now: Date
    let tickHours: Int
    let bars: [TrackBar]

    var body: some View {
        Canvas { ctx, size in
            let total = range.duration
            func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(range.start) / total) * size.width }
            // nights 22:00-06:00
            var day = cal.startOfDay(for: range.start.addingTimeInterval(-86400))
            while day < range.end {
                if let n0 = cal.date(bySettingHour: 22, minute: 0, second: 0, of: day) {
                    let a = max(x(n0), 0), b = min(x(n0.addingTimeInterval(8 * 3600)), size.width)
                    if b > a { ctx.fill(Path(CGRect(x: a, y: 0, width: b - a, height: size.height)), with: .color(.indigo.opacity(0.12))) }
                }
                day = day.addingTimeInterval(86400)
            }
            // hour grid
            var t = cal.startOfDay(for: range.start)
            while t <= range.end {
                if t >= range.start {
                    let midnight = cal.component(.hour, from: t) == 0
                    var p = Path(); p.move(to: CGPoint(x: x(t), y: 0)); p.addLine(to: CGPoint(x: x(t), y: size.height))
                    ctx.stroke(p, with: .color(.primary.opacity(midnight ? 0.22 : 0.07)), lineWidth: 1)
                }
                t = t.addingTimeInterval(Double(tickHours) * 3600)
            }
            for b in bars {
                let a = max(x(b.interval.start), 0), e = min(x(b.interval.end), size.width)
                guard e > 0, a < size.width else { continue }
                let rect = CGRect(x: a, y: 6, width: max(e - a, 3), height: size.height - 12)
                let path = Path(roundedRect: rect, cornerRadius: 3)
                if b.hollow {
                    ctx.stroke(path, with: .color(b.color), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                } else {
                    ctx.fill(path, with: .color(b.color))
                }
            }
            if range.contains(now) {
                var p = Path(); p.move(to: CGPoint(x: x(now), y: 0)); p.addLine(to: CGPoint(x: x(now), y: size.height))
                ctx.stroke(p, with: .color(.red), lineWidth: 1.2)
            }
        }
    }
}

struct AxisHeader<Lead: View>: View {
    let range: DateInterval
    let now: Date
    let tickHours: Int
    @ViewBuilder let lead: () -> Lead

    var body: some View {
        HStack(spacing: 10) {
            lead().frame(width: 18 + 10 + titleW + 10 + whenW, alignment: .leading)
            Canvas { ctx, size in
                let total = range.duration
                func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(range.start) / total) * size.width }
                var t = cal.startOfDay(for: range.start)
                while t <= range.end {
                    if t >= range.start {
                        let h = cal.component(.hour, from: t)
                        let label = h == 0 ? Fmt.wdS.string(from: t) + " \(cal.component(.day, from: t))" : String(format: "%02d", h)
                        let text = Text(label).font(.system(size: 10, weight: h == 0 ? .bold : .regular)).foregroundColor(h == 0 ? .primary : .secondary)
                        if x(t) < size.width - 14 { ctx.draw(text, at: CGPoint(x: x(t) + 3, y: size.height - 7), anchor: .leading) }
                    }
                    t = t.addingTimeInterval(Double(tickHours) * 3600)
                }
                if range.contains(now) {
                    ctx.draw(Text("now").font(.system(size: 9, weight: .bold)).foregroundColor(.red), at: CGPoint(x: x(now), y: 0), anchor: .top)
                }
            }
            .frame(height: 28)
        }
        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
        .padding(.leading, 12).padding(.top, 2)
    }
}

// MARK: - Warnings

struct WarningsPanel: View {
    @EnvironmentObject var store: Store
    let overlaps: [Overlap]
    @Binding var showMinor: Bool
    @Binding var selection: String?

    var body: some View {
        let main = overlaps.filter { $0.level != .sameTime }
        let minor = overlaps.filter { $0.level == .sameTime }
        let conflicts = main.filter { $0.level == .conflict }.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if main.isEmpty {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    Text("No overlapping tasks in the next 7 days").font(.system(size: 12, weight: .medium))
                } else {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(conflicts > 0 ? .red : .yellow)
                    Text(headline(conflicts: conflicts, overlaps: main.count - conflicts)).font(.system(size: 12, weight: .semibold))
                    Text("next 7 days").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                if !minor.isEmpty {
                    Toggle("\(minor.count) groups of routines start together", isOn: $showMinor)
                        .toggleStyle(.checkbox).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            let shown = main + (showMinor ? minor : [])
            if !shown.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(shown) { o in
                            HStack(spacing: 8) {
                                Text(tag(o.level)).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Capsule().fill(color(o.level)))
                                    .frame(width: 78, alignment: .leading)
                                Text(o.headline).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text("\(Fmt.window(o.when, now: store.now))\(o.recurring ? ", and again" : "") · \(o.reason)")
                                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 4)
                                Button("Resolve in Claude") { ClaudeLink.resolve(o, jobs: store.jobs) }
                                    .controlSize(.small)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 3)
                            .contentShape(Rectangle())
                            .onTapGesture { selection = o.jobIds.first(where: { $0 != selection }) ?? o.jobIds.first }
                        }
                    }
                }
                .frame(maxHeight: min(CGFloat(shown.count) * 27 + 4, 140))
                .padding(.bottom, 5)
            }
        }
        .background((conflicts > 0 ? Color.red : (main.isEmpty ? Color.green : Color.yellow)).opacity(0.09))
        Divider()
    }

    private func headline(conflicts: Int, overlaps: Int) -> String {
        var parts: [String] = []
        if conflicts > 0 { parts.append("\(conflicts) conflict\(conflicts == 1 ? "" : "s")") }
        if overlaps > 0 { parts.append("\(overlaps) overlap\(overlaps == 1 ? "" : "s")") }
        return parts.joined(separator: ", ")
    }
    private func tag(_ l: Overlap.Level) -> String { l == .conflict ? "CONFLICT" : (l == .overlap ? "OVERLAP" : "SAME TIME") }
    private func color(_ l: Overlap.Level) -> Color { l == .conflict ? .red : (l == .overlap ? .orange : .gray) }
}

// MARK: - Inspector

struct Inspector: View {
    @EnvironmentObject var store: Store
    let job: Job?
    var result: RunResult? = nil
    @Binding var selection: String?
    @AppStorage("view") private var mode = "day"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let r = result { ResultDetail(result: r, selection: $selection) } else if let j = job { detail(j) } else { summary }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private var summary: some View {
        let live = store.jobs.filter { $0.coveredBy == nil }
        return VStack(alignment: .leading, spacing: 10) {
            Text("All tasks").font(.system(size: 15, weight: .semibold))
            ForEach(Source.allCases) { s in
                HStack {
                    Image(systemName: s.symbol).foregroundStyle(s.color).frame(width: 20)
                    Text(s.label).font(.system(size: 12))
                    Spacer()
                    Text("\(live.filter { $0.source == s && ($0.closed.isEmpty) }.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Divider()
            resultsToday
            Divider()
            Text("Click a task to see it here. Double-click it to open it in Claude, where you can change the task, its time or how often it repeats.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Text("The search field at the top (⌘F) finds every task, past run and result, also old ones: try “backup” or “qwen failed”.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Text("Day calendar: one column per machine, each row half an hour. A green bar means the slot is open on that machine, a dark bar that it is taken. A task on two machines is in both columns. A task whose length is not known takes its half hour.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Text("The night, 22:00 to 06:00, is shaded. The red line is now.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            if !store.apiStatus.isEmpty {
                Divider()
                Text("API for other Claude sessions").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text(store.apiStatus).font(.system(size: 11).monospaced()).textSelection(.enabled)
                Text("Or the command `oversight summary`, which also works when this window is closed. Sessions read everything here and save the results of their runs with `oversight result add`; they cannot change a schedule through it.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    /// How the last 24 hours went; a click shows the results.
    private var resultsToday: some View {
        let day = store.results.filter { $0.when >= store.now.addingTimeInterval(-86400) }
        let failed = day.filter { $0.outcome == "failed" }.count, partial = day.filter { $0.outcome == "partial" }.count
        return Button { mode = "results" } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Results, last 24 hours").font(.system(size: 12, weight: .semibold))
                HStack(spacing: 10) {
                    Label("\(day.count - failed - partial) ok", systemImage: Outcome.ok.symbol).foregroundStyle(.green)
                    if partial > 0 { Label("\(partial) partly done", systemImage: Outcome.partial.symbol).foregroundStyle(.orange) }
                    Label("\(failed) failed", systemImage: Outcome.failed.symbol).foregroundStyle(failed > 0 ? .red : .secondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .font(.system(size: 12)).labelStyle(.titleAndIcon)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show the results")
    }

    @ViewBuilder private func detail(_ j: Job) -> some View {
        let outcome = j.outcome(now: store.now)
        HStack(spacing: 6) {
            Image(systemName: j.source.symbol).foregroundStyle(j.source.color)
            Text(j.source.label + (j.dbId.map { " #\($0)" } ?? "")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            Button { selection = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
        Text(j.title).font(.system(size: 16, weight: .semibold)).textSelection(.enabled)

        if j.source == .calendar && outcome != .upcoming {
            HStack(spacing: 6) {
                Image(systemName: outcome.symbol).foregroundStyle(outcome.color)
                Text(outcome.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(outcome.color)
                if !j.closed.isEmpty && j.outcomeField.isEmpty && outcome != .ok {
                    Text("(read from the note)").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            if !j.note.isEmpty { Text(j.note).font(.system(size: 12)).textSelection(.enabled) }
        }
        if let earlier = j.retryOf, let e = store.jobs.first(where: { $0.dbId == earlier }) { rerunLink("Repeat of", e, guessed: j.retryGuessed) }
        if let later = j.retriedBy, let l = store.jobs.first(where: { $0.dbId == later }) {
            rerunLink(l.closed.isEmpty ? "Gets repeated as" : "Was repeated as", l, guessed: l.retryGuessed)
        }

        HStack(spacing: 8) {
            Button { ClaudeLink.open(j) } label: { Label("Open in Claude", systemImage: "arrow.up.forward.app.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
        if let thread = ClaudeLink.threadTitle(j) {
            (Text("Opens the thread behind this task: ") + Text("“\(thread)”").fontWeight(.semibold))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Start a new Claude session about it instead") { ClaudeLink.open(j, forceNew: true) }.controlSize(.small)
        } else {
            Text("The thread that set this task up was not found (or is archived). Opens a new Claude session in the task's folder with the task written out; add what to change and send.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }

        Divider()
        field("When", j.scheduleText + (j.estimated ? "" : "  (\(Fmt.duration(j.duration)))"))
        if let n = j.nextOccurrence(after: store.now), j.closed.isEmpty, j.enabled {
            field(n.start <= store.now ? "Running" : "Next run", Fmt.window(n, estimated: j.estimated, now: store.now))
        }
        field("Repeats", j.repeatText + (j.enabled ? "" : " · switched off"))
        if j.estimated { field("Length", "not known (drawn as 10 min)") }
        if !j.uses.isEmpty { chips("Uses", j.uses.sorted(), .blue) }
        if !j.restarts.isEmpty { chips("Restarts", j.restarts.sorted(), .red) }
        if !j.owner.isEmpty && j.source == .calendar { field("Session", j.owner) }
        if let lr = j.lastRun { field("Last run", "\(Fmt.dayShort(lr)) \(Fmt.time(lr))") }
        if !j.detail.isEmpty { field("What", j.detail) }
        if !j.place.isEmpty { field(j.source == .calendar ? "Armed by" : "File", j.place) }
        if !j.raw.isEmpty && j.source != .launchd { field(j.source == .claude ? "Cron" : "Line", j.raw) }

        TaskResults(job: j, selection: $selection)

        let mine = store.overlaps.filter { $0.jobIds.contains(j.id) }
        if !mine.isEmpty {
            Divider()
            Text("OVERLAPS").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(mine) { o in
                VStack(alignment: .leading, spacing: 2) {
                    let others = o.jobIds.filter { $0 != j.id }.compactMap { store.job($0)?.title }
                    Text(others.joined(separator: ", ")).font(.system(size: 12, weight: .medium))
                    Text("\(Fmt.window(o.when, now: store.now)) · \(o.reason)").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture { if let other = o.jobIds.first(where: { $0 != j.id }) { selection = other } }
            }
        }
    }

    private func rerunLink(_ label: String, _ other: Job, guessed: Bool) -> some View {
        Button { selection = other.id } label: {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "arrow.clockwise").foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(label) #\(other.dbId ?? 0): \(other.scheduleText)").font(.system(size: 12, weight: .medium))
                    Text(other.outcome(now: store.now).label + (guessed ? " · linked by Oversight (same script or title)" : ""))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.blue.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func field(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chips(_ name: String, _ values: [String], _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                ForEach(values, id: \.self) { v in
                    Text(v).font(.system(size: 11, weight: .medium)).padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(color.opacity(0.16)))
                }
            }
        }
    }
}
