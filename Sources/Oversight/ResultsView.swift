import AppKit
import SwiftUI

/// The Results view: what came out of every run and test, newest first, day by day.
struct ResultsList: View {
    @EnvironmentObject var store: Store
    @Binding var selection: String?
    @AppStorage("resultsFilter") private var search = ""         // words in the title, result line, session, machines, numbers
    @AppStorage("resultsShow") private var show = "all"          // all | problems | ok
    @AppStorage("resultsKind") private var kind = ""             // "" = every kind, "model-test", or a tag a session gave
    @AppStorage("resultsMachine") private var machine = ""       // "" = every machine
    @AppStorage("resultsDays") private var days = 0              // 0 = all days, 1 = today, 7, 30
    @AppStorage("resultsSession") private var session = ""       // "" = every session
    @AppStorage("resultsLatest") private var latest = false      // only the newest result of each task
    @State private var onlyTask = ""                             // set from a row: only this task's results
    @State private var hiddenFrom: Set<RunResult.From> = []
    @Environment(\.openWindow) private var openWindow

    private static let kinds: [RunResult.From] = [.saved, .calendar, .runLog]

    var body: some View {
        let rows = filtered
        let groups = byDay(rows)
        VStack(spacing: 0) {
            header(rows)
            filterBar
            Divider()
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups, id: \.day) { g in
                        Section {
                            ForEach(g.rows) { r in
                                ResultRow(result: r, selected: selection == r.selectionId)
                                    .onTapGesture(count: 2) { selection = r.selectionId; openWindow(id: "result", value: r.id) }
                                    .simultaneousGesture(TapGesture().onEnded { selection = r.selectionId })
                                    .contextMenu {
                                        Button("Open in a large window") { openWindow(id: "result", value: r.id) }
                                        Button("Open in Claude") { ClaudeLink.open(r, job: store.job(r.task)) }
                                        if let j = store.job(r.task) { Button("Show the task") { selection = j.id } }
                                        Divider()
                                        Button("Only results of “\(r.title)”") { onlyTask = key(r); latest = false }
                                        if !r.session.isEmpty { Button("Only session “\(r.session)”") { session = r.session } }
                                    }
                                Divider().opacity(0.4)
                            }
                        } header: {
                            dayHeader(g.day, g.rows)
                        }
                    }
                    if rows.isEmpty {
                        Text(store.loadedAt == nil ? "Loading…" : (store.results.isEmpty ? "No results yet." : "Nothing matches these filters."))
                            .foregroundStyle(.secondary).padding(40)
                    }
                }
            }
        }
    }

    /// What "the same task" means for a result: its task, or its title when it belongs to no task.
    private func key(_ r: RunResult) -> String { r.task.isEmpty ? "title:" + r.title : r.task }

    private var filtered: [RunResult] {
        let words = Search.words(search)
        let since: Date? = days == 0 ? nil : (days == 1 ? cal.startOfDay(for: store.now) : store.now.addingTimeInterval(-Double(days) * 86400))
        var seen = Set<String>()
        return store.results.filter { r in
            if hiddenFrom.contains(r.from) { return false }
            if show == "problems" && r.outcome == "ok" { return false }
            if show == "ok" && r.outcome != "ok" { return false }
            if !kind.isEmpty && !r.kinds.contains(kind) { return false }
            if !machine.isEmpty && !r.machines.contains(machine) { return false }
            if !session.isEmpty && r.session != session { return false }
            if let s = since, r.when < s { return false }
            if !onlyTask.isEmpty && key(r) != onlyTask { return false }
            if !words.isEmpty {
                let hay = "\(r.title) \(r.summary) \(r.session) \(r.machines.joined(separator: " ")) \(r.numbers.map { $0.joined(separator: " ") }.joined(separator: " "))"
                if !words.allSatisfy({ Search.has(hay, $0) }) { return false }
            }
            if latest && !seen.insert(key(r)).inserted { return false }
            return true
        }
    }

    private func byDay(_ rows: [RunResult]) -> [(day: Date, rows: [RunResult])] {
        var out: [(day: Date, rows: [RunResult])] = []
        for r in rows {
            let d = cal.startOfDay(for: r.when)
            if out.last?.day == d { out[out.count - 1].rows.append(r) } else { out.append((d, [r])) }
        }
        return out
    }

    private func header(_ rows: [RunResult]) -> some View {
        HStack(spacing: 10) {
            Picker("", selection: $show) {
                Text("All").tag("all"); Text("Failed or partly done").tag("problems"); Text("OK").tag("ok")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Text("\(rows.count) result\(rows.count == 1 ? "" : "s")").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 8)
            ForEach(Self.kinds, id: \.self) { k in
                let on = !hiddenFrom.contains(k)
                Button {
                    if on { hiddenFrom.insert(k) } else { hiddenFrom.remove(k) }
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(on ? k.color : Color.gray.opacity(0.4)).frame(width: 8, height: 8)
                        Text(k.label).font(.system(size: 11)).foregroundStyle(on ? .primary : .secondary).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(on ? 0.07 : 0.02)))
                }
                .buttonStyle(.plain)
                .help(k.hint)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 3)
    }

    // MARK: filters

    private var anyFilter: Bool { !search.isEmpty || !kind.isEmpty || !machine.isEmpty || days != 0 || !session.isEmpty || latest || !onlyTask.isEmpty }

    /// Kinds, machines and sessions that occur in the results, so every choice shows something.
    private var kindChoices: [String] {
        var k = [ResultStore.modelTest]
        for r in store.results { for x in r.kinds where !k.contains(x) { k.append(x) } }
        if !kind.isEmpty && !k.contains(kind) { k.append(kind) }
        return k
    }
    private var machineChoices: [String] {
        let present = Set(store.results.flatMap { $0.machines }).union(machine.isEmpty ? [] : [machine])
        return Machines.known.filter { present.contains($0) } + present.subtracting(Machines.known).sorted()
    }
    private var sessionChoices: [String] {
        var out: [String] = []                       // newest first, as the results are
        for r in store.results where !r.session.isEmpty && !out.contains(r.session) { out.append(r.session) }
        if !session.isEmpty && !out.contains(session) { out.append(session) }
        return out
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            FilterField(text: $search, prompt: "Filter", help: "Only results whose title, result line, session, machine or numbers hold this text. To search everything (every task, the whole run log, reports), use the search field at the top.")
            menu("Kind", kind.isEmpty ? "All kinds" : ResultStore.kindTitle(kind), active: !kind.isEmpty, symbol: "speedometer",
                 help: "LLM and engine tests: speed and quality tests of LLMs and tests of inference engines. Marked by the session that saved the result, or recognised from its text and numbers.") {
                Button("All kinds") { kind = "" }
                Divider()
                ForEach(kindChoices, id: \.self) { k in Button(ResultStore.kindTitle(k)) { kind = k } }
            }
            menu("Machine", machine.isEmpty ? "All machines" : Machines.title(machine), active: !machine.isEmpty, symbol: "desktopcomputer",
                 help: "Only results of runs on this machine") {
                Button("All machines") { machine = "" }
                Divider()
                ForEach(machineChoices, id: \.self) { m in Button(Machines.title(m)) { machine = m } }
            }
            menu("When", days == 0 ? "All days" : (days == 1 ? "Today" : "Last \(days) days"), active: days != 0, symbol: "calendar",
                 help: "Run-log results go back 14 days; saved results and calendar notes go back to the start.") {
                Button("All days") { days = 0 }
                Divider()
                Button("Today") { days = 1 }
                Button("Last 7 days") { days = 7 }
                Button("Last 30 days") { days = 30 }
            }
            menu("Session", session.isEmpty ? "All sessions" : session, active: !session.isEmpty, symbol: "bubble.left",
                 help: "Only results of one Claude session (run-log results have none)") {
                Button("All sessions") { session = "" }
                Divider()
                ForEach(sessionChoices, id: \.self) { s in Button(s) { session = s } }
            }
            Toggle(isOn: $latest) { Text("Latest of each task").font(.system(size: 11)) }
                .toggleStyle(.checkbox)
                .help("Only the newest result of each task: one row per task instead of one per run")
            if !onlyTask.isEmpty {
                Button { onlyTask = "" } label: {
                    HStack(spacing: 4) {
                        Text("Only: " + (store.results.first { key($0) == onlyTask }?.title ?? onlyTask)).lineLimit(1)
                        Image(systemName: "xmark.circle.fill")
                    }
                    .font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.25)))
                }
                .buttonStyle(.plain).help("Show the other tasks again")
            }
            Spacer(minLength: 4)
            if anyFilter {
                Button("Clear filters") { search = ""; kind = ""; machine = ""; days = 0; session = ""; latest = false; onlyTask = "" }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 6)
    }

    private func menu<Items: View>(_ name: String, _ value: String, active: Bool, symbol: String, help: String,
                                   @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10))
                Text(value).font(.system(size: 11, weight: active ? .semibold : .regular)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(active ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.07)))
            .contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
        .help(help)
        .accessibilityLabel("\(name): \(value)")
    }

    private func dayHeader(_ day: Date, _ rows: [RunResult]) -> some View {
        let today = cal.startOfDay(for: store.now)
        let gap = cal.dateComponents([.day], from: day, to: today).day ?? 9
        let name = gap == 0 ? "TODAY" : (gap == 1 ? "YESTERDAY" : Fmt.dayLong.string(from: day).uppercased())
        let failed = rows.filter { $0.outcome == "failed" }.count, partial = rows.filter { $0.outcome == "partial" }.count
        return HStack(spacing: 8) {
            Text(name).font(.system(size: 11, weight: .semibold))
            if gap == 0 || gap == 1 { Text(Fmt.dayShort(day)).font(.system(size: 11)).foregroundStyle(.secondary) }
            Text("\(rows.count)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                .padding(.horizontal, 5).background(Capsule().fill(Color.primary.opacity(0.08)))
            if failed > 0 { Text("\(failed) failed").font(.system(size: 11, weight: .medium)).foregroundStyle(.red) }
            if partial > 0 { Text("\(partial) partly done").font(.system(size: 11, weight: .medium)).foregroundStyle(.orange) }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

extension RunResult.From {
    var color: Color { self == .saved ? .green : (self == .calendar ? .blue : .teal) }
    var hint: String {
        switch self {
        case .saved: return "Results a Claude session saved in Oversight (oversight result add)"
        case .calendar: return "Outcome and note of calendar entries that Claude closed (night-schedule done)"
        case .runLog: return "Exit code and last output of cron and launchd runs. Jobs that run more than 4 times a day show only their failed runs."
        }
    }
}

extension RunResult {
    /// The figures worth a glance in a row: a clean exit code says nothing.
    var shownNumbers: [[String]] { numbers.filter { $0.count == 2 && !($0[0] == "exit_code" && $0[1] == "0") } }
    /// Up to three figures for a row: the result's own numbers, else the speeds written in its text.
    var rowFigures: [String] {
        let own = shownNumbers.prefix(3).map { "\($0[0]) \($0[1])" }
        return own.isEmpty ? Array(speeds.prefix(3)) : Array(own)
    }

    func whenText(now: Date) -> String {
        if let s = runStart, let e = runEnd { return Fmt.window(DateInterval(start: s, end: max(e, s)), now: now) }
        return Fmt.window(DateInterval(start: when, duration: 60), estimated: true, now: now)
    }
}

struct ResultRow: View {
    let result: RunResult
    let selected: Bool
    var dated = false                         // the day as well as the time (the search lists all days together)
    var words: [String] = []                  // words of a search, marked in the text
    var found: (field: String, text: String) = ("", "")   // where a search found them, when the row does not show it

    var body: some View {
        let r = result
        HStack(spacing: 10) {
            Image(systemName: r.kind.symbol).font(.system(size: 13)).foregroundStyle(r.kind.color).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(Highlight.make(r.title, words)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    if r.isModelTest {
                        Image(systemName: "speedometer").font(.system(size: 10)).foregroundStyle(.secondary)
                            .help(r.kindGuessed ? "LLM or engine test (recognised from the text)" : "LLM or engine test")
                    }
                    Text(r.from.label).font(.system(size: 10)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(r.from.color.opacity(0.16)))
                        .fixedSize()
                }
                Text(Highlight.make(r.summary, words)).font(.system(size: 11)).foregroundStyle(r.outcome == "ok" ? .secondary : .primary).lineLimit(2)
                if !found.text.isEmpty { FoundLine(field: found.field, text: found.text, words: words) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                ForEach(r.rowFigures, id: \.self) { n in
                    Text(n).font(.system(size: 10).monospacedDigit()).lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .fixedSize()
                }
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(dated ? r.whenText(now: Date()) : (r.runStart != nil && r.runEnd != nil ? "\(Fmt.time(r.runStart!))–\(Fmt.time(r.runEnd!))" : Fmt.time(r.when)))
                    .font(.system(size: 12).monospacedDigit()).lineLimit(1)
                Text(r.machines.map(Machines.title).joined(separator: ", ")).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: dated ? 200 : 118, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(selected ? Color.accentColor.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
    }
}

/// One result in the side panel, with its long text.
struct ResultDetail: View {
    @EnvironmentObject var store: Store
    let result: RunResult
    @Binding var selection: String?
    @State private var full: RunResult?
    @Environment(\.openWindow) private var openWindow

    private static let shownText = 20_000

    var body: some View {
        let r = full?.id == result.id ? full! : result
        let job = store.job(r.task)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Circle().fill(r.from.color).frame(width: 8, height: 8)
                Text("Result" + (r.number.map { " #\($0)" } ?? "") + " · " + r.from.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { selection = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Text(r.title).font(.system(size: 16, weight: .semibold)).textSelection(.enabled)
            HStack(spacing: 6) {
                Image(systemName: r.kind.symbol).foregroundStyle(r.kind.color)
                Text(r.kind.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(r.kind.color)
            }
            Text(r.summary).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)

            Button { openWindow(id: "result", value: r.id) } label: {
                Label("Open in a large window", systemImage: "macwindow.on.rectangle").frame(maxWidth: .infinity)
            }
            .keyboardShortcut("o", modifiers: .command)
            .help("The whole result in a window of its own, with its numbers and its report in tables (⌘O, or double-click the row)")
            Button { ClaudeLink.open(r, job: job) } label: { Label("Open in Claude", systemImage: "arrow.up.forward.app.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            if let thread = ClaudeLink.liveSession(r.sessionId)?.title {
                (Text(r.from == .saved ? "Opens the thread that saved this result: " : "Opens the thread behind this task: ") + Text("“\(thread)”").fontWeight(.semibold))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("The thread behind it was not found (or is archived). Opens a new Claude session with the result written out.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let j = job {
                Button { selection = j.id } label: {
                    HStack(spacing: 6) {
                        Image(systemName: j.source.symbol).foregroundStyle(j.source.color)
                        Text("Task: " + (j.dbId.map { "#\($0) " } ?? "") + j.scheduleText).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Divider()
            field(r.runStart != nil && r.runEnd != nil ? "Ran" : (r.from == .runLog ? "Ended" : "When"), r.whenText(now: store.now))
            if r.from != .runLog { field(r.from == .calendar ? "Closed" : "Saved", "\(Fmt.dayShort(r.saved)) \(Fmt.time(r.saved))") }
            if !r.machines.isEmpty { field("On", r.machines.map(Machines.title).joined(separator: ", ")) }
            if !r.session.isEmpty { field("Session", r.session) }
            if !r.kinds.isEmpty {
                field("Kind", r.kinds.map(ResultStore.kindTitle).joined(separator: ", ") + (r.kindGuessed ? "  (recognised from the text)" : ""))
            }
            if !r.speeds.isEmpty && r.numbers.isEmpty { field("Speeds in the text", r.speeds.joined(separator: ", ")) }
            if !r.numbers.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("NUMBERS").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(r.numbers, id: \.self) { n in
                        HStack {
                            Text(n.first ?? "").font(.system(size: 12))
                            Spacer()
                            Text(n.last ?? "").font(.system(size: 12, weight: .medium).monospacedDigit()).textSelection(.enabled)
                        }
                    }
                }
            }
            if !r.files.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("FILES").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(r.files, id: \.self) { f in
                        if FileManager.default.fileExists(atPath: f) {
                            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f)]) } label: {
                                Label(f, systemImage: "doc.text").font(.system(size: 11)).lineLimit(2).multilineTextAlignment(.leading)
                            }
                            .buttonStyle(.link).help("Show in Finder")
                        } else {
                            Text(f).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }
            if !r.details.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(r.from == .runLog ? "LAST OUTPUT" : "DETAILS").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Copy") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(r.details, forType: .string)
                        }
                        .controlSize(.mini)
                    }
                    Text(r.details.count > Self.shownText ? String(r.details.prefix(Self.shownText)) + "\n… (\(r.details.count - Self.shownText) more characters: Copy has all of it)" : r.details)
                        .font(.system(size: 11, design: r.from == .runLog ? .monospaced : .default))
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            } else if r.hasDetails {
                Text("Loading the long text…").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .task(id: result.id) {
            let r = result, jobs = store.jobs
            guard r.hasDetails, r.details.isEmpty else { return }
            let loaded = await Task.detached { ResultStore.full(r, jobs: jobs) }.value
            if loaded.id == result.id { full = loaded }
        }
    }

    private func field(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The results of one task, in the task's side panel.
struct TaskResults: View {
    @EnvironmentObject var store: Store
    let job: Job
    @Binding var selection: String?

    var body: some View {
        // a closed calendar entry already shows its own note at the top
        let mine = store.results(of: job).filter { $0.from != .calendar }
        if !mine.isEmpty {
            Divider()
            Text("RESULTS").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(mine.prefix(6)) { r in
                Button { selection = r.selectionId } label: {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: r.kind.symbol).font(.system(size: 11)).foregroundStyle(r.kind.color).frame(width: 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.whenText(now: store.now)).font(.system(size: 11, weight: .medium).monospacedDigit())
                            Text(r.summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if mine.count > 6 {
                Text("\(mine.count - 6) more in Results").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}
