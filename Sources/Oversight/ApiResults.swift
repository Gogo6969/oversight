import Foundation

/// Results of runs and tests in the API: reading them, and the one thing the API writes (saving a result).
extension Api {
    static let maxBody = 1_000_000

    // MARK: reading

    static func resultDict(_ r: RunResult, full: Bool) -> [String: Any] {
        var d: [String: Any] = ["id": r.number.map { $0 as Any } ?? r.id, "from": r.from.rawValue, "title": r.title, "outcome": r.outcome,
                                "summary": r.summary, "saved": ts(r.saved)]
        if !r.task.isEmpty { d["task"] = r.task }
        if let s = r.runStart { d["run_start"] = ts(s) }
        if let e = r.runEnd { d["run_end"] = ts(e) }
        if !r.machines.isEmpty { d["machines"] = r.machines }
        if !r.session.isEmpty { d["session"] = r.session }
        if !r.numbers.isEmpty {
            var n: [String: Any] = [:]
            for p in r.numbers where p.count == 2 { n[p[0]] = figure(p[1]) }
            d["numbers"] = n
        }
        if !r.files.isEmpty { d["files"] = r.files }
        if !r.kinds.isEmpty {
            d["kinds"] = r.kinds
            if r.kindGuessed { d["kind_recognised_from_text"] = true }
        }
        if !r.speeds.isEmpty { d["speeds_in_text"] = r.speeds }
        if r.removed { d["removed"] = true; if !r.removedNote.isEmpty { d["removed_note"] = r.removedNote } }
        guard full else {
            if r.hasDetails { d["has_details"] = true }
            return d
        }
        if !r.details.isEmpty { d["details"] = r.details }
        if !r.cwd.isEmpty { d["folder"] = r.cwd }
        if !r.sessionId.isEmpty {
            d["claude_session"] = r.sessionId
            if let live = ClaudeLink.liveSession(r.sessionId) {
                d["claude_thread"] = live.title
                d["open_link"] = "claude://code/continue?session=\(live.id)"
            }
        }
        return d
    }

    /// "127" -> 127, "41.5" -> 41.5, "127 tok/s" stays text.
    static func figure(_ s: String) -> Any {
        if let i = Int(s) { return i }
        if let x = Double(s), x.isFinite { return x }
        return s
    }

    static func taskId(_ raw: String) -> String {
        var id = raw.trimmingCharacters(in: .whitespaces)
        if id.hasPrefix("#") { id.removeFirst() }
        if Int(id) != nil { id = "db:" + id }
        return id
    }

    static func findJob(_ id: String, _ snap: Store.Snapshot) -> Job? {
        snap.jobs.first { $0.id == id } ?? snap.calendarAll.first { $0.id == id }
    }

    static func results(_ snap: Store.Snapshot, _ q: [String: String]) -> (Int, Any) {
        let days = Int(q["days"] ?? "14") ?? 0
        guard (1...366).contains(days) else { return (400, ["error": "days must be 1 to 366"]) }
        let limit = Int(q["limit"] ?? "100") ?? 0
        guard (1...1000).contains(limit) else { return (400, ["error": "limit must be 1 to 1000"]) }
        var wanted: Set<String>? = nil
        if let o = q["outcome"]?.lowercased() {
            let set = Set(o.split(separator: ",").map { outcomeName(String($0)) ?? "?" })
            guard set.isSubset(of: Set(ResultStore.outcomes)) else { return (400, ["error": "outcome must be ok, partial or failed"]) }
            wanted = set
        }
        var from: RunResult.From? = nil
        if let f = q["from"]?.lowercased() {
            guard let v = RunResult.From(rawValue: f) else { return (400, ["error": "from must be saved, calendar or run_log"]) }
            from = v
        }
        let task = q["task"].map(taskId)
        var kind: String? = nil
        if let k = q["kind"] {
            guard let name = ResultStore.kindName(k) else { return (400, ["error": "kind is a short tag, for example model-test (tests of LLMs and of inference engines)"]) }
            kind = name
        }
        let session = q["session"]?.lowercased()
        let latest = q["latest"] != nil
        let machine = q["for"]?.lowercased()
        let text = q["q"]?.lowercased() ?? ""
        let removed = q["removed"] != nil
        var all = snap.results
        if Double(days) > ResultStore.cronDays || removed {
            all = ResultStore.all(calendar: snap.calendarAll, jobs: snap.jobs, now: snap.now, cronDays: max(Double(days), ResultStore.cronDays), removed: removed)
        }
        let since = snap.now.addingTimeInterval(-Double(days) * 86400)
        var seen = Set<String>()
        let hits = all.filter { r in
            if r.when < since { return false }
            if let k = kind, !r.kinds.contains(k) { return false }
            if let s = session, r.session.lowercased() != s { return false }
            if let t = task, r.task != t { return false }
            if let w = wanted, !w.contains(r.outcome) { return false }
            if let f = from, r.from != f { return false }
            if let m = machine, !r.machines.contains(m) { return false }
            if !text.isEmpty {
                let hay = "\(r.title) \(r.summary) \(r.session) \(r.task) \(r.numbers.map { $0.joined(separator: "=") }.joined(separator: " "))".lowercased()
                if !hay.contains(text) { return false }
            }
            // --latest: the newest result of each task (a run that is no task counts by its title)
            if latest, !seen.insert(r.task.isEmpty ? "title:" + r.title : r.task).inserted { return false }
            return true
        }
        var counts: [String: Int] = ["ok": 0, "partial": 0, "failed": 0]
        for r in hits { counts[r.outcome, default: 0] += 1 }
        return (200, [
            "now": ts(snap.now), "days": days, "matching": hits.count, "count": min(hits.count, limit), "outcomes": counts,
            "results": hits.prefix(limit).map { resultDict($0, full: false) },
        ] as [String: Any])
    }

    static func result(_ snap: Store.Snapshot, _ q: [String: String]) -> (Int, Any) {
        var id = (q["id"] ?? "").trimmingCharacters(in: .whitespaces)
        if id.hasPrefix("#") { id.removeFirst() }
        guard !id.isEmpty else { return (400, ["error": "give an id: result 12 (ids are in `results`)"]) }
        guard let r = ResultStore.one(id, calendar: snap.calendarAll, jobs: snap.jobs, now: snap.now) else {
            return (404, ["error": "no result with id \"\(id)\""])
        }
        var d = resultDict(r, full: true)
        if let j = findJob(r.task, snap) { d["task_now"] = brief(j, now: snap.now) }
        return (200, d)
    }

    /// The numbers of results side by side: one line per thing measured in one run.
    static func compare(_ snap: Store.Snapshot, _ q: [String: String]) -> (Int, Any) {
        let days = Int(q["days"] ?? "366") ?? 0
        guard (1...366).contains(days) else { return (400, ["error": "days must be 1 to 366"]) }
        var kind: String? = ResultStore.modelTest
        if let k = q["kind"] {
            if k.lowercased() == "all" { kind = nil }
            else if let name = ResultStore.kindName(k) { kind = name }
            else { return (400, ["error": "kind is model-test (the default), another tag, or all"]) }
        }
        let task = q["task"].map(taskId)
        let text = q["q"]?.lowercased() ?? ""
        let since = snap.now.addingTimeInterval(-Double(days) * 86400)
        let runs = snap.results.filter { r in
            r.when >= since && (kind == nil || r.kinds.contains(kind!)) && (task == nil || r.task == task!)
        }
        var c = Comparison.make(runs)
        if !text.isEmpty { c.rows = c.rows.filter { "\($0.thing) \($0.result.title) \($0.result.session)".lowercased().contains(text) } }
        let used = c.measures.filter { m in c.rows.contains { $0.values[m] != nil } }
        let best = c.best(in: c.rows)
        var lines: [[String: Any]] = []
        for g in c.byThing() {
            for (i, row) in g.rows.enumerated() {
                var values: [String: Any] = [:], change: [String: Any] = [:]
                for (m, v) in row.values {
                    values[m] = figure(v)
                    if let x = Comparison.number(v), let old = g.rows[..<i].last(where: { $0.values[m] != nil })?.values[m].flatMap(Comparison.number), old != 0, x != old {
                        change[m] = ((x - old) / abs(old) * 1000).rounded() / 10
                    }
                }
                var d: [String: Any] = ["thing": row.thing, "result": row.result.number.map { $0 as Any } ?? row.result.id, "title": row.result.title,
                                        "when": ts(row.result.when), "outcome": row.result.outcome, "values": values]
                if row.whole { d["about_the_whole_run"] = true }
                if !change.isEmpty { d["change_percent_from_the_run_before"] = change }
                lines.append(d)
            }
        }
        return (200, [
            "now": ts(snap.now), "days": days, "kind": kind ?? "all", "results_compared": Set(c.rows.map { $0.result.id }).count,
            "measures": used.map { m -> [String: Any] in
                let x = NumberGrid.measure(m), dir = Comparison.better(m)
                var d: [String: Any] = ["name": m, "title": x.title, "unit": x.unit, "better": dir > 0 ? "higher" : (dir < 0 ? "lower" : "not judged")]
                if let b = best[m] { d["best"] = b }
                return d
            },
            "lines": lines,
            "read_it": "lines are grouped by thing measured, oldest run first; a thing is the start of a number's name (mxfp4_0318 in mxfp4_0318_first32k_s), a measure its end. Only results with numbers take part.",
        ] as [String: Any])
    }

    /// For `summary`: how the last day went and what failed lately.
    static func resultsSummary(_ snap: Store.Snapshot) -> [String: Any] {
        let day = snap.now.addingTimeInterval(-86400), week = snap.now.addingTimeInterval(-7 * 86400)
        var counts: [String: Int] = ["ok": 0, "partial": 0, "failed": 0]
        for r in snap.results where r.when >= day { counts[r.outcome, default: 0] += 1 }
        let bad = snap.results.filter { $0.when >= week && $0.outcome != "ok" }
        return [
            "last_24_hours": counts,
            "failed_or_partial_last_7_days": bad.count,
            "latest_failed_or_partial": bad.prefix(10).map { resultDict($0, full: false) },
            "saved_by_claude_sessions": snap.results.filter { $0.from == .saved }.count,
        ]
    }

    // MARK: writing

    static func outcomeName(_ s: String) -> String? {
        switch s.trimmingCharacters(in: .whitespaces).lowercased() {
        case "ok", "done", "passed", "pass", "success": return "ok"
        case "partial", "partly", "partly_done": return "partial"
        case "failed", "fail", "failure": return "failed"
        default: return nil
        }
    }

    /// One text, or a list of texts.
    static func texts(_ v: Any?, split: String = "\n") -> [String] {
        var out: [String] = []
        if let a = v as? [Any] { out = a.map { "\($0)" } }
        else if let s = v as? String { out = s.components(separatedBy: split) }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// {"tok_s": 127} or ["tok_s=127"] or "tok_s=127\nload_s=41" -> [[name, value]]; nil when a piece has no name.
    static func pairs(_ v: Any?) -> [[String]]? {
        if let d = v as? [String: Any] {
            return d.keys.sorted().map { k in
                let x = d[k]!
                if let n = x as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return [k, n.boolValue ? "true" : "false"] }
                return [k, "\(x)"]
            }
        }
        var out: [[String]] = []
        for piece in texts(v) {
            guard let eq = piece.firstIndex(of: "="), eq != piece.startIndex else { return nil }
            out.append([String(piece[..<eq]).trimmingCharacters(in: .whitespaces), String(piece[piece.index(after: eq)...]).trimmingCharacters(in: .whitespaces)])
        }
        return out
    }

    /// add / update / remove. `fields` come from the command line (texts) or from a JSON body.
    static func write(path: String, fields f: [String: Any], snap: Store.Snapshot) -> (Int, Any) {
        let cmd = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        func text(_ k: String) -> String? { (f[k] as? String) ?? (f[k] as? NSNumber).map { "\($0)" } }
        func fail(_ s: String, _ code: Int = 400) -> (Int, Any) { (code, ["error": s]) }
        let now = snap.now

        if cmd == "result/remove" {
            guard let id = text("id").flatMap({ Int($0.replacingOccurrences(of: "#", with: "")) }) else {
                return fail("give the number of a saved result: result remove 12 (calendar notes and logged runs are not Oversight's to remove)")
            }
            switch ResultStore.remove(id: id, note: text("note") ?? "", now: now) {
            case .success: return (200, ["removed": id, "note": "it stays in the store, marked as removed; `results --removed` lists it"])
            case .failure(let e): return fail(e.text, 404)
            }
        }

        let adding = cmd == "result/add" || cmd == "results"
        guard adding || cmd == "result/update" else {
            return fail("unknown command \"\(cmd)\": result add, result update ID, result remove ID", 404)
        }

        var r: RunResult
        if adding {
            r = RunResult(id: "", from: .saved, saved: now)
        } else {
            guard let id = text("id").flatMap({ Int($0.replacingOccurrences(of: "#", with: "")) }) else {
                return fail("give the number of a saved result: result update 12 --summary \"...\"")
            }
            guard let old = ResultStore.saved(id: id), !old.removed else { return fail("no saved result \(id)", 404) }
            r = old
        }

        // the task it belongs to
        var job: Job? = nil
        if let t = text("task"), !t.isEmpty {
            let id = taskId(t)
            guard let j = findJob(id, snap) else {
                return fail("no task with id \"\(id)\" (ids are in `tasks`). For a run that is no task in Oversight leave task out and give a title.", 404)
            }
            job = j; r.task = j.id
            if adding || text("title") == nil { r.title = j.title }
        } else if !r.task.isEmpty {
            job = findJob(r.task, snap)
        }
        if let t = text("title")?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { r.title = t }
        guard !r.title.isEmpty else { return fail("give the task the run belongs to (task) or, for a run that is no task in Oversight, a title") }
        guard r.title.count <= 200 else { return fail("the title is too long (200 characters at most)") }

        // outcome and summary
        if let o = text("outcome") {
            guard let name = outcomeName(o) else { return fail("outcome must be ok, partial or failed") }
            r.outcome = name
        } else if adding {
            return fail("outcome is missing: ok, partial or failed")
        }
        if let s = text("summary")?.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard !s.isEmpty else { return fail("the summary is empty: one line that says what came out") }
            guard s.count <= 300, !s.contains("\n") else { return fail("the summary is one line of at most 300 characters; the rest goes into details") }
            r.summary = s
        } else if adding {
            return fail("summary is missing: one line that says what came out")
        }
        if let d = text("details") {
            guard d.count <= ResultStore.maxDetails else {
                return fail("details are too long (\(d.count) characters, \(ResultStore.maxDetails) at most): keep the report as a file and give its path in files")
            }
            r.details = d.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // figures and files
        if let v = f["numbers"] ?? f["number"] {
            guard let p = pairs(v) else { return fail("a number is name=value: tok_s=127") }
            for one in p {
                if let i = r.numbers.firstIndex(where: { $0.first == one[0] }) { r.numbers[i] = one } else { r.numbers.append(one) }
            }
            guard r.numbers.count <= 60 else { return fail("60 numbers at most; the rest goes into details or a file") }
        }
        var missing: [String] = []
        if let v = f["files"] ?? f["file"] {
            for p in texts(v) {
                let full = p.hasPrefix("~/") ? Store.home + String(p.dropFirst(1)) : p
                if !r.files.contains(full) { r.files.append(full) }
                if full.hasPrefix("/") && !FileManager.default.fileExists(atPath: full) { missing.append(full) }
            }
            guard r.files.count <= 40 else { return fail("40 files at most") }
        }

        // what kind of run it was
        if let v = f["kinds"] ?? f["kind"] {
            let given = texts(v is String ? (v as! String).replacingOccurrences(of: ",", with: "\n") : v)
            let names = given.compactMap(ResultStore.kindName)
            guard names.count == given.count, names.count <= 5 else {
                return fail("kind is a short tag (letters, digits, -), 5 at most: model-test marks a test of an LLM or of an inference engine")
            }
            r.kinds = names.uniqued(); r.kindGuessed = false
        }

        // when it ran
        if let s = text("start") {
            guard let d = Fmt.db.date(from: s) else { return fail("start must look like \"2026-12-16 02:10\"") }
            r.runStart = d
        }
        if let e = text("end") {
            guard let d = Fmt.db.date(from: e) else { return fail("end must look like \"2026-12-16 03:50\"") }
            r.runEnd = d
        }
        if let s = r.runStart, let e = r.runEnd, e < s { return fail("end is before start") }
        if let s = r.runStart, s > now.addingTimeInterval(60) { return fail("start \(ts(s)) is in the future: a result is for a run that has run") }
        if adding && r.runStart == nil && r.runEnd == nil, let j = job {
            if j.source == .calendar, case .fixed(let s, let rep) = j.schedule, rep == .none {
                guard s <= now else { return fail("task \(j.id) has not started yet (it starts \(ts(s))): a result is for a run that has run. If it ran at another time, give start and end.") }
                // still inside its planned time: it ended now, not at the planned end
                r.runStart = s; r.runEnd = min(s.addingTimeInterval(j.duration), now)
            } else if !j.isFrequent, let last = j.occurrences(from: now.addingTimeInterval(-8 * 86400), to: now).last(where: { $0.start <= now }) {
                r.runStart = last.start
                if !j.estimated { r.runEnd = last.end }
            }
        }

        // where and who
        if let v = f["machines"] ?? f["machine"] {
            r.machines = texts(v is String ? (v as! String).replacingOccurrences(of: ",", with: "\n") : v).map { $0.lowercased() }
        } else if adding, let j = job {
            r.machines = Machines.columns(of: j).filter { $0 != "other" }
        }
        if let s = text("session") { r.session = s } else if adding, let j = job, j.source == .calendar { r.session = j.owner }
        if adding {
            r.sessionId = text("session_id") ?? ""
            r.cwd = text("folder") ?? text("cwd") ?? ""
            if r.sessionId.isEmpty, let j = job { r.sessionId = j.sessionId }
            if r.cwd.isEmpty, let j = job { r.cwd = j.cwd }
        }

        let saved: Int
        switch adding ? ResultStore.add(r) : ResultStore.update(r) {
        case .success(let id): saved = id
        case .failure(let e): return fail(e.text, 500)
        }
        guard let back = ResultStore.saved(id: saved) else { return fail("saved as \(saved), but it could not be read back", 500) }
        var d: [String: Any] = ["id": saved, adding ? "saved" : "changed": resultDict(back, full: true)]
        if !missing.isEmpty { d["files_not_found_on_this_mac"] = missing }
        if adding, let j = job, j.source == .calendar, j.closed.isEmpty, !j.isRecurring, let n = j.dbId {
            d["calendar_entry_still_open"] = "this does not close calendar entry \(n): night-schedule done \(n) --outcome \(r.outcome) --note \"...\""
        }
        return (adding ? 201 : 200, d)
    }

    /// `oversight result add --task db:66 ...` on the command line: reads the long text from a file or from
    /// standard input, notes the Claude session and folder it runs in, saves, and tells an open window.
    static func writeFromCommandLine(path: String, options: [String: String], snap: Store.Snapshot) -> (Int, Any) {
        var f: [String: Any] = [:]
        for (k, v) in options { f[k.replacingOccurrences(of: "-", with: "_")] = v }
        let fm = FileManager.default
        if let file = f.removeValue(forKey: "details_file") as? String {
            guard let d = fm.contents(atPath: (file as NSString).expandingTildeInPath) else { return (400, ["error": "cannot read \(file)"]) }
            f["details"] = String(decoding: d, as: UTF8.self)
        } else if f["details"] as? String == "-" {
            f["details"] = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        }
        if let files = f["file"] ?? f["files"] {
            f["file"] = nil
            f["files"] = texts(files).map { p -> String in
                if p.hasPrefix("/") || p.hasPrefix("~/") || p.contains(":") { return p }       // a path here, or host:path elsewhere
                return (fm.currentDirectoryPath as NSString).appendingPathComponent(p)
            }
        }
        if path == "result/add" {
            let env = ProcessInfo.processInfo.environment
            if f["session_id"] == nil, let s = env["CLAUDE_CODE_HOST_SESSION_ID"], !s.isEmpty { f["session_id"] = s }
            if f["folder"] == nil { f["folder"] = fm.currentDirectoryPath }
        }
        let answer = write(path: path, fields: f, snap: snap)
        if answer.0 < 300 { ResultStore.announce() }
        return answer
    }
}
