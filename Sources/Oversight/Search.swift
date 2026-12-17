import Foundation

/// Search through everything Oversight knows: every task of every source (also calendar entries closed long ago,
/// cancelled or moved), every saved result with its report, and the whole run log of cron and launchd jobs.
///
/// Every word of the query must be found, in any field, case and accents ignored; "two words" in quotes stay
/// together. A hit whose words are all in its name, description, session, machines, status or result line is a
/// real hit; one where a word is only in a long text (a report, a job's output, a command line) is listed apart,
/// as "only mentioned in the text".
enum Search {
    enum Section: String, CaseIterable {
        case planned      // tasks that come up or repeat: calendar entries not over yet, cron, launchd, Claude tasks
        case past         // calendar entries that are over: done, partly done, failed, cancelled, moved, no result
        case results      // saved results and logged runs
        case mentioned    // any of these where a word is only in a long text

        var title: String {
            switch self {
            case .planned: return "COMING UP AND REPEATING"
            case .past: return "DONE, FAILED OR CANCELLED"
            case .results: return "RESULTS OF RUNS AND TESTS"
            case .mentioned: return "ONLY MENTIONED IN THE TEXT"
            }
        }
    }

    struct Hit: Identifiable {
        var id: String               // what a click selects: the task id, or "result:<id>"
        var section: Section
        var job: Job?
        var result: RunResult?
        var field = ""               // the field the words were found in, when it is not shown in the row
        var snippet = ""             // the text around them
        var when: Date               // results: when the run ended; past entries: their start; others: the next run
        var upcoming = false         // a task that is not over: it comes up, repeats or runs now
    }

    // MARK: filters: status and time

    /// The state of a hit, in the API's words: ok, partial, failed (results and calendar entries), planned, running,
    /// no_result, cancelled, moved (calendar entries), scheduled, background, paused (cron, launchd, Claude tasks).
    static func state(_ h: Hit, now: Date) -> String {
        if let r = h.result { return r.outcome }
        guard let j = h.job else { return "" }
        if j.source == .calendar {
            switch j.outcome(now: now) {
            case .upcoming: return "planned"
            case .running: return "running"
            case .unclosed: return "no_result"
            case .ok: return "ok"
            case .partial: return "partial"
            case .failed: return "failed"
            case .cancelled: return "cancelled"
            case .moved: return "moved"
            }
        }
        if !j.enabled { return "paused" }
        return j.isFrequent ? "background" : "scheduled"
    }

    /// The choices of the Status filter: name, title, the states it keeps.
    static let statuses: [(name: String, title: String, states: Set<String>)] = [
        ("all", "All statuses", []),
        ("failed", "Failed", ["failed"]),
        ("problems", "Failed or partly done", ["failed", "partial"]),
        ("partial", "Partly done", ["partial"]),
        ("ok", "Successful", ["ok"]),
        ("no_result", "Never ran or no result recorded", ["no_result"]),
        ("cancelled", "Cancelled or moved", ["cancelled", "moved"]),
        ("active", "Planned, running or scheduled", ["planned", "running", "scheduled", "background"]),
        ("running", "Running now", ["running"]),
        ("paused", "Paused or switched off", ["paused"]),
    ]
    static let statusAliases = ["successful": "ok", "done": "ok", "success": "ok", "partly_done": "partial",
                                "failed_or_partly_done": "problems", "never_ran": "no_result", "over_no_result": "no_result",
                                "moved": "cancelled", "planned": "active", "scheduled": "active"]
    static func statusName(_ raw: String) -> String? {
        let n = raw.lowercased().replacingOccurrences(of: " ", with: "_")
        let name = statusAliases[n] ?? n
        return statuses.contains { $0.name == name } ? name : nil
    }

    /// The choices of the When filter. Last N days: what ran, or was due, in those days (results and calendar
    /// entries that are over; a task that runs now). Next N days: tasks whose next run is in those days.
    static let windows: [(name: String, title: String, days: Double)] = [
        ("any", "Any time", 0), ("last1", "Last 24 hours", -1), ("last7", "Last 7 days", -7), ("last30", "Last 30 days", -30),
        ("next1", "Next 24 hours", 1), ("next7", "Next 7 days", 7),
    ]

    /// Whether a hit passes the filters. days < 0: the last -days days; days > 0: the next days; 0: any time.
    static func keep(_ h: Hit, status: String, days: Double, now: Date) -> Bool {
        let st = state(h, now: now)
        if status != "all", let g = statuses.first(where: { $0.name == status }), !g.states.contains(st) { return false }
        if days < 0 {
            if h.upcoming { return st == "running" }
            return h.when >= now.addingTimeInterval(days * 86400) && h.when <= now
        }
        if days > 0 {
            guard h.upcoming else { return false }
            return st == "running" || (h.when >= now && h.when <= now.addingTimeInterval(days * 86400))
        }
        return true
    }

    struct Answer {
        var query = ""
        var words: [String] = []
        var hits: [Hit] = []
        var runLogCapped = false     // more logged runs matched than were read
        var searchedTasks = 0
        var searchedResults = 0
        var took: TimeInterval = 0

        func hits(_ s: Section) -> [Hit] { hits.filter { $0.section == s } }
        var results: [RunResult] { hits.compactMap { $0.result } }
    }

    static let runLogLimit = 2000

    /// The words of a query. "two words" in quotes (straight or curly) stay one.
    static func words(_ q: String) -> [String] {
        var out: [String] = [], cur = "", quoted = false
        func flush() { let w = cur.trimmingCharacters(in: .whitespaces); if !w.isEmpty { out.append(w) }; cur = "" }
        for ch in q {
            if ch == "\"" || ch == "“" || ch == "”" { flush(); quoted.toggle(); continue }
            if ch.isWhitespace && !quoted { flush(); continue }
            cur.append(ch)
        }
        flush()
        var seen = Set<String>()
        return out.filter { seen.insert($0.lowercased()).inserted }
    }

    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    static func has(_ text: String, _ word: String) -> Bool { text.range(of: word, options: options) != nil }

    /// A field a word can be found in. Strong: it says what the thing is. Shown: the row shows it already.
    struct Field { let name: String; let text: String; let strong: Bool; let shown: Bool }

    /// nil when a word is nowhere. Else whether every word is in a strong field, and the field worth showing.
    static func match(_ fields: [Field], _ words: [String]) -> (strong: Bool, field: Field?, word: String)? {
        var strong = true
        var show: Field?, showWord = ""
        for w in words {
            guard let f = fields.first(where: { has($0.text, w) }) else { return nil }   // strong fields come first
            if !f.strong { strong = false }
            // show the field that explains the hit: a long text first, else a field the row does not show
            if !f.shown && (show == nil || (show!.strong && !f.strong)) { show = f; showWord = w }
        }
        return (strong, show, showWord)
    }

    /// The text around the first place the word is in, on one line.
    static func snippet(_ text: String, _ word: String, before: Int = 70, after: Int = 130) -> String {
        guard let r = text.range(of: word, options: options) else { return "" }
        let a = text.index(r.lowerBound, offsetBy: -before, limitedBy: text.startIndex) ?? text.startIndex
        let b = text.index(r.upperBound, offsetBy: after, limitedBy: text.endIndex) ?? text.endIndex
        var s = String(text[a..<b]).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        if a > text.startIndex, let sp = s.firstIndex(of: " "), s.distance(from: s.startIndex, to: sp) < 20 { s = String(s[s.index(after: sp)...]) }
        if b < text.endIndex, let sp = s.lastIndex(of: " "), s.distance(from: sp, to: s.endIndex) < 20 { s = String(s[..<sp]) }
        return (a > text.startIndex ? "…" : "") + s + (b < text.endIndex ? "…" : "")
    }

    // MARK: fields

    static func statusWords(_ j: Job, now: Date) -> String {
        if j.source == .calendar {
            let o = j.outcome(now: now)
            return "\(o.label) \(o.rawValue) \(Api.state(j, now: now))" + (o == .ok ? " ok" : "")
        }
        return j.enabled ? (j.isFrequent ? "background" : "scheduled") : "paused switched off"
    }

    static func fields(_ j: Job, now: Date) -> [Field] {
        let machines = Machines.columns(of: j)
        let launchd = j.source == .launchd
        return [
            Field(name: "title", text: j.title, strong: true, shown: true),
            // the row's second line shows a routine's description (launchd: its command); a calendar entry's "what" it does not
            Field(name: j.source == .calendar ? "what" : (launchd ? "command" : "description"), text: j.detail, strong: !launchd, shown: j.source != .calendar),
            Field(name: j.source == .calendar ? "session" : "name", text: j.owner, strong: true, shown: j.source == .calendar),
            Field(name: "uses", text: (j.uses.sorted() + j.restarts.sorted() + machines + machines.map(Machines.title)).joined(separator: " "), strong: true, shown: true),
            Field(name: "status", text: statusWords(j, now: now), strong: true, shown: true),
            Field(name: "number", text: j.dbId.map { "#\($0)" } ?? "", strong: true, shown: true),
            Field(name: "source", text: "\(j.source.label) \(j.source.chip) \(Api.sourceName(j.source))", strong: true, shown: true),
            Field(name: "note", text: j.note, strong: true, shown: false),
            Field(name: "script", text: j.place, strong: true, shown: false),
            Field(name: "line", text: j.raw, strong: false, shown: launchd || (j.source == .cron && j.detail.isEmpty && j.place.isEmpty)),
            Field(name: "folder", text: j.cwd, strong: false, shown: false),
        ]
    }

    static func fields(_ r: RunResult, task: Job?, text: String) -> [Field] {
        let log = r.from == .runLog
        let label = r.kind.label
        return [
            Field(name: "title", text: r.title, strong: true, shown: true),
            Field(name: "result", text: r.summary, strong: !log, shown: true),
            Field(name: "status", text: "\(r.outcome) \(label)" + (r.outcome == "ok" ? " done" : ""), strong: true, shown: true),
            Field(name: "task", text: task.map { "\($0.title) \($0.source == .launchd ? "" : $0.detail) \($0.owner)" } ?? "", strong: true, shown: false),
            Field(name: "session", text: r.session, strong: true, shown: false),
            Field(name: "machine", text: (r.machines + r.machines.map(Machines.title)).joined(separator: " "), strong: true, shown: true),
            Field(name: "numbers", text: r.numbers.map { $0.joined(separator: " ") }.joined(separator: "  "), strong: true, shown: false),
            Field(name: "kind", text: r.kinds.map { "\($0) \(ResultStore.kindTitle($0))" }.joined(separator: " "), strong: true, shown: true),
            Field(name: "source", text: r.from.label + (log ? " run_log" : (r.from == .saved ? " saved" : " calendar")), strong: true, shown: true),
            Field(name: log ? "output" : "report", text: text, strong: false, shown: false),
            Field(name: "files", text: r.files.joined(separator: "  "), strong: false, shown: false),
        ]
    }

    // MARK: search

    /// Every task once: the live list (with its links between repeats) plus calendar entries closed long ago.
    static func allTasks(jobs: [Job], calendarAll: [Job]) -> [Job] {
        let ids = Set(jobs.map { $0.id })
        return jobs + calendarAll.filter { !ids.contains($0.id) }
    }

    static func run(_ query: String, jobs: [Job], calendarAll: [Job], results: [RunResult], now: Date) -> Answer {
        let t0 = Date()
        var a = Answer(query: query, words: words(query))
        let w = a.words
        guard !w.isEmpty else { return a }
        let tasks = allTasks(jobs: jobs, calendarAll: calendarAll)
        let byId = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        a.searchedTasks = tasks.count

        // tasks
        for j in tasks {
            guard let m = match(fields(j, now: now), w) else { continue }
            let o = j.outcome(now: now)
            let past = j.source == .calendar && (!j.closed.isEmpty || o == .unclosed)
            var when = j.nextOccurrence(after: now)?.start ?? j.lastRun ?? .distantFuture
            if j.source == .calendar, case .fixed(let s, _) = j.schedule, past || !j.isRecurring { when = s }
            var h = Hit(id: j.id, section: m.strong ? (past ? .past : .planned) : .mentioned, job: j, when: when, upcoming: !past)
            if let f = m.field { h.field = f.name; h.snippet = snippet(f.text, m.word) }
            a.hits.append(h)
        }

        // saved results, with their reports (a calendar note is already its calendar entry, above)
        let saved = results.filter { $0.from == .saved }
        let reports = ResultStore.savedDetails(matching: w)
        for r in saved {
            guard let m = match(fields(r, task: byId[r.task], text: reports[r.id] ?? ""), w) else { continue }
            var h = Hit(id: r.selectionId, section: m.strong ? .results : .mentioned, result: r, when: r.when)
            if let f = m.field { h.field = f.name; h.snippet = snippet(f.text, m.word) }
            a.hits.append(h)
        }

        // the whole run log
        let (logged, capped) = ResultStore.searchRunLog(w, jobs: tasks, fieldsOf: { j in fields(j, now: now) }, limit: runLogLimit)
        a.runLogCapped = capped
        for (r, output) in logged {
            guard let m = match(fields(r, task: byId[r.task], text: output), w) else { continue }
            var h = Hit(id: r.selectionId, section: m.strong ? .results : .mentioned, result: r, when: r.when)
            if let f = m.field { h.field = f.name; h.snippet = snippet(f.text, m.word) }
            a.hits.append(h)
        }
        a.searchedResults = saved.count + ResultStore.runLogCount(tasks)

        a.hits.sort { x, y in
            if x.section != y.section { return Section.allCases.firstIndex(of: x.section)! < Section.allCases.firstIndex(of: y.section)! }
            if x.section == .planned { return x.when < y.when }                        // next run first
            if x.section == .mentioned && (x.job == nil) != (y.job == nil) { return x.job != nil }   // tasks, then results
            return x.when > y.when                                                     // newest first
        }
        a.took = Date().timeIntervalSince(t0)
        return a
    }
}

// MARK: - the stores, searched in SQL first

extension ResultStore {
    /// `%word%` for LIKE, with % and _ taken as themselves.
    static func like(_ word: String) -> String {
        let w = word.folding(options: .diacriticInsensitive, locale: nil)      // LIKE does not ignore accents
        return "%" + w.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
    }

    /// The reports of saved results that hold any of the words, by result id.
    static func savedDetails(matching words: [String]) -> [String: String] {
        guard !words.isEmpty, let db = open(write: false) else { return [:] }
        let cond = words.map { _ in "details like ? escape '\\'" }.joined(separator: " or ")
        var out: [String: String] = [:]
        for r in db.rows("select id, details from results where removed = '' and (\(cond))", words.map(like)) {
            if let id = r["id"] { out[id] = r["details"] ?? "" }
        }
        return out
    }

    static func runLogCount(_ jobs: [Job]) -> Int {
        guard let path = logDB(jobs), let db = SQLite(path) else { return 0 }
        return Int(db.rows("select count(*) as n from cron_history").first?["n"] ?? "0") ?? 0
    }

    /// Logged runs, from the start of the log, where every word is in the job's name, its task, its output or its
    /// status. Newest first, at most `limit`. Jobs that run many times a day: only their failed runs.
    /// Each run comes with its whole output, to search in and to quote from.
    static func searchRunLog(_ words: [String], jobs: [Job], fieldsOf: (Job) -> [Search.Field], limit: Int) -> ([(RunResult, String)], Bool) {
        guard !words.isEmpty, let path = logDB(jobs), let db = SQLite(path) else { return ([], false) }
        let byName = byLogName(jobs)
        let dayAgo = Int(Date().timeIntervalSince1970 - 86400)
        var frequent = Set(db.rows("select job_id, count(*) as n from cron_history where ran_at >= ? group by job_id", [dayAgo])
            .filter { Int($0["n"] ?? "0") ?? 0 > manyRuns }.compactMap { $0["job_id"] })
        for (n, j) in byName where j.isFrequent { frequent.insert(n) }
        // Words every run has in some field (its status, machine, kind of result) do not narrow the SQL.
        let always = "ok failed done exit_code run log run_log \(Machines.this) \(Machines.title(Machines.this))"
        var conds: [String] = [], args: [Any?] = []
        for w in words where !Search.has(always, w) {
            let names = byName.filter { _, j in fieldsOf(j).contains { $0.strong && Search.has($0.text, w) } }.map { $0.key }
            var c = "job_id like ? escape '\\' or output_tail like ? escape '\\'"
            args += [like(w), like(w)]
            if !names.isEmpty { c += " or job_id in (" + names.map { _ in "?" }.joined(separator: ",") + ")"; args += names }
            conds.append("(\(c))")
        }
        if !frequent.isEmpty {
            conds.append("(exit_code != 0 or job_id not in (" + frequent.map { _ in "?" }.joined(separator: ",") + "))")
            args += Array(frequent)
        }
        let sql = "select id, job_id, ran_at, exit_code, output_tail from cron_history"
            + (conds.isEmpty ? "" : " where " + conds.joined(separator: " and ")) + " order by ran_at desc limit \(limit)"
        let rows = db.rows(sql, args)
        let out: [(RunResult, String)] = rows.compactMap { r in
            var shown = r
            shown["tail"] = String((r["output_tail"] ?? "").suffix(tailLength))
            return logged(shown, jobs: byName, details: false).map { ($0, r["output_tail"] ?? "") }
        }
        return (out, rows.count >= limit)
    }
}

// MARK: - API: oversight search WORDS

extension Api {
    static func search(_ snap: Store.Snapshot, _ q: [String: String]) -> (Int, Any) {
        let text = (q["q"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return (400, ["error": "give words to search for: search backup, or /search?q=backup"]) }
        let limit = Int(q["limit"] ?? "100") ?? 0
        guard (1...2000).contains(limit) else { return (400, ["error": "limit must be 1 to 2000"]) }
        let scope = (q["in"] ?? "all").lowercased()
        guard ["all", "tasks", "results"].contains(scope) else { return (400, ["error": "in must be all, tasks or results"]) }
        var status = "all"
        if let raw = q["status"] {
            guard let n = Search.statusName(raw) else {
                return (400, ["error": "status must be one of: " + Search.statuses.map { $0.name }.joined(separator: ", ")])
            }
            status = n
        }
        var days = 0.0
        if let d = q["days"] {
            guard let n = Double(d), n >= 1, n <= 3660 else { return (400, ["error": "days must be 1 to 3660 (the last N days)"]) }
            days = -n
        }
        if let d = q["next"] {
            guard q["days"] == nil else { return (400, ["error": "give --days (the last N days) or --next (the next N days), not both"]) }
            guard let n = Double(d), n >= 1, n <= 400 else { return (400, ["error": "next must be 1 to 400 (the next N days)"]) }
            days = n
        }
        var a = Search.run(text, jobs: snap.jobs, calendarAll: snap.calendarAll, results: snap.results, now: snap.now)
        let before = a.hits.count
        a.hits = a.hits.filter { Search.keep($0, status: status, days: days, now: snap.now) }
        func found(_ h: Search.Hit) -> [String: Any] {
            var d: [String: Any]
            if let j = h.job { d = task(j, now: snap.now, full: false); d["type"] = "task"; if !j.detail.isEmpty && j.detail != j.title { d["what"] = j.detail } }
            else if let r = h.result { d = resultDict(r, full: false); d["type"] = "result" }
            else { d = [:] }
            if !h.field.isEmpty { d["found_in"] = h.field; d["text_around"] = h.snippet }
            if h.result != nil { d["state"] = Search.state(h, now: snap.now) }
            return d
        }
        func list(_ s: Search.Section) -> [[String: Any]] {
            a.hits(s).filter { scope == "all" || (scope == "tasks") == ($0.job != nil) }.prefix(limit).map(found)
        }
        func count(_ s: Search.Section) -> Int { a.hits(s).filter { scope == "all" || (scope == "tasks") == ($0.job != nil) }.count }
        var d: [String: Any] = [
            "query": text, "words": a.words, "now": ts(snap.now), "took_ms": Int(a.took * 1000),
            "counts": ["tasks": count(.planned), "past_tasks": count(.past), "results": count(.results), "only_mentioned": count(.mentioned)],
            "searched": "\(a.searchedTasks) tasks (every calendar entry, also the ones closed long ago; cron; launchd; Claude scheduled tasks) and \(a.searchedResults) results (saved results with their reports, and the whole run log). A calendar note is searched as part of its calendar entry.",
            "how": "every word must be found, case and accents ignored; \"two words\" in quotes stay together. tasks: come up or repeat. past_tasks: calendar entries that are over (done, failed, cancelled, moved). results: saved results and logged runs, newest first. only_mentioned: a word is only in a long text (a report, a job's output, a command line). Jobs that run many times a day: only their failed runs.",
        ]
        if scope != "results" { d["tasks"] = list(.planned); d["past_tasks"] = list(.past) }
        if scope != "tasks" { d["results"] = list(.results) }
        d["only_mentioned"] = list(.mentioned)
        if status != "all" || days != 0 {
            var f: [String: Any] = ["left_out": before - a.hits.count]
            if status != "all" { f["status"] = status }
            if days < 0 { f["last_days"] = Int(-days) }
            if days > 0 { f["next_days"] = Int(days) }
            d["filters"] = f
        }
        if a.runLogCapped { d["run_log_capped"] = "more logged runs matched than the \(Search.runLogLimit) newest that were read: add a word" }
        if [Search.Section.planned, .past, .results, .mentioned].contains(where: { count($0) > limit }) { d["limit"] = limit }
        return (200, d)
    }
}
