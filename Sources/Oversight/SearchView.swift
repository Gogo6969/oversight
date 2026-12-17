import AppKit
import SwiftUI

/// Marks the words of a search in a text.
enum Highlight {
    static func make(_ s: String, _ words: [String]) -> AttributedString {
        var a = AttributedString(s)
        for w in words where !w.isEmpty {
            var from = a.startIndex
            while from < a.endIndex, let r = a[from...].range(of: w, options: Search.options) {
                a[r].backgroundColor = Color.yellow.opacity(0.42)
                a[r].foregroundColor = Color.primary
                from = r.upperBound
            }
        }
        return a
    }
}

/// What the search field found, in everything: tasks that come up or repeat, calendar entries that are over,
/// results of runs and tests, and what only mentions the words in a long text.
struct SearchView: View {
    @EnvironmentObject var store: Store
    @Binding var selection: String?
    let query: String
    /// Leaves the search for a view (results, compare) with that view's filter set to the query.
    let go: (String) -> Void
    @State private var answer: Search.Answer?
    @State private var busy = false
    @State private var scope = "all"                       // all | tasks | results
    @State private var closed: Set<Search.Section> = [.mentioned]
    @AppStorage("searchStatus") private var status = "all"         // a name of Search.statuses
    @AppStorage("searchWhen") private var when = "any"             // a name of Search.windows
    @AppStorage("compareFilter") private var compareFilter = ""
    @AppStorage("resultsFilter") private var resultsFilter = ""
    @AppStorage("resultsShow") private var resultsShow = "all"
    @AppStorage("resultsKind") private var resultsKind = ""
    @AppStorage("resultsMachine") private var resultsMachine = ""
    @AppStorage("resultsDays") private var resultsDays = 0
    @AppStorage("resultsSession") private var resultsSession = ""
    @AppStorage("resultsLatest") private var resultsLatest = false
    @AppStorage("compareKind") private var compareKind = ResultStore.modelTest
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let a = answer
        VStack(spacing: 0) {
            header(a)
            filterBar(a)
            Divider()
            if let a, a.query == query || !busy {
                if shown(a).isEmpty { empty(a) } else { list(a) }
            } else {
                ProgressView("Searching…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: query + "|" + (store.loadedAt.map { String($0.timeIntervalSince1970) } ?? "")) {
            try? await Task.sleep(nanoseconds: 220_000_000)           // typing: wait for a pause
            if Task.isCancelled { return }
            busy = true
            let jobs = store.jobs, all = store.calendarAll, results = store.results, now = store.now, q = query
            let found = await Task.detached(priority: .userInitiated) {
                Search.run(q, jobs: jobs, calendarAll: all, results: results, now: now)
            }.value
            if Task.isCancelled { return }
            // results older than the lists keep (the run log beyond 14 days) open in the side panel and the large window
            store.found = Dictionary(found.results.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
            answer = found
            busy = false
        }
    }

    private var days: Double { Search.windows.first { $0.name == when }?.days ?? 0 }
    private var filtered: Bool { status != "all" || when != "any" }
    /// In the chosen scope (everything, tasks, results) and through the Status and When filters.
    private func inScope(_ h: Search.Hit) -> Bool {
        (scope == "all" || (scope == "tasks") == (h.job != nil)) && Search.keep(h, status: status, days: days, now: store.now)
    }
    private func shown(_ a: Search.Answer) -> [Search.Hit] { a.hits.filter(inScope) }

    // MARK: filters

    private func filterBar(_ a: Search.Answer?) -> some View {
        let all = a?.hits.filter { scope == "all" || (scope == "tasks") == ($0.job != nil) } ?? []
        let now = store.now
        let left = all.count - all.filter { Search.keep($0, status: status, days: days, now: now) }.count
        return HStack(spacing: 8) {
            Menu {
                ForEach(Search.statuses, id: \.name) { s in
                    // how many of what is found (in this time span) each choice keeps
                    let n = s.name == "all" ? all.filter { Search.keep($0, status: "all", days: days, now: now) }.count
                        : all.filter { Search.keep($0, status: s.name, days: days, now: now) }.count
                    Button { status = s.name } label: {
                        if status == s.name { Label("\(s.title)  (\(n))", systemImage: "checkmark") } else { Text("\(s.title)  (\(n))") }
                    }
                    .disabled(n == 0 && s.name != "all" && status != s.name)
                    if s.name == "all" || s.name == "cancelled" { Divider() }
                }
            } label: {
                pill(Search.statuses.first { $0.name == status }?.title ?? "All statuses", symbol: "circle.lefthalf.filled", active: status != "all")
            }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
            .help("Only what is in this state. Failed, partly done and successful: runs, tests and calendar entries. Never ran or no result recorded: calendar entries whose time is over with nothing recorded. Planned, running or scheduled, and paused: tasks.")
            Menu {
                ForEach(Search.windows, id: \.name) { w in
                    Button { when = w.name } label: {
                        if when == w.name { Label(w.title, systemImage: "checkmark") } else { Text(w.title) }
                    }
                    if w.name == "any" || w.name == "last30" { Divider() }
                }
            } label: {
                pill(Search.windows.first { $0.name == when }?.title ?? "Any time", symbol: "calendar", active: when != "any")
            }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
            .help("Last 24 hours, 7 or 30 days: what ran or was due then (runs, tests, calendar entries), and what runs now. Next 24 hours or 7 days: tasks whose next run comes then.")
            if filtered {
                if left > 0 { Text("\(left) left out by the filters").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary) }
                Button("Clear filters") { status = "all"; when = "any" }.controlSize(.small)
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12).padding(.top, 0).padding(.bottom, 6)
    }

    private func pill(_ value: String, symbol: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10))
            Text(value).font(.system(size: 11, weight: active ? .semibold : .regular)).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(active ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.07)))
        .contentShape(Capsule())
    }

    // MARK: header

    private func header(_ a: Search.Answer?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            Text("“\(query.trimmingCharacters(in: .whitespaces))”").font(.system(size: 13, weight: .semibold)).lineLimit(1)
            if let a {
                Text(counts(a)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            if busy { ProgressView().controlSize(.mini) }
            Spacer(minLength: 8)
            Picker("", selection: $scope) {
                Text("Everything").tag("all"); Text("Tasks").tag("tasks"); Text("Results").tag("results")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Everything: tasks and results. Tasks: what is planned, repeats or was in the calendar. Results: what came out of runs and tests.")
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func counts(_ a: Search.Answer) -> String {
        var parts: [String] = []
        let tasks = a.hits.filter { $0.job != nil && $0.section != .mentioned && inScope($0) }.count
        let results = a.hits(.results).filter(inScope).count
        if scope != "results" { parts.append("\(tasks) task\(tasks == 1 ? "" : "s")") }
        if scope != "tasks" { parts.append("\(results) result\(results == 1 ? "" : "s")") }
        let more = a.hits(.mentioned).filter(inScope).count
        if more > 0 { parts.append("\(more) more only mention it") }
        return parts.joined(separator: " · ")
    }

    // MARK: list

    private func list(_ a: Search.Answer) -> some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(Search.Section.allCases, id: \.self) { s in
                    let hits = a.hits(s).filter(inScope)
                    if !hits.isEmpty {
                        Section {
                            if !closed.contains(s) {
                                ForEach(hits) { h in
                                    row(h, a.words)
                                    Divider().opacity(0.4)
                                }
                            }
                        } header: {
                            sectionHeader(s, hits, a)
                        }
                    }
                }
                footer(a)
            }
        }
    }

    @ViewBuilder private func row(_ h: Search.Hit, _ words: [String]) -> some View {
        if let j = h.job {
            SearchTaskRow(job: j, hit: h, words: words, now: store.now, selected: selection == h.id)
                .onTapGesture(count: 2) { selection = h.id; ClaudeLink.open(j) }
                .simultaneousGesture(TapGesture().onEnded { selection = h.id })
                .contextMenu {
                    Button("Open in Claude") { ClaudeLink.open(j) }
                    Button("Start a new Claude session about it") { ClaudeLink.open(j, forceNew: true) }
                }
        } else if let r = h.result {
            ResultRow(result: r, selected: selection == h.id, dated: true, words: words, found: (h.field, h.snippet))
                .onTapGesture(count: 2) { selection = h.id; openWindow(id: "result", value: r.id) }
                .simultaneousGesture(TapGesture().onEnded { selection = h.id })
                .contextMenu {
                    Button("Open in a large window") { openWindow(id: "result", value: r.id) }
                    Button("Open in Claude") { ClaudeLink.open(r, job: store.job(r.task)) }
                    if let j = store.job(r.task) { Button("Show the task") { selection = j.id } }
                }
        }
    }

    private func sectionHeader(_ s: Search.Section, _ hits: [Search.Hit], _ a: Search.Answer) -> some View {
        let failed = hits.filter { $0.result?.outcome == "failed" || $0.job?.outcome(now: store.now) == .failed }.count
        let partial = hits.filter { $0.result?.outcome == "partial" || $0.job?.outcome(now: store.now) == .partial }.count
        let withNumbers = hits.contains { $0.result?.numbers.contains { $0.count == 2 && $0[0] != "exit_code" } ?? false }
        return HStack(spacing: 6) {
            Button {
                if closed.contains(s) { closed.remove(s) } else { closed.insert(s) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: closed.contains(s) ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .bold)).frame(width: 10)
                    Text(s.title).font(.system(size: 11, weight: .semibold))
                    Text("\(hits.count)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).background(Capsule().fill(Color.primary.opacity(0.08)))
                    if failed > 0 { Text("\(failed) failed").font(.system(size: 11, weight: .medium)).foregroundStyle(.red) }
                    if partial > 0 { Text("\(partial) partly done").font(.system(size: 11, weight: .medium)).foregroundStyle(.orange) }
                    Text(hint(s)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if s == .results {
                if withNumbers {
                    Button("Compare the numbers") {
                        compareFilter = query.trimmingCharacters(in: .whitespaces)
                        if !hits.contains(where: { $0.result?.isModelTest ?? false }) { compareKind = "" }   // all results with numbers
                        go("compare")
                    }
                        .help("The Compare tab, showing only lines that hold “\(query)”")
                }
                Button("Open in Results") {
                    // the Results tab with only this filter: other filters left set there could hide what was found
                    resultsFilter = query.trimmingCharacters(in: .whitespaces)
                    resultsShow = "all"; resultsKind = ""; resultsMachine = ""; resultsDays = 0; resultsSession = ""; resultsLatest = false
                    go("results")
                }
                .help("The Results tab with “\(query)” as its filter and no other, to narrow down by kind, machine, day or session there (it holds the run log of the last 14 days)")
            }
        }
        .controlSize(.mini)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func hint(_ s: Search.Section) -> String {
        switch s {
        case .planned: return "next run first"
        case .past: return "calendar entries that are over, newest first"
        case .results: return "saved results and logged runs, newest first"
        case .mentioned: return "a word is only in a long text: a report, a job's output, a command line"
        }
    }

    private func footer(_ a: Search.Answer) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Searched \(a.searchedTasks) tasks (every calendar entry, also the ones closed long ago; cron; launchd; Claude tasks) and \(a.searchedResults.formatted()) results (saved results with their reports, and the whole run log) in \(String(format: "%.2f", a.took)) s.")
            Text("Every word must be found, in any field; \"two words\" in quotes stay together. Jobs that run many times a day show only their failed runs. A calendar note is found with its calendar entry.")
            if a.runLogCapped {
                Text("More logged runs hold these words than the \(Search.runLogLimit) newest shown: add a word to narrow it down.").foregroundStyle(.orange)
            }
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private func empty(_ a: Search.Answer) -> some View {
        VStack(spacing: 8) {
            Text("Nothing found for “\(query.trimmingCharacters(in: .whitespaces))”" + (scope == "all" ? "" : (scope == "tasks" ? " among the tasks" : " among the results")) + (filtered && !a.hits.isEmpty ? " with these filters." : "."))
                .font(.system(size: 13, weight: .medium))
            if filtered && !a.hits.isEmpty {
                Button("Clear filters (\(a.hits.filter { scope == "all" || (scope == "tasks") == ($0.job != nil) }.count) found without them)") { status = "all"; when = "any" }.controlSize(.small)
            }
            if scope != "all" && !a.hits.isEmpty {
                Button("Show everything") { scope = "all" }.controlSize(.small)
            }
            Text("Searched \(a.searchedTasks) tasks and \(a.searchedResults.formatted()) results. Every word must be found; try fewer words.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One task in the search: what it is, where the words were, and when it runs or ran.
struct SearchTaskRow: View {
    let job: Job
    let hit: Search.Hit
    let words: [String]
    let now: Date
    let selected: Bool

    var body: some View {
        let j = job
        let o = j.outcome(now: now)
        let calendarState = j.source == .calendar && o != .upcoming
        HStack(spacing: 10) {
            Image(systemName: calendarState ? o.symbol : j.source.symbol).font(.system(size: 13))
                .foregroundStyle(calendarState ? o.color : j.source.color).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(Highlight.make(j.title, words)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(j.source.chip).font(.system(size: 10)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(j.source.color.opacity(0.16)))
                        .fixedSize()
                }
                Text(Highlight.make(subtitle, words)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                if !hit.snippet.isEmpty { FoundLine(field: hit.field, text: hit.snippet, words: words) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(whenText).font(.system(size: 12).monospacedDigit()).lineLimit(1)
                Text(statusText).font(.system(size: 11, weight: calendarState ? .medium : .regular))
                    .foregroundStyle(calendarState ? o.color : .secondary).lineLimit(1)
            }
            .frame(width: 200, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(selected ? Color.accentColor.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
        .opacity(j.enabled ? 1 : 0.6)
    }

    private var subtitle: String {
        let j = job
        switch j.source {
        case .calendar:
            var s = "#\(j.dbId ?? 0) · \(j.owner)"
            if !j.uses.isEmpty { s += " · uses \(j.uses.sorted().joined(separator: ", "))" }
            if !j.restarts.isEmpty { s += " · restarts \(j.restarts.sorted().joined(separator: ", "))" }
            return s
        case .claude: return j.detail.isEmpty ? (j.cwd.isEmpty ? "Claude scheduled task" : (j.cwd as NSString).lastPathComponent) : j.detail
        case .cron: return j.detail.isEmpty ? (j.place.isEmpty ? j.raw : j.place) : j.detail
        case .launchd: return j.raw
        }
    }

    private var whenText: String {
        let j = job
        if j.source == .calendar, case .fixed(let s, let rep) = j.schedule, rep == .none || !j.closed.isEmpty {
            return Fmt.window(DateInterval(start: s, duration: j.duration), now: now)
        }
        if j.enabled, j.closed.isEmpty, let n = j.nextOccurrence(after: now) { return Fmt.window(n, estimated: j.estimated, now: now) }
        if let lr = j.lastRun { return "last \(Fmt.window(DateInterval(start: lr, duration: 60), estimated: true, now: now))" }
        return ""
    }

    private var statusText: String {
        let j = job
        if j.source == .calendar {
            let o = j.outcome(now: now)
            if o != .upcoming { return o.label }
            return j.isRecurring ? j.scheduleText : "Planned"
        }
        return j.enabled ? j.scheduleText : "Off · " + j.scheduleText
    }
}

/// "OUTPUT  …the text around the words…": where a search found its words, when the row does not show it.
struct FoundLine: View {
    let field: String
    let text: String
    let words: [String]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(field.uppercased()).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.07)))
                .fixedSize()
            Text(Highlight.make(text, words)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

/// A small filter field for one view's own list (the search field at the top searches everything).
struct FilterField: View {
    @Binding var text: String
    let prompt: String
    let help: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal.decrease").font(.system(size: 10)).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 11)).frame(width: 110)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 10)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Clear the filter")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(text.isEmpty ? Color.primary.opacity(0.07) : Color.accentColor.opacity(0.25)))
        .help(help)
    }
}
