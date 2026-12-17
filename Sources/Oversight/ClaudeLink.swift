import AppKit
import Foundation

/// Opens a task in the Claude desktop app: the session that registered it when that session still exists,
/// otherwise a new Claude Code draft in the task's project folder with the task written out, ready to be changed.
enum ClaudeLink {
    static let home = Paths.home

    static func open(_ job: Job, forceNew: Bool = false) {
        if !forceNew, let sid = liveSession(job.sessionId)?.id, let url = URL(string: "claude://code/continue?session=\(sid)") {
            NSWorkspace.shared.open(url)
            return
        }
        draft(prompt: changePrompt(job), folder: folder(for: job))
    }

    static func resolve(_ o: Overlap, jobs: [Job]) {
        let involved = o.jobIds.compactMap { id in jobs.first { $0.id == id } }
        var p = "Oversight shows that these scheduled tasks overlap (\(Fmt.window(o.when)): \(o.reason)).\n\n"
        for j in involved { p += describe(j) + "\n\n" }
        p += "Look at how each one is armed right now, tell me whether the overlap is a real problem, and propose which one to move. "
        p += "Change nothing until I say so. When a time changes, change the armed job itself and its calendar entry (`~/.claude/bin/night-schedule update ID ...`).\n"
        draft(prompt: p, folder: involved.first.flatMap(folder(for:)))
    }

    /// A result opens the thread that saved it, else the thread behind its task, else a new draft with the result written out.
    static func open(_ r: RunResult, job: Job?) {
        if let sid = liveSession(r.sessionId)?.id, let url = URL(string: "claude://code/continue?session=\(sid)") {
            NSWorkspace.shared.open(url)
            return
        }
        if let j = job, liveSession(j.sessionId) != nil { open(j); return }
        var p = "I opened this result from Oversight and want to look into it.\n\n"
        p += "Result \(r.number.map { "#\($0)" } ?? r.id) (\(r.from.label)): \(r.title)\n"
        p += "Outcome: \(r.outcome) · \(Fmt.db.string(from: r.when))\nSummary: \(clip(r.summary, 400))\n"
        if !r.files.isEmpty { p += "Files: \(r.files.prefix(8).joined(separator: ", "))\n" }
        if let j = job { p += "\n" + describe(j) + "\n" }
        p += "\nThe full result: `~/.claude/bin/oversight result \(r.id)`. Tell me in a few lines what happened and what, if anything, should be done. Change nothing until I say so.\n"
        var isDir: ObjCBool = false
        let folder = !r.cwd.isEmpty && FileManager.default.fileExists(atPath: r.cwd, isDirectory: &isDir) && isDir.boolValue ? r.cwd : job.flatMap(folder(for:))
        draft(prompt: p, folder: folder)
    }

    /// Title of the thread a click opens; nil when the thread is gone (then a new session is drafted).
    static func threadTitle(_ job: Job) -> String? { liveSession(job.sessionId)?.title }

    // MARK: prompt

    static func describe(_ j: Job) -> String {
        var l: [String] = []
        switch j.source {
        case .calendar:
            l.append("Task #\(j.dbId ?? 0) in the Claude calendar (~/.claude/night-schedule/schedule.db), registered by session \"\(j.owner)\"")
            l.append("What: \(clip(j.detail, 500))")
            l.append("When: \(j.scheduleText) · repeats: \(j.repeatText.lowercased())")
            if !j.uses.isEmpty { l.append("Uses: \(j.uses.sorted().joined(separator: ", "))" + (j.restarts.isEmpty ? "" : " · restarts: \(j.restarts.sorted().joined(separator: ", "))")) }
            if !j.place.isEmpty { l.append("Armed by: \(clip(j.place, 300))") }
            if !j.closed.isEmpty { l.append("State: \(j.closed)" + (j.note.isEmpty ? "" : " (\(clip(j.note, 300)))")) }
        case .claude:
            l.append("Claude scheduled task \"\(j.title)\" (taskId \(j.owner), prompt file \(j.place))")
            if !j.detail.isEmpty { l.append("What: \(clip(j.detail, 400))") }
            l.append("When: \(j.scheduleText)" + (j.raw.isEmpty ? "" : " (cron \(j.raw))") + (j.enabled ? "" : " · currently switched off"))
        case .cron:
            l.append("cron job \"\(j.title)\" in this Mac's crontab" + (j.enabled ? "" : " (paused)"))
            if !j.detail.isEmpty { l.append("What: \(clip(j.detail, 400))") }
            l.append("Line: \(clip(j.raw, 400))")
        case .launchd:
            l.append("launchd job \(j.title) (\(j.place))")
            l.append("When: \(j.scheduleText)")
            l.append("Runs: \(clip(j.raw, 300))")
        }
        return l.joined(separator: "\n")
    }

    static func changePrompt(_ j: Job) -> String {
        var p = "I opened this scheduled task from Oversight and want to change it.\n\n" + describe(j) + "\n\n"
        switch j.source {
        case .calendar:
            p += "First show me in two or three lines how it is armed right now. Then make my change in the armed job itself and in the calendar "
            p += "(`~/.claude/bin/night-schedule update \(j.dbId ?? 0) ...`; check for conflicts first).\n\n"
        case .claude:
            p += "Use the scheduled-tasks tools (update_scheduled_task) to change its prompt, time or recurrence.\n\n"
        case .cron:
            p += "Show me the current line, then change the crontab (back it up first).\n\n"
        case .launchd:
            p += "Show me the current timer, then change the plist and reload the job.\n\n"
        }
        p += "What I want to change (task, time or recurrence): "
        return p
    }

    static func clip(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n)) + "…" : s }

    // MARK: links

    static func draft(prompt: String, folder: String?) {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        var s = "claude://code/new?q=" + (clip(prompt, 3000).addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        if let f = folder, let enc = f.addingPercentEncoding(withAllowedCharacters: allowed) { s += "&folder=" + enc }
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }

    /// The session id when its record still exists in the Claude app and is not archived.
    static func liveSession(_ sid: String) -> (id: String, title: String)? {
        guard sid.range(of: #"^local_[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil else { return nil }
        let root = home + "/Library/Application Support/Claude/claude-code-sessions"
        let fm = FileManager.default
        for a in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
            for b in (try? fm.contentsOfDirectory(atPath: "\(root)/\(a)")) ?? [] {
                let f = "\(root)/\(a)/\(b)/\(sid).json"
                guard let data = fm.contents(atPath: f) else { continue }
                let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                return (d?["isArchived"] as? Bool ?? false) ? nil : (sid, d?["title"] as? String ?? "Claude session")
            }
        }
        return nil
    }

    /// The project folder a new Claude session should start in.
    static func folder(for j: Job) -> String? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !j.cwd.isEmpty, fm.fileExists(atPath: j.cwd, isDirectory: &isDir), isDir.boolValue { return j.cwd }
        for text in [j.place, j.raw, j.detail] {
            for token in text.split(whereSeparator: { " ,;()>".contains($0) }).map(String.init) where token.hasPrefix("/Users/") {
                var comps = (token as NSString).pathComponents          // "/", "Users", name, a, b, …
                guard comps.count > 3 else { continue }
                let groupers: Set<String> = ["Developer", "Documents", "Applications", "Projects", "Desktop"]
                let keep = groupers.contains(comps[3]) ? 5 : 4
                comps = Array(comps.prefix(keep))
                var path = NSString.path(withComponents: comps)
                while path.count > 1 {
                    if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { return path == home ? nil : path }
                    path = (path as NSString).deletingLastPathComponent
                }
            }
        }
        return nil
    }
}
