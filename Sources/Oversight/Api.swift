import Foundation
import Network

/// The API of Oversight: the same data the window shows, as JSON. It reads every schedule and never changes one.
/// The one thing it writes is the result of a run or test, into Oversight's own store (ApiResults.swift).
/// Two doors, one set of answers:
///   - HTTP on this Mac only, while the app is open:  http://127.0.0.1:47600/summary
///   - the command line, with or without the app:      Oversight --api summary   (wrapper: ~/.claude/bin/oversight)
/// Times are local, "yyyy-MM-dd HH:mm", the format `night-schedule` takes.
enum Api {
    static let version = 2
    static let defaultPort: UInt16 = 47600
    static var port: UInt16 { UInt16(ProcessInfo.processInfo.environment["OVERSIGHT_PORT"] ?? "") ?? defaultPort }

    static let help = """
    Oversight API. Every schedule Claude set up on this Mac (the Claude calendar (night-schedule), Claude scheduled
    tasks, cron and launchd) and the results of their runs. Times are local, "yyyy-MM-dd HH:mm".

    Command line (works with the app open or closed):   oversight <command> [options]
    HTTP (this Mac only, while the app is open):        http://127.0.0.1:\(defaultPort)/<command>?option=value

      summary                 what runs now, what needs a look, what comes up in 24 h, how many overlaps
      search WORDS            everything that holds the words: tasks of every source (also calendar entries closed
                              long ago, cancelled or moved), saved results with their reports, and the whole run
                              log. Every word must be found, case ignored; "two words" in quotes stay together.
                              Lists: tasks (come up or repeat), past_tasks (done, failed, cancelled, moved),
                              results (newest first), only_mentioned (a word is only in a long text: a report, a
                              job's output, a command line). Each hit says where the words were (found_in,
                              text_around) when that is not its title.  --in all|tasks|results  --limit 100 (1-2000)
                              --status failed | problems (failed or partly done) | partly_done | ok (successful) |
                                       no_result (never ran or no result recorded) | cancelled (or moved) |
                                       active (planned, running, scheduled) | running | paused
                              --days N   only what ran or was due in the last N days (and what runs now)
                              --next N   only tasks whose next run is in the next N days
                              Examples: search backup --status failed --days 7    search qwen
                                        search "speed test" studio
      tasks                   the tasks. --source calendar|claude_task|cron|launchd
                              --state active (default: planned, running, scheduled) | needs_look | finished |
                                      paused | background | all | any state name, comma-separated
                              --q TEXT (in title, text, session, machine)
      task ID                 one task in full: db:60 (or 60), claude:<id>, cron:<name>@<expr>, launchd:<label>,
                              with its next runs and its overlaps
      overlaps                --days 7 (1-35)  --level conflict|overlap|same_time
                              conflict: same machine or resource at the same time (the `night-schedule check` rule)
                              overlap: two calendar jobs on the same machine at the same time that the calendar
                                       allows (for example both only use a shared model server)
                              Jobs on different machines never overlap; a job that uses two machines overlaps
                              on each of them.
                              same_time: cron, launchd or Claude tasks that start within 5 minutes of each other
      day [DATE]              one day in half-hour slots, machine by machine: for each machine its open and
                              taken stretches and the tasks in them. Machines are independent; a job on two
                              machines takes its slots on both.
                              DATE: today (default), tomorrow, yesterday or yyyy-MM-dd
                              --for NAME     one machine or resource only (\(MachineConfig.current.ids.joined(separator: ", ")), ...);
                                             --for everything: a slot is taken when any machine is busy
                              --noon         noon to noon (a whole night in one piece)
                              --days N       N days in a row (1-14)
                              --tasks no     leave out the task lists
      results                 results of runs and tests, newest first. Three kinds (`from`): saved = a Claude session
                              saved it here; calendar = the outcome and note of a closed calendar entry;
                              run_log = exit code and last output of a cron or launchd run that track-run.sh
                              logged (jobs that run more than 4 times a day: only their failed runs of the last 3 days).
                              --days 14 (1-366)  --task ID  --outcome ok|partial|failed  --from saved|calendar|run_log
                              --kind model-test   tests of LLMs (speed, quality) and of inference engines: results
                                     marked so when saved, and results whose text or numbers say so (tok/s, benchmark,
                                     an engine or model name with "test", a job that uses a model_resources name; downloads,
                                     deploys and moves are left out); those carry kind_recognised_from_text.
                                     Speeds written in a text are in speeds_in_text.
                              --for MACHINE  --session NAME  --latest (only the newest result of each task)
                              --q TEXT  --limit 100 (1-1000)  --removed (also removed ones)
      result ID               one result in full, with its long text: 12, calendar:66, run:174320
      compare                 the numbers of speed test results side by side, across runs: one line per thing measured
                              in one run (mxfp4_0318 on 15 Dec, mxfp4_0318 on 16 Dec), its values, and the change in
                              percent from the run before. Only results with numbers take part.
                              --kind model-test (default) | all | TAG   --task ID   --q TEXT   --days 366 (1-366)
      result add ...          save the result of a run or test (see below)
      result update ID ...    change a saved result: the options of add; only what you give changes
      result remove ID        take a saved result out of the lists (it stays in the store, marked). --note "why"
      help                    this text

    Saving a result (the only thing this API writes; it goes into Oversight's own store):
      oversight result add --task db:66 --outcome ok|partial|failed --summary "one line: what came out"
            [--details "long text" | --details-file report.md | --details -      (- reads standard input)]
            [--number name=value ...]    figures to compare between runs: --number tok_s=127 --number load_s=41
            [--file PATH ...]            logs and reports; they stay where they are, the result points to them
            [--start "..." --end "..."]  when it really ran (default: the task's time, or its latest run)
            [--machine NAME,NAME] [--session NAME] [--title "..."]
            [--kind model-test]          for a test of an LLM (speed, quality) or of an inference engine, so the
                                         filter finds it for sure; give the speeds as numbers (tok_s=127)
      To read well in Oversight's result window: write the long text in Markdown (tables where there are rows to
      compare), and name each number <what was measured>_<measure>_<unit>, unit last (_s, _ms, _tok_s, _gb, _pct):
      iq3_0334_first32k_s, iq3_0334_write_tok_s, mxfp4_0334_first32k_s. Such numbers are shown as one table, a row
      per thing measured and a column per measure.
      --task: the task the run belongs to (db:66 or 66, cron:..., launchd:..., claude:...; ids are in `tasks`).
      For a run that is no task in Oversight leave --task out and give --title. One result per run: a task that
      repeats gets a new result each time. It prints the saved result with its number.
      Over HTTP: POST /result/add (also /result/update, /result/remove) with Content-Type: application/json and
      the same names: {"task": "db:66", "outcome": "ok", "summary": "...", "details": "...",
      "numbers": {"tok_s": 127}, "files": ["/path/log"], "kind": "model-test", "start": "...", "end": "...",
      "session_id": "local_...", "folder": "/path"}. For update and remove add "id": 12.
      Saving a result does not close a calendar entry: `night-schedule done ID --outcome ... --note ...` stays the
      rule for that.

    States: planned, running, over_no_result, done, partly_done, failed, cancelled, moved (calendar entries);
    scheduled, paused, background (cron, launchd, Claude tasks; background = runs many times a day).
    A cron, launchd or Claude task has no known length: in `day` it takes the half hour it starts in, on
    \(MachineConfig.current.thisMac) (this Mac).\(MachineConfig.current.runsOnText.isEmpty ? "" : " " + MachineConfig.current.runsOnText + ".")
    Machines and the names that mean them: ~/.claude/oversight/machines.json (see the README).

    Reading changes nothing, and the API never changes a schedule. To add, move or close a calendar job use
    ~/.claude/bin/night-schedule (check, add, update, done, remove); before arming a job, `night-schedule check`
    stays the rule.
    """

    // MARK: answers

    /// (HTTP status, body). The body is a JSON object, or a String for plain text.
    static func answer(path: String, query q: [String: String], snap: Store.Snapshot) -> (Int, Any) {
        let cmd = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        switch cmd {
        case "", "help": return (200, help)
        case "summary": return (200, summary(snap))
        case "tasks": return (200, tasks(snap, q))
        case "task": return task(snap, q)
        case "overlaps": return overlaps(snap, q)
        case "day": return day(snap, q)
        case "results": return results(snap, q)
        case "result": return result(snap, q)
        case "compare": return compare(snap, q)
        case "search": return search(snap, q)
        case "result/add", "result/update", "result/remove":
            return (405, ["error": "saving takes POST with a JSON body (or the command line: oversight \(cmd.replacingOccurrences(of: "/", with: " ")) ...)"])
        default: return (404, ["error": "unknown command \"\(cmd)\"", "commands": ["summary", "search", "tasks", "task", "overlaps", "day", "results", "result", "compare", "help"]])
        }
    }

    static func ts(_ d: Date) -> String { Fmt.db.string(from: d) }

    static func sourceName(_ s: Source) -> String { s == .claude ? "claude_task" : s.rawValue }

    static func state(_ j: Job, now: Date) -> String {
        if j.source == .calendar {
            switch j.outcome(now: now) {
            case .upcoming: return "planned"
            case .running: return "running"
            case .unclosed: return "over_no_result"
            case .ok: return "done"
            case .partial: return "partly_done"
            case .failed: return "failed"
            case .cancelled: return "cancelled"
            case .moved: return "moved"
            }
        }
        if !j.enabled { return "paused" }
        return j.isFrequent ? "background" : "scheduled"
    }

    static let stateGroups: [String: Set<String>] = [
        "active": ["planned", "running", "scheduled"],
        "needs_look": ["failed", "partly_done", "over_no_result"],
        "finished": ["done", "partly_done", "failed", "cancelled", "moved", "over_no_result"],
    ]

    /// The run in progress or the next one.
    static func nextRun(_ j: Job, now: Date) -> DateInterval? {
        guard j.closed.isEmpty, j.enabled else { return nil }
        return j.nextOccurrence(after: now)
    }

    static func run(_ w: DateInterval, _ j: Job) -> [String: Any] {
        var r: [String: Any] = ["start": ts(w.start)]
        if !j.estimated { r["end"] = ts(w.end) }
        return r
    }

    static func task(_ j: Job, now: Date, full: Bool) -> [String: Any] {
        var d: [String: Any] = ["id": j.id, "source": sourceName(j.source), "title": j.title, "state": state(j, now: now),
                                "when": j.scheduleText, "repeats": j.repeatText]
        if let n = j.dbId { d["number"] = n }
        if j.source == .calendar {
            if case .fixed(let s, let rep) = j.schedule {
                if rep == .none { d["start"] = ts(s); d["end"] = ts(s.addingTimeInterval(j.duration)) } else { d["first_run"] = ts(s) }
            }
            if !j.owner.isEmpty { d["session"] = j.owner }
        } else {
            d["length_known"] = false
            if !j.owner.isEmpty && j.owner != j.title { d["name"] = j.owner }
        }
        if let n = nextRun(j, now: now) { d["next_run"] = run(n, j) }
        if !j.uses.isEmpty { d["uses"] = j.uses.sorted() }
        if !j.restarts.isEmpty { d["restarts"] = j.restarts.sorted() }
        if !j.note.isEmpty { d["note"] = j.note }
        if let r = j.retryOf { d["repeat_of"] = r }
        if let r = j.retriedBy { d["repeated_as"] = r }
        if j.retryGuessed { d["repeat_link_guessed"] = true }
        if let c = j.coveredBy { d["described_by_calendar_entry"] = c }
        guard full else { return d }
        if !j.detail.isEmpty && j.detail != j.title { d["what"] = j.detail }
        if !j.place.isEmpty { d[j.source == .calendar ? "armed_by" : "file"] = j.place }
        if !j.raw.isEmpty { d["line"] = j.raw }
        if !j.cwd.isEmpty { d["folder"] = j.cwd }
        if let lr = j.lastRun { d["last_run"] = ts(lr) }
        if let a = j.addedAt { d["added"] = ts(a) }
        if let c = j.closedAt { d["closed"] = ts(c) }
        if !j.sessionId.isEmpty {
            d["claude_session"] = j.sessionId
            if let live = ClaudeLink.liveSession(j.sessionId) {
                d["claude_thread"] = live.title
                d["open_link"] = "claude://code/continue?session=\(live.id)"
            }
        }
        return d
    }

    static func brief(_ j: Job, now: Date) -> [String: Any] {
        var d: [String: Any] = ["id": j.id, "title": j.title, "state": state(j, now: now)]
        if j.source == .calendar, case .fixed(let s, let rep) = j.schedule, rep == .none || !j.closed.isEmpty {
            d["start"] = ts(s); d["end"] = ts(s.addingTimeInterval(j.duration))
        } else if let n = nextRun(j, now: now) {
            d.merge(run(n, j)) { a, _ in a }
        }
        if !j.uses.isEmpty { d["uses"] = j.uses.sorted() }
        return d
    }

    static func overlap(_ o: Overlap, _ snap: Store.Snapshot) -> [String: Any] {
        let level = o.level == .conflict ? "conflict" : (o.level == .overlap ? "overlap" : "same_time")
        let tasks: [[String: Any]] = o.jobIds.compactMap { id in
            snap.jobs.first { $0.id == id }.map { ["id": $0.id, "title": $0.title] }
        }
        return ["level": level, "reason": o.reason, "start": ts(o.when.start), "end": ts(o.when.end), "repeats": o.recurring, "tasks": tasks]
    }

    // MARK: commands

    static func summary(_ snap: Store.Snapshot) -> [String: Any] {
        let now = snap.now
        let live = snap.jobs.filter { $0.coveredBy == nil }
        var counts: [String: Int] = [:]
        for j in live { counts[state(j, now: now), default: 0] += 1 }
        let running = live.filter { j in
            if j.source == .calendar { return state(j, now: now) == "running" }
            return j.enabled && !j.isFrequent && (nextRun(j, now: now).map { $0.start <= now } ?? false)
        }
        let look = live.filter { stateGroups["needs_look"]!.contains(state($0, now: now)) }.sorted { a, b in
            if case .fixed(let x, _) = a.schedule, case .fixed(let y, _) = b.schedule { return x > y }
            return false
        }
        var coming: [(Date, Job)] = []
        for j in live where !j.isFrequent {
            if let n = nextRun(j, now: now), n.start > now, n.start < now.addingTimeInterval(86400) { coming.append((n.start, j)) }
        }
        coming.sort { $0.0 < $1.0 }
        let main = snap.overlaps.filter { $0.level != .sameTime }
        return [
            "now": ts(now), "timezone": TimeZone.current.identifier, "api_version": version,
            "states": counts,
            "running_now": running.map { brief($0, now: now) },
            "needs_a_look": look.map { j -> [String: Any] in
                var d = brief(j, now: now)
                if !j.note.isEmpty { d["note"] = j.note }
                if let r = j.retriedBy { d["repeated_as"] = r }
                return d
            },
            "next_24_hours": coming.map { brief($0.1, now: now) },
            "overlaps_next_7_days": [
                "conflicts": main.filter { $0.level == .conflict }.count,
                "overlaps": main.filter { $0.level == .overlap }.count,
                "same_time_groups": snap.overlaps.count - main.count,
                "list": main.map { overlap($0, snap) },
            ] as [String: Any],
            "results": resultsSummary(snap),
            "problems": snap.problems,
        ]
    }

    static func tasks(_ snap: Store.Snapshot, _ q: [String: String]) -> [String: Any] {
        let now = snap.now
        let want = (q["state"] ?? "active").lowercased()
        let states: Set<String>? = want == "all" ? nil : (stateGroups[want] ?? Set(want.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }))
        let source = q["source"]?.lowercased()
        let text = q["q"]?.lowercased() ?? ""
        var rows: [(Date, [String: Any])] = []
        var last: [String: RunResult] = [:]
        for r in snap.results where !r.task.isEmpty && last[r.task] == nil { last[r.task] = r }
        for j in snap.jobs {
            if j.coveredBy != nil && want != "all" { continue }      // shown once, as its calendar entry
            if let s = source, s != sourceName(j.source), !(s == "claude" && j.source == .claude) { continue }
            if let st = states, !st.contains(state(j, now: now)) { continue }
            if !text.isEmpty {
                let hay = "\(j.title) \(j.detail) \(j.owner) \(j.place) \(j.uses.union(j.restarts).joined(separator: " "))".lowercased()
                if !hay.contains(text) { continue }
            }
            var key = nextRun(j, now: now)?.start ?? .distantFuture
            if !j.closed.isEmpty, case .fixed(let s, _) = j.schedule { key = s }
            var d = task(j, now: now, full: q["full"] != nil)
            if let r = last[j.id] { d["last_result"] = ["id": r.number.map { $0 as Any } ?? r.id, "outcome": r.outcome, "summary": r.summary, "when": ts(r.when)] as [String: Any] }
            rows.append((key, d))
        }
        rows.sort { $0.0 < $1.0 }
        return ["now": ts(now), "count": rows.count, "state": want, "tasks": rows.map { $0.1 }]
    }

    static func task(_ snap: Store.Snapshot, _ q: [String: String]) -> (Int, Any) {
        var id = (q["id"] ?? "").trimmingCharacters(in: .whitespaces)
        if id.hasPrefix("#") { id.removeFirst() }
        if Int(id) != nil { id = "db:" + id }
        guard let j = snap.jobs.first(where: { $0.id == id }) ?? snap.calendarAll.first(where: { $0.id == id }) else {
            let hint = id.isEmpty ? "give an id: task db:60" : "no task with id \"\(id)\""
            return (404, ["error": hint])
        }
        var d = task(j, now: snap.now, full: true)
        if j.closed.isEmpty && j.enabled {
            let runs = j.occurrences(from: snap.now, to: snap.now.addingTimeInterval(14 * 86400)).prefix(10)
            d["runs_next_14_days"] = runs.map { run($0, j) }
        }
        d["overlaps_next_7_days"] = snap.overlaps.filter { $0.jobIds.contains(j.id) }.map { overlap($0, snap) }
        let mine = snap.results.filter { $0.task == j.id }
        d["results_count"] = mine.count
        d["results"] = mine.prefix(10).map { resultDict($0, full: false) }
        return (200, d)
    }

    static func overlaps(_ snap: Store.Snapshot, _ q: [String: String]) -> (Int, Any) {
        let days = Int(q["days"] ?? "7") ?? 0
        guard (1...35).contains(days) else { return (400, ["error": "days must be 1 to 35"]) }
        var list = days == 7 ? snap.overlaps : OverlapFinder.find(snap.jobs, now: snap.now, days: Double(days))
        if let l = q["level"]?.lowercased() {
            guard let lv: Overlap.Level = ["conflict": .conflict, "overlap": .overlap, "same_time": .sameTime][l] else {
                return (400, ["error": "level must be conflict, overlap or same_time"])
            }
            list = list.filter { $0.level == lv }
        }
        return (200, [
            "now": ts(snap.now), "days": days,
            "conflicts": list.filter { $0.level == .conflict }.count,
            "overlaps": list.filter { $0.level == .overlap }.count,
            "same_time_groups": list.filter { $0.level == .sameTime }.count,
            "list": list.map { overlap($0, snap) },
        ] as [String: Any])
    }

    static func day(_ snap: Store.Snapshot, _ q: [String: String]) -> (Int, Any) {
        let word = (q["date"] ?? "today").lowercased()
        let today = cal.startOfDay(for: snap.now)
        var start: Date
        switch word {
        case "today": start = today
        case "tomorrow": start = cal.date(byAdding: .day, value: 1, to: today) ?? today
        case "yesterday": start = cal.date(byAdding: .day, value: -1, to: today) ?? today
        default:
            guard let d = Fmt.make("yyyy-MM-dd").date(from: word) else {
                return (400, ["error": "date must be today, tomorrow, yesterday or yyyy-MM-dd"])
            }
            start = d
        }
        let noon = q["noon"] != nil || q["from"]?.lowercased() == "noon"
        if noon { start = start.addingTimeInterval(12 * 3600) }
        let days = Int(q["days"] ?? "1") ?? 0
        guard (1...14).contains(days) else { return (400, ["error": "days must be 1 to 14"]) }
        let names = (Machines.known + DayPlan.resources(snap.jobs)).uniqued()
        let want = (q["for"] ?? "").lowercased()
        if !want.isEmpty && want != "everything" && !names.contains(want) {
            return (400, ["error": "no machine or resource \"\(want)\"", "names": names + ["everything"]])
        }
        let withTasks = !["no", "0", "false"].contains((q["tasks"] ?? "yes").lowercased())
        var out: [[String: Any]] = []
        for n in 0..<days {
            let s = cal.date(byAdding: .day, value: n, to: start) ?? start
            var day: [String: Any] = ["from": ts(s), "to": ts(s.addingTimeInterval(86400))]
            if want == "everything" {
                day.merge(machineDay(snap, start: s, only: nil, withTasks: withTasks)) { a, _ in a }
            } else if !want.isEmpty {
                day.merge(machineDay(snap, start: s, only: { Machines.uses($0, want) }, withTasks: withTasks)) { a, _ in a }
            } else {
                day["machines"] = Machines.dayKeys(jobs: snap.jobs, start: s, hidden: []).map { key -> [String: Any] in
                    var m = machineDay(snap, start: s, only: { Machines.columns(of: $0).contains(key) }, withTasks: withTasks)
                    for k in ["over_until", "open_note"] { if let v = m.removeValue(forKey: k) { day[k] = v } }
                    m["machine"] = key
                    m["name"] = Machines.title(key)
                    return m
                }
            }
            out.append(day)
        }
        var d: [String: Any] = ["now": ts(snap.now), "slot_minutes": 30, "for": want.isEmpty ? "each machine" : want, "names": names]
        if want.isEmpty {
            let on = MachineConfig.current.runsOnText
            d["counted"] = "each machine has its own slots. A calendar job takes its slots on every machine it uses\(on.isEmpty ? "" : " (" + on + ")"). Cron, launchd and Claude tasks run on \(Machines.this) and take the half hour they start in. Cancelled and moved jobs and background watchers take nothing."
        } else if want == "everything" {
            d["counted"] = "a slot is taken when any machine is busy"
        } else {
            d["counted"] = "only tasks on \(want) take a slot"
        }
        if days == 1 { d.merge(out[0]) { a, _ in a } } else { d["days"] = out }
        return (200, d)
    }

    /// Open and taken stretches of one day for the tasks that pass `only` (one machine), or for all tasks.
    static func machineDay(_ snap: Store.Snapshot, start: Date, only: ((Job) -> Bool)?, withTasks: Bool) -> [String: Any] {
        let plan = DayPlan.make(jobs: snap.jobs, start: start, now: snap.now, hidden: [], maxCols: 9999, only: only)
        func label(_ e: DayEvent) -> String { (e.job.dbId.map { "#\($0) " } ?? "") + e.job.title }
        var taken: [[String: Any]] = []
        var i = 0
        while i < DayPlan.slotCount {
            guard plan.taken[i] else { i += 1; continue }
            var k = i
            while k + 1 < DayPlan.slotCount, plan.taken[k + 1] { k += 1 }
            let names = plan.events.filter { $0.counts && $0.first <= k && $0.last >= i }.map(label).uniqued()
            taken.append(["start": ts(plan.time(i)), "end": ts(plan.time(k + 1)), "minutes": (k - i + 1) * 30, "tasks": names])
            i = k + 1
        }
        var d: [String: Any] = [
            "open": plan.open.map { ["start": ts(plan.time($0.first)), "end": ts(plan.time($0.last + 1)), "minutes": ($0.last - $0.first + 1) * 30] as [String: Any] },
            "open_minutes": plan.openSlots * 30,
            "taken": taken,
        ]
        if plan.background > 0 { d["background_watchers_not_counted"] = plan.background }
        if plan.firstFuture > 0 {
            d["over_until"] = ts(plan.time(min(plan.firstFuture, DayPlan.slotCount)))
            d["open_note"] = plan.firstFuture >= DayPlan.slotCount ? "this day is over: no open slots listed" : "open lists only slots that are not over yet"
        }
        if withTasks {
            d["tasks"] = plan.events.map { e -> [String: Any] in
                var t: [String: Any] = ["id": e.job.id, "title": e.job.title, "source": sourceName(e.job.source), "start": ts(e.real.start),
                                        "takes_slot": e.counts]
                if !e.job.estimated { t["end"] = ts(e.real.end) } else { t["length_known"] = false }
                if e.job.source == .calendar { t["state"] = state(e.job, now: snap.now) }
                if !e.job.uses.isEmpty { t["uses"] = e.job.uses.sorted() }
                if !e.job.restarts.isEmpty { t["restarts"] = e.job.restarts.sorted() }
                if !e.counts { t["why_not"] = state(e.job, now: snap.now) }
                return t
            }
        }
        return d
    }

    // MARK: output

    static func encode(_ body: Any, compact: Bool = false) -> Data {
        if let s = body as? String { return Data((s + "\n").utf8) }
        var opts: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if !compact { opts.insert(.prettyPrinted) }
        return ((try? JSONSerialization.data(withJSONObject: body, options: opts)) ?? Data("{}".utf8)) + Data("\n".utf8)
    }

    /// `Oversight --api day tomorrow --for studio`: prints the answer, returns the exit code.
    static func commandLine(_ args: [String]) -> Int32 {
        var a = args
        var cmd = a.isEmpty ? "help" : a.removeFirst()
        if ["-h", "--help"].contains(cmd) { cmd = "help" }
        var q: [String: String] = [:]
        var positional: [String] = []
        var i = 0
        while i < a.count {
            if a[i].hasPrefix("--") {
                let k = String(a[i].dropFirst(2))
                // a flag given twice (--number, --file) keeps every value, one per line
                if i + 1 < a.count, !a[i + 1].hasPrefix("--") { q[k] = q[k].map { $0 + "\n" + a[i + 1] } ?? a[i + 1]; i += 2 } else { q[k] = "1"; i += 1 }
            } else {
                positional.append(a[i]); i += 1
            }
        }
        var writes = false
        if cmd == "result", let verb = positional.first, ["add", "update", "remove"].contains(verb) {
            cmd = "result/" + verb; writes = true
            positional.removeFirst()
            if let id = positional.first, verb != "add" { q["id"] = id }
        }
        if let p = positional.first {
            switch cmd {
            case "task", "result": q["id"] = p
            case "day": q["date"] = p
            case "tasks", "results", "compare": q["q"] = p
            // `oversight search "speed test" studio`: the shell drops the quotes, so a word with a space was a phrase
            case "search": q["q"] = positional.map { $0.contains(" ") && !$0.contains("\"") ? "\"\($0)\"" : $0 }.joined(separator: " ")
            default: break
            }
        }
        let compact = q.removeValue(forKey: "compact") != nil
        let snap = cmd == "help" ? Store.Snapshot(jobs: [], overlaps: [], problems: [], now: Date()) : Store.snapshot(fresh: true)
        let (status, body) = writes ? writeFromCommandLine(path: cmd, options: q, snap: snap) : answer(path: cmd, query: q, snap: snap)
        FileHandle.standardOutput.write(encode(body, compact: compact))
        return status < 300 ? 0 : 1
    }
}

// MARK: - HTTP

/// Serves the API on 127.0.0.1 only. GET reads. POST saves a result (JSON body) and nothing else.
final class ApiServer {
    static let shared = ApiServer()
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "oversight.api")
    private var changed: () -> Void = {}

    func start(report: @escaping (String) -> Void, changed: @escaping () -> Void = {}) {
        let port = Api.port
        guard listener == nil, let p = NWEndpoint.Port(rawValue: port) else { return }
        self.changed = changed
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: p)
        params.allowLocalEndpointReuse = true
        func tell(_ s: String) { DispatchQueue.main.async { report(s) } }
        do {
            let l = try NWListener(using: params)
            l.stateUpdateHandler = { st in
                switch st {
                case .ready: tell("http://127.0.0.1:\(port)")
                case .failed(let e), .waiting(let e): tell("off: port \(port) is not free (\(e.localizedDescription))")
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in
                c.start(queue: self?.queue ?? .global())
                self?.read(c, Data(), continued: false)
            }
            l.start(queue: queue)
            listener = l
        } catch {
            tell("off: \(error.localizedDescription)")
        }
    }

    private static func header(_ name: String, _ lines: [String]) -> String? {
        lines.dropFirst().first { $0.lowercased().hasPrefix(name + ":") }
            .map { String($0.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
    }

    private func read(_ c: NWConnection, _ buffer: Data, continued: Bool) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self else { c.cancel(); return }
            var buf = buffer
            if let d = data { buf.append(d) }
            guard let r = buf.range(of: Data("\r\n\r\n".utf8)) else {
                if done || err != nil || buf.count > 32768 { c.cancel() } else { self.read(c, buf, continued: continued) }
                return
            }
            let lines = String(decoding: buf[..<r.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let length = Self.header("content-length", lines).flatMap { Int($0) } ?? 0
            if length > Api.maxBody {
                self.send(c, 413, ["error": "the body is too large (\(Api.maxBody) bytes at most): keep long reports as files and give their paths"])
            } else if buf.count - r.upperBound >= length {
                self.respond(c, lines, buf.subdata(in: r.upperBound..<(r.upperBound + length)))
            } else if done || err != nil {
                c.cancel()
            } else {
                var told = continued
                if !told, Self.header("expect", lines)?.lowercased() == "100-continue" {
                    told = true
                    c.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                }
                self.read(c, buf, continued: told)
            }
        }
    }

    private func respond(_ c: NWConnection, _ lines: [String], _ payload: Data) {
        let parts = lines[0].split(separator: " ")
        // A web page must not be able to read this through a made-up host name.
        let host = (Self.header("host", lines) ?? "").lowercased()
        let hostName = host.split(separator: ":").first.map(String.init) ?? ""
        guard parts.count >= 2, ["GET", "POST"].contains(String(parts[0])) else {
            return send(c, 405, ["error": "GET reads; POST /result/add saves a result"])
        }
        guard host.isEmpty || ["127.0.0.1", "localhost"].contains(hostName) else {
            return send(c, 403, ["error": "this API answers on 127.0.0.1 only"])
        }
        let comps = URLComponents(string: String(parts[1]))
        var q: [String: String] = [:]
        for item in comps?.queryItems ?? [] { q[item.name] = item.value ?? "1" }
        let path = comps?.path ?? "/"
        if parts[0] == "GET" {
            let (status, body) = Api.answer(path: path, query: q, snap: Store.snapshot())
            return send(c, status, body)
        }
        // Saving. A web page in a browser must not be able to write: it sends an Origin, and it cannot send JSON
        // to another site without asking first (which is refused above: only GET and POST are answered).
        guard Self.header("origin", lines) == nil else { return send(c, 403, ["error": "a web page may not write here"]) }
        guard (Self.header("content-type", lines) ?? "").lowercased().hasPrefix("application/json") else {
            return send(c, 415, ["error": "send the result as JSON with Content-Type: application/json"])
        }
        guard var fields = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else {
            return send(c, 400, ["error": "the body is not a JSON object"])
        }
        for (k, v) in q where fields[k] == nil { fields[k] = v }
        let (status, body) = Api.write(path: path, fields: fields, snap: Store.snapshot(fresh: true))
        if status < 300 { DispatchQueue.main.async { self.changed() } }
        send(c, status, body)
    }

    private func send(_ c: NWConnection, _ status: Int, _ body: Any) {
        let data = Api.encode(body, compact: false)
        let reason = [200: "OK", 201: "Created", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed",
                      413: "Payload Too Large", 415: "Unsupported Media Type", 500: "Internal Server Error"][status] ?? "OK"
        let type = body is String ? "text/plain" : "application/json"
        let headText = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type); charset=utf-8\r\nContent-Length: \(data.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data(headText.utf8) + data, completion: .contentProcessed { _ in c.cancel() })
    }
}
