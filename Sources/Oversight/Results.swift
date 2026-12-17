import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// A thin SQLite handle: text and whole numbers in, text out.
final class SQLite {
    private var h: OpaquePointer?

    init?(_ path: String, write: Bool = false) {
        let flags = write ? (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(path, &h, flags, nil) == SQLITE_OK else { sqlite3_close(h); return nil }
        sqlite3_busy_timeout(h, 5000)
    }
    deinit { sqlite3_close(h) }

    var lastId: Int { Int(sqlite3_last_insert_rowid(h)) }
    var changes: Int { Int(sqlite3_changes(h)) }
    var error: String { String(cString: sqlite3_errmsg(h)) }

    private func prepare(_ sql: String, _ args: [Any?]) -> OpaquePointer? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &st, nil) == SQLITE_OK else { return nil }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case let s as String: sqlite3_bind_text(st, n, s, -1, SQLITE_TRANSIENT)
            case let v as Int: sqlite3_bind_int64(st, n, Int64(v))
            default: sqlite3_bind_null(st, n)
            }
        }
        return st
    }

    @discardableResult func run(_ sql: String, _ args: [Any?] = []) -> Bool {
        guard let st = prepare(sql, args) else { return false }
        defer { sqlite3_finalize(st) }
        return sqlite3_step(st) == SQLITE_DONE
    }

    func rows(_ sql: String, _ args: [Any?] = []) -> [[String: String]] {
        guard let st = prepare(sql, args) else { return [] }
        defer { sqlite3_finalize(st) }
        let n = sqlite3_column_count(st)
        let names = (0..<n).map { String(cString: sqlite3_column_name(st, $0)) }
        var out: [[String: String]] = []
        while sqlite3_step(st) == SQLITE_ROW {
            var r: [String: String] = [:]
            for i in 0..<n { if let t = sqlite3_column_text(st, i) { r[names[Int(i)]] = String(cString: t) } }
            out.append(r)
        }
        return out
    }
}

/// What came out of one run or test.
struct RunResult: Identifiable, Hashable {
    enum From: String {
        case saved       // a Claude session saved it in Oversight (`oversight result add`)
        case calendar    // the outcome and note of a closed calendar entry (`night-schedule done`)
        case runLog = "run_log"   // exit code and last output of a cron or launchd run, as track-run.sh logged it

        var label: String { self == .saved ? "Saved by Claude" : (self == .calendar ? "Calendar note" : "Run log") }
    }

    var id: String                    // "12" (saved), "calendar:66", "run:174320"
    var from: From
    var task = ""                     // the Oversight task it belongs to (db:66, cron:name@expr, ...), "" for none
    var title = ""
    var outcome = "ok"                // ok | partial | failed
    var summary = ""
    var details = ""
    var hasDetails = false            // lists carry no details; `result ID` has them
    var numbers: [[String]] = []      // [name, value] in the order given
    var files: [String] = []
    var runStart: Date?
    var runEnd: Date?
    var machines: [String] = []
    var session = ""
    var sessionId = ""
    var cwd = ""
    var saved: Date
    var removed = false
    var removedNote = ""
    var kinds: [String] = []          // "model-test": a speed test of an LLM or a test of an inference engine
    var kindGuessed = false           // true: Oversight recognised the kind from the text; false: the session marked it
    var speeds: [String] = []         // speeds found in the text ("20-57 tok/s"), for results without numbers of their own

    var isModelTest: Bool { kinds.contains(ResultStore.modelTest) }
    /// The kinds the session gave, without the one Oversight recognised itself.
    var givenKinds: [String] { kinds.filter { !(kindGuessed && $0 == ResultStore.modelTest) } }
    var number: Int? { from == .saved ? Int(id) : nil }
    var when: Date { runEnd ?? runStart ?? saved }       // a result exists from when the run ended
    var kind: Outcome { outcome == "failed" ? .failed : (outcome == "partial" ? .partial : .ok) }
    var selectionId: String { "result:" + id }
}

/// Oversight's own store of results (the only thing Oversight writes), plus the two places that already hold
/// results and are only read: the calendar's notes and the run log of cron and launchd jobs.
enum ResultStore {
    static let path = Paths.resultsDB
    static let changed = Notification.Name("oversight.results-changed")
    static let outcomes = ["ok", "partial", "failed"]
    static let cronDays = 14.0            // logged runs of the last days
    static let frequentDays = 3.0         // jobs that run many times a day: only their failed runs, of the last days
    static let manyRuns = 4               // "many times a day" for the run log: more runs than this in 24 hours
    static let maxDetails = 200_000
    static let modelTest = "model-test"

    // MARK: kinds

    static let kindTitles = [modelTest: "LLM and engine tests"]
    static func kindTitle(_ k: String) -> String { kindTitles[k] ?? k }

    /// "Speed test", "model_test", "engine-test" -> "model-test"; any other short tag stays; nil when it is no tag.
    static func kindName(_ raw: String) -> String? {
        let k = raw.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "[ _]+", with: "-", options: .regularExpression)
        if ["model-test", "speed-test", "speed", "llm-test", "llm", "engine-test", "engine", "model", "benchmark"].contains(k) { return modelTest }
        return k.range(of: "^[a-z0-9][a-z0-9-]{0,30}$", options: .regularExpression) != nil ? k : nil
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let speedWords = #"tok(ens)?\s?/\s?s(ec)?\b|tokens? per second|\bt/s\b|\btps\b|first[- ]token|\bttft\b|benchmark|speed[- ]?(test|check|run)|prompt eval"#
    private static let engineWords = #"llama\.?cpp|\bo?mlx\b|mlx-serve|mlx-lm|\bvllm\b|ollama|lm studio|exllama|\bsglang\b|inference engine|\bengine\b"#
        + (MachineConfig.pattern(MachineConfig.current.engineWords).map { "|" + $0 } ?? "")
    private static let testWords = #"\btests?\b|\btrial|\ba/b\b|bench|\brounds?\b|speed"#
    private static let speedFigure = try! NSRegularExpression(
        pattern: #"(\d+(?:\.\d+)?(?:\s?[-–]\s?\d+(?:\.\d+)?)?)\s*(?:tok(?:ens)?\s?/\s?s(?:ec)?\b|t/s\b|tokens per second)"#, options: [.caseInsensitive])

    private static let llmWords = #"\bglm\b|qwen|deepseek|gemma|mistral|llama|\bphi-?\d|\bkimi\b|\bllms?\b"#
    private static let llmTestWords = #"\btests?\b|\btrial|\ba/b\b|bench|\brounds?\b|speed|\bproblems\b|\baime\b|\beval"#
    /// What a job mainly is when it is no test of an LLM or an engine, even if it names one: a download, a
    /// deploy, housekeeping, or a test of picture and film models.
    private static let notATest = #"\bdownload|\bdeploy|\breminder|disk room|release watch|version check|\bmove[sd]?\b|comfyui|\bfilm\b|\bvideo\b"#
        + (MachineConfig.pattern(MachineConfig.current.notATest).map { "|" + $0 } ?? "")

    /// Marks a result as a test of an LLM or of an inference engine when its text or numbers say so, and
    /// collects the speeds written in the text. A kind the session gave itself stays as it is.
    /// `head`: the title and start of the description, where a download or a deploy says what it is.
    /// `titleOnly` (the run log, whose output can mention anything): only the job's name or a written speed counts.
    static func classify(_ r: inout RunResult, text: String, head: String = "", uses: Set<String> = [], titleOnly: Bool = false) {
        let ns = text as NSString
        var found: [String] = []
        for m in speedFigure.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let v = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: " ", with: "") + " tok/s"
            if !found.contains(v) { found.append(v) }
            if found.count == 4 { break }
        }
        r.speeds = found
        guard !r.isModelTest else { return }
        let speedNumber = r.numbers.contains { p in p.first.map { matches(#"tok|\btps\b|ttft|first_token"#, $0) } ?? false }
        var yes = speedNumber || !found.isEmpty
        if !yes && titleOnly {
            yes = matches(engineWords, r.title) && matches(testWords, text)
        } else if !yes && !matches(notATest, head) {
            yes = !uses.isDisjoint(with: MachineConfig.current.modelResources) || matches(speedWords, text) || (matches(engineWords, text) && matches(testWords, text))
                || (matches(llmWords, text) && matches(llmTestWords, text))
        }
        if yes { r.kinds.append(modelTest); r.kindGuessed = true }
    }

    // MARK: Oversight's own store

    static func open(write: Bool) -> SQLite? {
        if !write { return FileManager.default.fileExists(atPath: path) ? SQLite(path) : nil }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard let db = SQLite(path, write: true) else { return nil }
        db.run("""
            create table if not exists results (id integer primary key autoincrement, task text not null default '',
            title text not null default '', outcome text not null, summary text not null, details text not null default '',
            numbers text not null default '[]', files text not null default '[]', run_start text not null default '',
            run_end text not null default '', machines text not null default '', session text not null default '',
            session_id text not null default '', cwd text not null default '', saved text not null,
            removed text not null default '', removed_note text not null default '', kinds text not null default '')
            """)
        if !db.rows("pragma table_info(results)").contains(where: { $0["name"] == "kinds" }) {
            db.run("alter table results add column kinds text not null default ''")
        }
        db.run("create index if not exists results_task on results(task, run_start)")
        return db
    }

    private static func json(_ v: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: v)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private static func unjson<T>(_ s: String?, _ empty: T) -> T {
        guard let d = s?.data(using: .utf8), let v = try? JSONSerialization.jsonObject(with: d) as? T else { return empty }
        return v
    }

    private static func make(_ r: [String: String], details: Bool) -> RunResult? {
        guard let id = r["id"], let saved = Fmt.db.date(from: r["saved"] ?? "") else { return nil }
        var x = RunResult(id: id, from: .saved, saved: saved)
        x.task = r["task"] ?? ""; x.title = r["title"] ?? ""; x.outcome = r["outcome"] ?? "ok"; x.summary = r["summary"] ?? ""
        x.hasDetails = (Int(r["details_length"] ?? "0") ?? 0) > 0
        if details { x.details = r["details"] ?? "" }
        x.numbers = unjson(r["numbers"], [[String]]())
        x.files = unjson(r["files"], [String]())
        x.runStart = Fmt.db.date(from: r["run_start"] ?? ""); x.runEnd = Fmt.db.date(from: r["run_end"] ?? "")
        x.machines = (r["machines"] ?? "").split(separator: ",").map(String.init)
        x.session = r["session"] ?? ""; x.sessionId = r["session_id"] ?? ""; x.cwd = r["cwd"] ?? ""
        x.removed = !(r["removed"] ?? "").isEmpty; x.removedNote = r["removed_note"] ?? ""
        x.kinds = (r["kinds"] ?? "").split(separator: ",").map(String.init)
        classify(&x, text: "\(x.title) \(x.summary) \(r["details"] ?? r["details_head"] ?? "")", head: x.title)
        return x
    }

    private static let listColumns = "id, task, title, outcome, summary, length(details) as details_length, substr(details, 1, 4000) as details_head, numbers, files, run_start, run_end, machines, session, session_id, cwd, saved, removed, removed_note"

    /// Stores made before kinds existed have no such column; reading them still works.
    private static func columns(_ db: SQLite) -> String {
        listColumns + (db.rows("pragma table_info(results)").contains { $0["name"] == "kinds" } ? ", kinds" : "")
    }

    /// Every saved result, without the long text.
    static func saved(includeRemoved: Bool = false) -> [RunResult] {
        guard let db = open(write: false) else { return [] }
        return db.rows("select \(columns(db)) from results" + (includeRemoved ? "" : " where removed = ''")).compactMap { make($0, details: false) }
    }

    static func saved(id: Int) -> RunResult? {
        guard let db = open(write: false) else { return nil }
        return db.rows("select \(columns(db)), details from results where id = ?", [id]).first.flatMap { make($0, details: true) }
    }

    static func add(_ r: RunResult) -> Result<Int, StoreError> {
        guard let db = open(write: true) else { return .failure(StoreError("cannot open the results store \(path)")) }
        let ok = db.run("""
            insert into results (task, title, outcome, summary, details, numbers, files, run_start, run_end, machines, session, session_id, cwd, saved, kinds)
            values (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [r.task, r.title, r.outcome, r.summary, r.details, json(r.numbers), json(r.files), r.runStart.map(Fmt.db.string) ?? "",
                  r.runEnd.map(Fmt.db.string) ?? "", r.machines.joined(separator: ","), r.session, r.sessionId, r.cwd, Fmt.db.string(from: r.saved),
                  r.givenKinds.joined(separator: ",")])
        return ok ? .success(db.lastId) : .failure(StoreError("could not save: \(db.error)"))
    }

    /// Writes every field of an existing saved result again (the caller changed some of them).
    static func update(_ r: RunResult) -> Result<Int, StoreError> {
        guard let id = r.number, let db = open(write: true) else { return .failure(StoreError("cannot open the results store \(path)")) }
        let ok = db.run("""
            update results set task = ?, title = ?, outcome = ?, summary = ?, details = ?, numbers = ?, files = ?, run_start = ?, run_end = ?,
            machines = ?, session = ?, kinds = ? where id = ?
            """, [r.task, r.title, r.outcome, r.summary, r.details, json(r.numbers), json(r.files), r.runStart.map(Fmt.db.string) ?? "",
                  r.runEnd.map(Fmt.db.string) ?? "", r.machines.joined(separator: ","), r.session, r.givenKinds.joined(separator: ","), id])
        return ok && db.changes == 1 ? .success(id) : .failure(StoreError("could not change result \(id): \(db.error)"))
    }

    /// A removed result stays in the store, marked; it is no longer listed.
    static func remove(id: Int, note: String, now: Date) -> Result<Int, StoreError> {
        guard let db = open(write: true) else { return .failure(StoreError("cannot open the results store \(path)")) }
        let ok = db.run("update results set removed = ?, removed_note = ? where id = ? and removed = ''", [Fmt.db.string(from: now), note, id])
        return ok && db.changes == 1 ? .success(id) : .failure(StoreError("no result \(id) to remove"))
    }

    struct StoreError: Error { let text: String; init(_ t: String) { text = t } }

    /// Tells an open Oversight window that the store changed (the command line writes while the app runs).
    static func announce() {
        DistributedNotificationCenter.default().postNotificationName(changed, object: nil, userInfo: nil, deliverImmediately: true)
    }

    // MARK: the calendar's notes

    /// A calendar entry that Claude closed with `night-schedule done` is a result: its outcome and its note.
    static func fromCalendar(_ all: [Job], now: Date, covered: Set<String>) -> [RunResult] {
        var out: [RunResult] = []
        for j in all where j.closed == "done" {
            if covered.contains(j.id) && !j.isRecurring { continue }     // a saved result already tells it
            let o = j.outcome(now: now)
            guard [.ok, .partial, .failed].contains(o), case .fixed(let s, _) = j.schedule else { continue }
            var r = RunResult(id: "calendar:\(j.dbId ?? 0)", from: .calendar, saved: j.closedAt ?? s.addingTimeInterval(j.duration))
            r.task = j.id; r.title = j.title; r.outcome = o.rawValue
            let note = j.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if note.count <= 240 { r.summary = note.isEmpty ? "closed without a note" : note }
            else { r.summary = String(note.prefix(220)) + "…"; r.details = note; r.hasDetails = true }
            r.runStart = s; r.runEnd = s.addingTimeInterval(j.duration)
            r.machines = Machines.columns(of: j); r.session = j.owner; r.sessionId = j.sessionId; r.cwd = j.cwd
            classify(&r, text: "\(j.title) \(j.detail) \(note)", head: "\(j.title) \(j.detail.prefix(120))", uses: j.uses)
            out.append(r)
        }
        return out
    }

    // MARK: run log of cron and launchd jobs (track-run.sh)

    private static var logPathCache: [String: String] = [:]
    private static let lock = NSLock()

    /// The name track-run.sh logs a job under: `track-run.sh NAME command...` in its cron line or launchd arguments.
    static func logName(_ j: Job) -> String? {
        guard j.source == .cron || j.source == .launchd, let r = j.raw.range(of: #"track-run\.sh\s+(\S+)"#, options: .regularExpression) else { return nil }
        return j.raw[r].split(separator: " ").last.map(String.init)
    }

    /// The database track-run.sh writes each run into, read from the script itself (its line DB="..."), or
    /// OVERSIGHT_RUN_LOG.
    static func logDB(_ jobs: [Job]) -> String? {
        if let p = Paths.runLogDB { return p }
        guard let line = jobs.first(where: { logName($0) != nil })?.raw,
              let written = line.split(separator: " ").map(String.init).first(where: { $0.hasSuffix("track-run.sh") }) else { return nil }
        let script = Paths.expand(written)
        lock.lock(); defer { lock.unlock() }
        if let p = logPathCache[script] { return p.isEmpty ? nil : p }
        var found = ""
        if let text = try? String(contentsOfFile: script, encoding: .utf8),
           let r = text.range(of: #"(?m)^DB="([^"]+)""#, options: .regularExpression) {
            found = Paths.expand(String(text[r].dropFirst(4).dropLast()))
        }
        logPathCache[script] = found
        return found.isEmpty ? nil : found
    }

    static func byLogName(_ jobs: [Job]) -> [String: Job] {
        var out: [String: Job] = [:]
        for j in jobs { if let n = logName(j), out[n] == nil { out[n] = j } }
        for j in jobs where j.source == .cron && out[j.owner] == nil { out[j.owner] = j }
        return out
    }

    static let tailLength = 600

    static func logged(_ r: [String: String], jobs: [String: Job], details: Bool) -> RunResult? {
        guard let id = r["id"], let name = r["job_id"], let at = Double(r["ran_at"] ?? "") else { return nil }
        let code = Int(r["exit_code"] ?? "0") ?? 0
        let tail = (r["tail"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = tail.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !details, (r["tail"] ?? "").count >= tailLength, lines.count > 1 { lines.removeFirst() }      // cut in the middle
        var x = RunResult(id: "run:\(id)", from: .runLog, saved: Date(timeIntervalSince1970: at))
        x.runEnd = x.saved                                    // track-run.sh logs a run when it ends
        x.outcome = code == 0 ? "ok" : "failed"
        let job = jobs[name]
        x.task = job?.id ?? ""; x.title = job.map { $0.source == .launchd ? name : $0.title } ?? name
        x.machines = [Machines.this]; x.sessionId = job?.sessionId ?? ""; x.cwd = job?.cwd ?? ""
        var line = lines.last ?? ""
        if code != 0 {
            func first(_ pattern: String) -> String? { lines.first { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil } }
            if let bad = first("fatal|error:|exception") ?? first("error|fail|timeout|refused|denied") { line = bad }
        }
        if line.count > 200 { line = String(line.prefix(198)) + "…" }
        x.summary = code == 0 ? (line.isEmpty ? "finished, no output" : line) : "exit code \(code)" + (line.isEmpty ? "" : ": \(line)")
        x.numbers = [["exit_code", String(code)]]
        x.hasDetails = !tail.isEmpty
        if details { x.details = tail }
        classify(&x, text: "\(x.title) \(tail)", titleOnly: true)
        return x
    }

    private static var logCache: (at: Date, key: String, rows: [RunResult])?

    /// Logged runs of the last `days` days. Jobs that ran more than 4 times in the last 24 hours (watchers, polls):
    /// only their failed runs, of the last 3 days.
    static func fromRunLog(_ jobs: [Job], now: Date, days: Double = cronDays, fresh: Bool = false) -> [RunResult] {
        guard let path = logDB(jobs) else { return [] }
        let key = "\(path)|\(days)"
        lock.lock()
        if !fresh, let c = logCache, c.key == key, now.timeIntervalSince(c.at) < 60, now >= c.at { lock.unlock(); return c.rows }
        lock.unlock()
        guard let db = SQLite(path) else { return [] }
        let byName = byLogName(jobs)
        let since = Int(now.timeIntervalSince1970 - days * 86400)
        let sinceFrequent = Int(now.timeIntervalSince1970 - min(days, frequentDays) * 86400)
        let dayAgo = Int(now.timeIntervalSince1970 - 86400)
        var out: [RunResult] = []
        for name in db.rows("select distinct job_id from cron_history").compactMap({ $0["job_id"] }) {
            let lastDay = Int(db.rows("select count(*) as n from cron_history where job_id = ? and ran_at >= ?", [name, dayAgo]).first?["n"] ?? "0") ?? 0
            let frequent = (byName[name]?.isFrequent ?? false) || lastDay > manyRuns
            let sql = "select id, job_id, ran_at, exit_code, substr(output_tail, -\(tailLength)) as tail from cron_history where job_id = ? and ran_at >= ?"
                + (frequent ? " and exit_code != 0" : "") + " order by ran_at desc limit 400"
            out += db.rows(sql, [name, frequent ? sinceFrequent : since]).compactMap { logged($0, jobs: byName, details: false) }
        }
        lock.lock(); logCache = (now, key, out); lock.unlock()
        return out
    }

    static func loggedRun(id: Int, jobs: [Job]) -> RunResult? {
        guard let path = logDB(jobs), let db = SQLite(path) else { return nil }
        return db.rows("select id, job_id, ran_at, exit_code, output_tail as tail from cron_history where id = ?", [id]).first
            .flatMap { logged($0, jobs: byLogName(jobs), details: true) }
    }

    // MARK: all of them

    static func sort(_ r: [RunResult]) -> [RunResult] {
        r.sorted { a, b in
            if a.when != b.when { return a.when > b.when }
            if a.saved != b.saved { return a.saved > b.saved }
            return (a.number ?? 0) > (b.number ?? 0)
        }
    }

    /// Newest first: saved results, calendar notes, logged runs.
    static func all(calendar: [Job], jobs: [Job], now: Date, cronDays days: Double = cronDays, removed: Bool = false, fresh: Bool = false) -> [RunResult] {
        let own = saved(includeRemoved: removed)
        let covered = Set(own.filter { !$0.removed }.map { $0.task })
        return sort(own + fromCalendar(calendar, now: now, covered: covered) + fromRunLog(jobs, now: now, days: days, fresh: fresh))
    }

    /// The same result with its long text (lists carry none).
    static func full(_ r: RunResult, jobs: [Job]) -> RunResult {
        switch r.from {
        case .saved: return r.number.flatMap { saved(id: $0) } ?? r
        case .runLog: return Int(r.id.dropFirst(4)).flatMap { loggedRun(id: $0, jobs: jobs) } ?? r
        case .calendar: return r
        }
    }

    /// One result in full, by the id a list gave.
    static func one(_ id: String, calendar: [Job], jobs: [Job], now: Date) -> RunResult? {
        if let n = Int(id) { return saved(id: n) }
        if id.hasPrefix("run:"), let n = Int(id.dropFirst(4)) { return loggedRun(id: n, jobs: jobs) }
        if id.hasPrefix("calendar:") { return fromCalendar(calendar, now: now, covered: []).first { $0.id == id } }
        return nil
    }
}
