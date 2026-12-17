import Foundation
import SQLite3
import SwiftUI

/// Reads every schedule source of this Mac. Oversight never changes a schedule: changes go through Claude.
/// The one thing it keeps itself is the results of runs (Results.swift).
final class Store: ObservableObject {
    @Published var jobs: [Job] = []
    @Published var results: [RunResult] = []
    @Published var calendarAll: [Job] = []     // every calendar entry, also the ones closed long ago (for the search)
    /// Results the search found that the lists do not keep (the run log beyond 14 days), so a click still shows them.
    @Published var found: [String: RunResult] = [:]
    @Published var overlaps: [Overlap] = []
    @Published var now = Date()
    @Published var loadedAt: Date?
    @Published var problems: [String] = []
    @Published var apiStatus = ""        // where the local API listens, or why it does not

    static let home = Paths.home
    static let dbPath = Paths.calendarDB
    static let historyDays = 7.0

    private var timer: Timer?
    private var pendingOpen = UserDefaults.standard.string(forKey: "open")
    private var loading = false

    init() {
        reload()
        linkSessionsIfDue()
        ApiServer.shared.start(report: { [weak self] status in self?.apiStatus = status }, changed: { [weak self] in self?.reload(fresh: true) })
        // `oversight result add` on the command line writes while this window is open
        DistributedNotificationCenter.default().addObserver(forName: ResultStore.changed, object: nil, queue: .main) { [weak self] _ in
            self?.reload(fresh: true)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.reload() }
    }

    /// Everything Oversight knows right now, read fresh from the sources. Also what the API answers from.
    struct Snapshot {
        var jobs: [Job]
        var overlaps: [Overlap]
        var problems: [String]
        var now: Date
        var results: [RunResult] = []        // newest first, without the long text
        var calendarAll: [Job] = []          // every calendar entry, also the ones closed long ago
    }

    static func snapshot(now: Date = Date(), fresh: Bool = false) -> Snapshot {
            var problems: [String] = MachineConfig.current.problem.map { [$0] } ?? []
            let calendarAll = Self.loadCalendarRows(problems: &problems)
            // History: closed entries of the last days only.
            var jobs = calendarAll.filter { j in
                guard !j.closed.isEmpty, case .fixed(let s, _) = j.schedule else { return true }
                return (j.closedAt ?? s.addingTimeInterval(j.duration)) >= now.addingTimeInterval(-historyDays * 86400)
            }
            linkReruns(&jobs, now: now)
            var routines = Self.loadClaudeTasks(now: now, problems: &problems) + Self.loadCron(problems: &problems) + Self.loadLaunchd()
            // The Claude thread behind each routine, as tools/link-sessions.py found it.
            let links = Self.loadRoutineLinks()
            for i in routines.indices where routines[i].sessionId.isEmpty {
                let j = routines[i]
                let key = j.source == .cron && !j.place.isEmpty ? (j.place as NSString).lastPathComponent : j.owner
                if let l = links[key] { routines[i].sessionId = l.0; if routines[i].cwd.isEmpty { routines[i].cwd = l.1 } }
            }
            // A routine that a calendar entry already describes is shown once, as the calendar entry.
            let planned = jobs.filter { $0.closed.isEmpty }
            for i in routines.indices where routines[i].source != .claude {
                let keys = [routines[i].owner, routines[i].place].filter { $0.count > 6 }
                if let hit = planned.first(where: { p in keys.contains { p.place.contains($0) } }) { routines[i].coveredBy = hit.dbId }
            }
            jobs += routines
            let results = ResultStore.all(calendar: calendarAll, jobs: jobs, now: now, fresh: fresh)
            return Snapshot(jobs: jobs, overlaps: OverlapFinder.find(jobs, now: now), problems: problems, now: now,
                            results: results, calendarAll: calendarAll)
    }

    private var again = false

    func reload(fresh: Bool = false) {
        guard !loading else { again = true; return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let snap = Self.snapshot(fresh: fresh)
            let jobs = snap.jobs
            DispatchQueue.main.async {
                self.jobs = jobs; self.overlaps = snap.overlaps; self.now = snap.now; self.loadedAt = snap.now
                self.problems = snap.problems; self.results = snap.results; self.calendarAll = snap.calendarAll; self.loading = false
                if self.again { self.again = false; self.reload(fresh: true) }
                // `Oversight -open db:60` opens that task in Claude right after launch (used by links and tests)
                if let id = self.pendingOpen, let j = jobs.first(where: { $0.id == id }) { self.pendingOpen = nil; ClaudeLink.open(j) }
            }
        }
    }

    /// Twice a day, in the background: find the Claude thread behind new tasks (tools/link-sessions.py, bundled).
    func linkSessionsIfDue() {
        guard let script = Bundle.main.path(forResource: "link-sessions", ofType: "py") else { return }
        let key = "lastSessionLink"
        guard Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: key) > 12 * 3600 else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key)
        DispatchQueue.global(qos: .utility).async {
            _ = Self.run("/usr/bin/python3", [script])
            DispatchQueue.main.async { self.reload() }
        }
    }

    static func loadRoutineLinks() -> [String: (String, String)] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [:] }
        defer { sqlite3_close(db) }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "select key, session_id, cwd from routine_links", -1, &st, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(st) }
        var out: [String: (String, String)] = [:]
        while sqlite3_step(st) == SQLITE_ROW {
            guard let k = sqlite3_column_text(st, 0), let s = sqlite3_column_text(st, 1) else { continue }
            out[String(cString: k)] = (String(cString: s), sqlite3_column_text(st, 2).map { String(cString: $0) } ?? "")
        }
        return out
    }

    /// A task by id; calendar entries closed long ago too (the search lists them).
    func job(_ id: String?) -> Job? { id.flatMap { i in jobs.first { $0.id == i } ?? calendarAll.first { $0.id == i } } }

    /// The result behind a selection like "result:12".
    func result(_ id: String?) -> RunResult? {
        guard let i = id, i.hasPrefix("result:") else { return nil }
        return results.first { $0.selectionId == i } ?? found[String(i.dropFirst(7))]
    }

    func results(of j: Job) -> [RunResult] { results.filter { $0.task == j.id } }

    /// A result by its id ("12", "run:174320"), in the lists or among what the search found.
    func listed(_ id: String) -> RunResult? { results.first { $0.id == id } ?? found[id] }

    // MARK: Claude calendar (night-schedule database)

    /// Every entry of the calendar, also the ones closed long ago.
    static func loadCalendarRows(problems: inout [String]) -> [Job] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            problems.append("Cannot open the calendar database \(dbPath)")
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 3000)
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "select * from jobs order by start", -1, &st, nil) == SQLITE_OK else {
            problems.append("The calendar database has no jobs table")
            return []
        }
        defer { sqlite3_finalize(st) }
        let n = sqlite3_column_count(st)
        let names = (0..<n).map { String(cString: sqlite3_column_name(st, $0)) }
        var out: [Job] = []
        while sqlite3_step(st) == SQLITE_ROW {
            var r: [String: String] = [:]
            for i in 0..<n { if let t = sqlite3_column_text(st, i) { r[names[Int(i)]] = String(cString: t) } }
            guard let id = Int(r["id"] ?? ""), let s = Fmt.db.date(from: r["start"] ?? ""), let e = Fmt.db.date(from: r["end"] ?? "") else { continue }
            let status = r["status"] ?? "planned"
            var rep = Repeat(rawValue: r["repeat"] ?? "") ?? .none
            if rep == .none && r["daily"] == "1" { rep = .daily }
            let what = r["what"] ?? ""
            var j = Job(id: "db:\(id)", source: .calendar, title: shortTitle(what), detail: what, owner: r["session"] ?? "",
                        schedule: .fixed(start: s, rep: rep), duration: max(e.timeIntervalSince(s), 60), estimated: false)
            j.uses = set(r["uses"]); j.restarts = set(r["restarts"]); j.place = r["place"] ?? ""
            j.closed = status == "planned" ? "" : status
            j.note = r["note"] ?? ""; j.sessionId = r["session_id"] ?? ""; j.cwd = r["cwd"] ?? ""; j.dbId = id
            j.outcomeField = r["outcome"] ?? ""
            j.retryOf = Int(r["retry_of"] ?? "")
            j.closedAt = Fmt.db.date(from: r["closed"] ?? "")
            j.addedAt = Fmt.db.date(from: r["added"] ?? "")
            out.append(j)
        }
        return out
    }

    /// Which entry repeats which: the `retry_of` column when Claude filled it, else the same script or the same title
    /// registered again after a run that failed, was cancelled or was moved.
    static func linkReruns(_ jobs: inout [Job], now: Date) {
        func start(_ j: Job) -> Date { if case .fixed(let s, _) = j.schedule { return s }; return .distantPast }
        func script(_ j: Job) -> String { firstPath(j.place) ?? "" }
        for i in jobs.indices where jobs[i].retryOf == nil && !jobs[i].isRecurring {
            let b = jobs[i]
            let earlier = jobs.filter { a in
                a.id != b.id && !a.isRecurring && start(a) < start(b) && start(b).timeIntervalSince(start(a)) < 14 * 86400
                    && (a.outcome(now: now).needsRerun)
                    // the repeat was registered after the first one ended (or while it was being cancelled or moved)
                    && (b.addedAt ?? .distantPast) >= (a.closedAt ?? start(a)).addingTimeInterval(a.closed == "removed" ? -900 : 0)
                    && ((!script(a).isEmpty && script(a) == script(b)) || a.title.lowercased() == b.title.lowercased())
            }
            if let a = earlier.max(by: { start($0) < start($1) }) { jobs[i].retryOf = a.dbId; jobs[i].retryGuessed = true }
        }
        for i in jobs.indices {
            if let later = jobs.filter({ $0.retryOf == jobs[i].dbId }).min(by: { start($0) < start($1) }) { jobs[i].retriedBy = later.dbId }
        }
    }

    static func set(_ s: String?) -> Set<String> {
        Set((s ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
    }

    static func shortTitle(_ what: String) -> String {
        var t = what
        for cut in [": ", " (", "; "] { if let r = t.range(of: cut), t.distance(from: t.startIndex, to: r.lowerBound) > 8 { t = String(t[..<r.lowerBound]) } }
        if t.count > 72 { t = String(t.prefix(70)) + "…" }
        return t
    }

    static func firstPath(_ s: String) -> String? {
        s.split(whereSeparator: { " ,;()".contains($0) }).map(String.init).first { $0.hasPrefix("/") || $0.hasPrefix("~/") }
    }

    // MARK: Claude scheduled tasks

    static func loadClaudeTasks(now: Date, problems: inout [String]) -> [Job] {
        let root = home + "/Library/Application Support/Claude/scheduled-task-grants"
        let fm = FileManager.default
        var out: [Job] = []
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for a in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
            for b in (try? fm.contentsOfDirectory(atPath: "\(root)/\(a)")) ?? [] {
                let file = "\(root)/\(a)/\(b)/scheduled-tasks.json"
                guard let data = fm.contents(atPath: file),
                      let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tasks = top["scheduledTasks"] as? [[String: Any]] else { continue }
                for t in tasks {
                    guard let id = t["id"] as? String else { continue }
                    let enabled = t["enabled"] as? Bool ?? true
                    let path = t["filePath"] as? String ?? ""
                    let lastRun = (t["lastRunAt"] as? String).flatMap { iso.date(from: $0) }
                    let schedule: Schedule
                    var raw = ""
                    if let c = t["cronExpression"] as? String {
                        raw = c
                        schedule = TimeSpec.cron(c).map { .specs([$0]) } ?? .unknown(c)
                    } else if let ms = t["fireAt"] as? Double {
                        let d = Date(timeIntervalSince1970: ms / 1000)
                        if d < now { continue }          // a one-time task whose time has passed is history
                        schedule = .fixed(start: d, rep: .none)
                    } else { continue }
                    var j = Job(id: "claude:\(id)", source: .claude, title: (t["displayName"] as? String) ?? pretty(id),
                                detail: frontmatterDescription(path), owner: id, schedule: schedule, duration: 600, estimated: true)
                    j.enabled = enabled; j.place = path; j.cwd = t["cwd"] as? String ?? ""; j.raw = raw; j.lastRun = lastRun
                    j.sessionId = t["notifySessionId"] as? String ?? ""
                    out.append(j)
                }
            }
        }
        return out
    }

    static func pretty(_ id: String) -> String {
        let s = id.replacingOccurrences(of: "-", with: " ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    static func frontmatterDescription(_ path: String) -> String {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
        for line in text.split(separator: "\n").prefix(12) where line.hasPrefix("description:") {
            return line.dropFirst("description:".count).trimmingCharacters(in: .whitespaces)
        }
        return ""
    }

    // MARK: cron

    static func loadCron(problems: inout [String]) -> [Job] {
        let text: String
        if let file = Paths.crontabFile {
            guard let t = try? String(contentsOfFile: file, encoding: .utf8) else { return [] }
            text = t
        } else {
            guard let t = run("/usr/bin/crontab", ["-l"]) else { return [] }
            text = t
        }
        var out: [Job] = []
        var comment: [String] = []
        var seen = Set<String>()
        for line in text.components(separatedBy: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { comment = []; continue }
            var body = l, paused = false
            if l.hasPrefix("#") {
                if l.hasPrefix("#PAUSED#") {
                    body = String(l.dropFirst("#PAUSED#".count)).trimmingCharacters(in: .whitespaces); paused = true
                } else {
                    let c = l.drop(while: { $0 == "#" || $0 == " " })
                    // a commented-out cron line (retired job) is not a description
                    if TimeSpec.cron(c.split(separator: " ").prefix(5).joined(separator: " ")) == nil { comment.append(String(c)) }
                    continue
                }
            }
            if body.range(of: #"^[A-Za-z_][A-Za-z0-9_]*="#, options: .regularExpression) != nil { continue }
            let parts = body.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true).map(String.init)
            guard parts.count == 6, let spec = TimeSpec.cron(parts[0..<5].joined(separator: " ")) else { comment = []; continue }
            let expr = parts[0..<5].joined(separator: " "), cmd = parts[5]
            let script = cmd.split(separator: " ").map(String.init).first {
                $0.hasPrefix("/") && !$0.hasSuffix("track-run.sh") && $0.range(of: #"\.(mjs|js|sh|py|ts)$"#, options: .regularExpression) != nil
            } ?? ""
            var name = ""
            if let r = cmd.range(of: #"track-run\.sh\s+(\S+)"#, options: .regularExpression) {
                name = cmd[r].split(separator: " ").last.map(String.init) ?? ""
            }
            if name.isEmpty { name = script.isEmpty ? String(cmd.prefix(40)) : ((script as NSString).lastPathComponent as NSString).deletingPathExtension }
            var id = "cron:\(name)@\(expr)"
            while !seen.insert(id).inserted { id += "'" }
            var j = Job(id: id, source: .cron, title: name, detail: comment.joined(separator: " "), owner: name,
                        schedule: .specs([spec]), duration: 600, estimated: true)
            j.enabled = !paused; j.place = script; j.raw = "\(expr) \(cmd)"
            out.append(j)
            comment = []
        }
        return out
    }

    // MARK: launchd

    static func loadLaunchd() -> [Job] {
        let dir = home + "/Library/LaunchAgents"
        var out: [Job] = []
        for f in ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted() where f.hasSuffix(".plist") {
            guard let d = NSDictionary(contentsOfFile: "\(dir)/\(f)") as? [String: Any] else { continue }
            let label = d["Label"] as? String ?? (f as NSString).deletingPathExtension
            if ["com.google.", "com.apple.", "homebrew."].contains(where: { label.hasPrefix($0) }) { continue }
            let schedule: Schedule
            if let one = d["StartCalendarInterval"] as? [String: Any] { schedule = .specs([spec(one)]) }
            else if let many = d["StartCalendarInterval"] as? [[String: Any]] { schedule = .specs(many.map(spec)) }
            else if let si = d["StartInterval"] as? Int { schedule = .interval(si) }
            else { continue }
            let args = (d["ProgramArguments"] as? [String]) ?? [(d["Program"] as? String) ?? ""]
            var j = Job(id: "launchd:\(label)", source: .launchd, title: label, detail: args.joined(separator: " "), owner: label,
                        schedule: schedule, duration: 600, estimated: true)
            j.enabled = !(d["Disabled"] as? Bool ?? false)
            j.place = "\(dir)/\(f)"
            j.cwd = d["WorkingDirectory"] as? String ?? ""
            j.raw = args.joined(separator: " ")
            out.append(j)
        }
        return out
    }

    static func spec(_ d: [String: Any]) -> TimeSpec {
        func one(_ k: String, _ all: ClosedRange<Int>) -> Set<Int> { (d[k] as? Int).map { [$0] } ?? Set(all) }
        var dows = one("Weekday", 0...6)
        if dows.contains(7) { dows.remove(7); dows.insert(0) }
        return TimeSpec(minutes: one("Minute", 0...59), hours: one("Hour", 0...23), doms: one("Day", 1...31), months: one("Month", 1...12),
                        dows: dows, domAny: d["Day"] == nil, dowAny: d["Weekday"] == nil)
    }

    static func run(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Outcome of a calendar entry

enum Outcome: String {
    case upcoming, running, unclosed, ok, partial, failed, cancelled, moved

    var label: String {
        switch self {
        case .upcoming: return "Planned"
        case .running: return "Running now"
        case .unclosed: return "Over, no result recorded"
        case .ok: return "Done"
        case .partial: return "Partly done"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .moved: return "Moved"
        }
    }
    var symbol: String {
        switch self {
        case .upcoming: return "clock"
        case .running: return "play.circle.fill"
        case .unclosed: return "questionmark.circle"
        case .ok: return "checkmark.circle.fill"
        case .partial: return "exclamationmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .cancelled: return "slash.circle.fill"
        case .moved: return "arrow.uturn.right.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .upcoming: return .secondary
        case .running: return .green
        case .unclosed: return .yellow
        case .ok: return .green
        case .partial: return .orange
        case .failed: return .red
        case .cancelled: return .gray
        case .moved: return .gray
        }
    }
    var needsRerun: Bool { self == .failed || self == .partial || self == .cancelled || self == .moved }
}

extension Job {
    /// What happened. The `outcome` column when Claude filled it; for older entries it is read from the note.
    func outcome(now: Date) -> Outcome {
        guard source == .calendar else { return .upcoming }
        if closed.isEmpty {
            if isRecurring { return nextOccurrence(after: now).map { $0.start <= now ? .running : .upcoming } ?? .upcoming }
            guard case .fixed(let s, _) = schedule else { return .upcoming }
            if now < s { return .upcoming }
            return now < s.addingTimeInterval(duration) ? .running : .unclosed
        }
        if let o = Outcome(rawValue: outcomeField), [.ok, .partial, .failed, .cancelled, .moved].contains(o) { return o }
        let n = note.lowercased().replacingOccurrences(of: "0 failed", with: "")
        func has(_ words: [String]) -> Bool { words.contains { n.contains($0) } }
        if closed == "removed" {
            return has(["moved", "re-arm", "re-add", "rearm", "earlier", "later", "starts now", "resched", "new time", "longer window"]) ? .moved : .cancelled
        }
        let noneRan = n.range(of: #"(^|[^0-9])0 of \d"#, options: .regularExpression) != nil
        if n.hasPrefix("fail") || noneRan || has(["failed:", "did not start", "did not run", "oomkilled", "crashed", "aborted"]) { return .failed }
        if has(["partly", "partial", "held back", "not run", "blocked", "stopped "]) { return .partial }
        return .ok
    }
}
