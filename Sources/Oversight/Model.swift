import Foundation
import SwiftUI

let cal = Calendar.current

/// Where a task comes from.
enum Source: String, CaseIterable, Identifiable {
    case calendar   // ~/.claude/night-schedule/schedule.db: what Claude sessions register
    case claude     // scheduled tasks of the Claude desktop app
    case cron       // crontab of this Mac
    case launchd    // ~/Library/LaunchAgents with a timer

    var id: String { rawValue }
    var label: String {
        switch self {
        case .calendar: return "Claude calendar"
        case .claude: return "Claude scheduled task"
        case .cron: return "cron"
        case .launchd: return "launchd"
        }
    }
    var chip: String {
        switch self {
        case .calendar: return "Claude calendar"
        case .claude: return "Claude tasks"
        case .cron: return "cron"
        case .launchd: return "launchd"
        }
    }
    var color: Color {
        switch self {
        case .calendar: return .blue
        case .claude: return .orange
        case .cron: return .teal
        case .launchd: return .purple
        }
    }
    var symbol: String {
        switch self {
        case .calendar: return "moon.stars.fill"
        case .claude: return "sparkles"
        case .cron: return "clock.arrow.circlepath"
        case .launchd: return "gearshape.2.fill"
        }
    }
}

enum Repeat: String {
    case none = "", daily, weekdays, weekly, monthly
    var label: String { self == .none ? "Once" : rawValue.capitalized }
}

/// Minutes, hours and days a timer fires on (one cron line or one launchd calendar interval).
struct TimeSpec: Hashable {
    var minutes: Set<Int>, hours: Set<Int>, doms: Set<Int>, months: Set<Int>, dows: Set<Int>   // dows: 0 = Sunday
    var domAny: Bool, dowAny: Bool

    var perDay: Int { minutes.count * hours.count }
    var everyDay: Bool { domAny && dowAny && months.count == 12 }

    func matches(day: Date) -> Bool {
        let c = cal.dateComponents([.day, .month, .weekday], from: day)
        guard months.contains(c.month ?? 0) else { return false }
        let domOK = doms.contains(c.day ?? 0), dowOK = dows.contains((c.weekday ?? 1) - 1)
        if domAny && dowAny { return true }
        if domAny { return dowOK }
        if dowAny { return domOK }
        return domOK || dowOK
    }

    static func cron(_ expr: String) -> TimeSpec? {
        let f = expr.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard f.count == 5 else { return nil }
        func field(_ s: String, _ lo: Int, _ hi: Int) -> Set<Int>? {
            var out = Set<Int>()
            for part in s.split(separator: ",") {
                var p = String(part), step = 1, stepped = false
                if let slash = p.firstIndex(of: "/") {
                    guard let st = Int(p[p.index(after: slash)...]), st > 0 else { return nil }
                    step = st; stepped = true; p = String(p[..<slash])
                }
                var a = lo, b = hi
                if p == "*" {
                } else if let dash = p.firstIndex(of: "-") {
                    guard let x = Int(p[..<dash]), let y = Int(p[p.index(after: dash)...]) else { return nil }
                    a = x; b = y
                } else {
                    guard let x = Int(p) else { return nil }
                    a = x; b = stepped ? hi : x
                }
                guard a <= b, a >= lo, b <= hi else { return nil }
                var v = a
                while v <= b { out.insert(v); v += step }
            }
            return out.isEmpty ? nil : out
        }
        guard let mi = field(f[0], 0, 59), let h = field(f[1], 0, 23), let dom = field(f[2], 1, 31),
              let mo = field(f[3], 1, 12), var dw = field(f[4], 0, 7) else { return nil }
        if dw.contains(7) { dw.remove(7); dw.insert(0) }
        return TimeSpec(minutes: mi, hours: h, doms: dom, months: mo, dows: dw, domAny: f[2] == "*", dowAny: f[4] == "*")
    }
}

enum Schedule: Hashable {
    case fixed(start: Date, rep: Repeat)   // a calendar entry or a one-time task
    case specs([TimeSpec])                 // cron / launchd calendar timers
    case interval(Int)                     // every N seconds
    case unknown(String)
}

struct Job: Identifiable, Hashable {
    var id: String
    var source: Source
    var title: String
    var detail: String = ""
    var owner: String = ""               // session name, cron job name or launchd label
    var schedule: Schedule
    var duration: TimeInterval
    var estimated: Bool                  // true: the length is a guess (cron, launchd, Claude tasks)
    var uses: Set<String> = []
    var restarts: Set<String> = []
    var place: String = ""
    var enabled: Bool = true
    var closed: String = ""              // "done" / "removed" for finished calendar entries
    var note: String = ""
    var sessionId: String = ""
    var cwd: String = ""
    var raw: String = ""                 // the cron line, plist path or cron expression
    var dbId: Int? = nil
    var lastRun: Date? = nil
    var coveredBy: Int? = nil            // calendar entry that already describes this routine
    var outcomeField: String = ""        // ok / partial / failed / cancelled / moved, as Claude recorded it
    var closedAt: Date? = nil
    var addedAt: Date? = nil
    var retryOf: Int? = nil              // this entry repeats that earlier entry
    var retriedBy: Int? = nil            // that later entry repeats this one
    var retryGuessed: Bool = false       // the link was worked out by Oversight, not recorded by Claude

    /// Too many runs a day to draw or to compare (watchdogs, every-5-minutes jobs).
    var isFrequent: Bool {
        switch schedule {
        case .interval: return true
        case .specs(let s): return s.reduce(0) { $0 + $1.perDay } > 12
        default: return false
        }
    }

    var isRecurring: Bool {
        switch schedule {
        case .fixed(_, let rep): return rep != .none
        case .specs, .interval: return true
        case .unknown: return false
        }
    }

    /// Every run that touches [from, to].
    func occurrences(from: Date, to: Date) -> [DateInterval] {
        guard to > from else { return [] }
        var out: [DateInterval] = []
        func add(_ s: Date) {
            let e = s.addingTimeInterval(max(duration, 60))
            if s < to && e > from { out.append(DateInterval(start: s, end: e)) }
        }
        switch schedule {
        case .fixed(let start, let rep):
            if rep == .none { add(start); break }
            let sc = cal.dateComponents([.hour, .minute, .weekday, .day], from: start)
            var day = cal.startOfDay(for: max(start, from.addingTimeInterval(-duration - 86400)))
            while day <= to {
                let c = cal.dateComponents([.weekday, .day], from: day)
                let ok: Bool
                switch rep {
                case .daily: ok = true
                case .weekdays: ok = (2...6).contains(c.weekday ?? 0)
                case .weekly: ok = c.weekday == sc.weekday
                case .monthly: ok = c.day == sc.day
                case .none: ok = false
                }
                if ok, let s = cal.date(bySettingHour: sc.hour ?? 0, minute: sc.minute ?? 0, second: 0, of: day), s >= start { add(s) }
                day = cal.date(byAdding: .day, value: 1, to: day) ?? to.addingTimeInterval(1)
            }
        case .specs(let specs):
            guard !isFrequent else { break }
            var day = cal.startOfDay(for: from.addingTimeInterval(-duration))
            while day <= to {
                for sp in specs where sp.matches(day: day) {
                    for h in sp.hours.sorted() {
                        for m in sp.minutes.sorted() {
                            if let s = cal.date(bySettingHour: h, minute: m, second: 0, of: day) { add(s) }
                        }
                    }
                }
                day = cal.date(byAdding: .day, value: 1, to: day) ?? to.addingTimeInterval(1)
            }
        case .interval, .unknown:
            break
        }
        return out.sorted { $0.start < $1.start }
    }

    /// The run in progress, or else the next one.
    func nextOccurrence(after now: Date) -> DateInterval? {
        for days in [8.0, 62.0, 400.0] {
            if let hit = occurrences(from: now, to: now.addingTimeInterval(days * 86400)).first { return hit }
            if case .fixed(_, .none) = schedule { return nil }
        }
        return nil
    }

    var scheduleText: String {
        switch schedule {
        case .fixed(let start, let rep):
            let end = start.addingTimeInterval(duration)
            let span = estimated ? Fmt.time(start) : "\(Fmt.time(start))–\(Fmt.time(end))"
            switch rep {
            case .none: return "\(Fmt.dayShort(start)) \(span)"
            case .daily: return "Daily \(span)"
            case .weekdays: return "Mon–Fri \(span)"
            case .weekly: return "\(Fmt.weekday(start)) \(span)"
            case .monthly: return "Monthly on day \(cal.component(.day, from: start)), \(span)"
            }
        case .specs(let specs):
            return specs.map(Fmt.describe).uniqued().joined(separator: "; ")
        case .interval(let s):
            return s % 3600 == 0 ? "Every \(s / 3600) h" : (s >= 60 ? "Every \(s / 60) min" : "Every \(s) s")
        case .unknown(let s):
            return s
        }
    }

    var repeatText: String {
        switch schedule {
        case .fixed(_, let rep): return rep.label
        case .specs(let specs):
            if isFrequent { return "Many times a day" }
            if specs.allSatisfy({ $0.everyDay }) { return specs.reduce(0) { $0 + $1.perDay } > 1 ? "Several times a day" : "Daily" }
            if specs.allSatisfy({ $0.domAny && !$0.dowAny }) { return "Weekly" }
            return "Monthly / yearly"
        case .interval: return "Many times a day"
        case .unknown: return "?"
        }
    }

    var allResources: Set<String> { uses.union(restarts) }
}

enum Fmt {
    static func make(_ f: String) -> DateFormatter {
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = f; return d
    }
    static let db = make("yyyy-MM-dd HH:mm")
    static let hm = make("HH:mm")
    static let dayS = make("EEE d MMM")
    static let dayLong = make("EEEE d MMMM")
    static let wd = make("EEEE")
    static let wdS = make("EEE")
    static func time(_ d: Date) -> String { hm.string(from: d) }
    static func dayShort(_ d: Date) -> String { dayS.string(from: d) }
    static func weekday(_ d: Date) -> String { wd.string(from: d) }

    /// "Today 21:45–06:15", "Tue 15 Dec 02:10–03:50"
    static func window(_ w: DateInterval, estimated: Bool = false, now: Date = Date()) -> String {
        let day: String
        if cal.isDate(w.start, inSameDayAs: now) { day = "Today" }
        else if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(w.start, inSameDayAs: t) { day = "Tomorrow" }
        else { day = dayShort(w.start) }
        return estimated ? "\(day) \(time(w.start))" : "\(day) \(time(w.start))–\(time(w.end))"
    }

    static func describe(_ s: TimeSpec) -> String {
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        var times: [String] = []
        if s.perDay <= 6 {
            for h in s.hours.sorted() { for m in s.minutes.sorted() { times.append(String(format: "%02d:%02d", h, m)) } }
        } else if s.hours.count == 24 && s.minutes.count == 1 {
            times = [String(format: "hourly at :%02d", s.minutes.first!)]
        } else if s.minutes.count > 1 && s.hours.count == 24 {
            times = ["every \(60 / max(s.minutes.count, 1)) min"]
        } else {
            times = ["\(s.perDay)× a day"]
        }
        let t = times.joined(separator: ", ")
        var days = "Daily"
        if !s.dowAny && s.domAny { days = s.dows.sorted().map { names[$0] }.joined(separator: ", ") }
        else if !s.domAny && s.dowAny { days = "Day " + s.doms.sorted().map(String.init).joined(separator: ", ") }
        else if !s.domAny && !s.dowAny { days = "Day \(s.doms.sorted().map(String.init).joined(separator: ",")) or \(s.dows.sorted().map { names[$0] }.joined(separator: ","))" }
        if s.months.count < 12 {
            let mn = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
            days += " in " + s.months.sorted().map { mn[$0 - 1] }.joined(separator: ", ")
        }
        return "\(days) \(t)"
    }

    static func duration(_ t: TimeInterval) -> String {
        let m = Int(t / 60)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}

// MARK: - Overlaps

struct Overlap: Identifiable, Hashable {
    enum Level: Int { case conflict = 0, overlap = 1, sameTime = 2 }
    var id: String
    var level: Level
    var jobIds: [String]
    var when: DateInterval
    var headline: String
    var reason: String
    var recurring: Bool
}

enum OverlapFinder {
    /// Names many jobs may use at once (machines.json "shared"), such as a model server that answers many callers.
    static var shared: Set<String> { MachineConfig.current.shared }
    /// Using this name means using these machines (machines.json "runs_on"): a model server on one machine, an app
    /// whose host runs on one Mac and whose model runs on another.
    static var on: [String: [String]] { MachineConfig.current.runsOn }

    static func machines(_ names: Set<String>) -> Set<String> { names.union(names.flatMap { on[$0] ?? [] }) }

    /// Same rule as `night-schedule check`: a name both use (except shared ones), or one job restarts a machine the other uses.
    static func conflictReason(_ a: Job, _ b: Job) -> String? {
        var why: [String] = (a.allResources.intersection(b.allResources).subtracting(shared)).sorted().map { "both use \($0)" }
        why += a.restarts.intersection(machines(b.allResources)).sorted().map { "\(a.title) restarts \($0)" }
        why += b.restarts.intersection(machines(a.allResources)).sorted().map { "\(b.title) restarts \($0)" }
        return why.isEmpty ? nil : why.uniqued().joined(separator: ", ")
    }

    static func find(_ jobs: [Job], now: Date, days: Double = 7) -> [Overlap] {
        let end = now.addingTimeInterval(days * 86400)
        var out: [Overlap] = []

        // 1. Registered calendar entries against each other: real time windows, same machine only.
        let planned = jobs.filter { $0.source == .calendar && $0.closed.isEmpty }
        let occ = Dictionary(uniqueKeysWithValues: planned.map { ($0.id, $0.occurrences(from: now, to: end)) })
        for i in 0..<planned.count {
            for j in (i + 1)..<max(planned.count, i + 1) {
                let a = planned[i], b = planned[j]
                var hit: DateInterval?
                search: for x in occ[a.id] ?? [] {
                    for y in occ[b.id] ?? [] where x.start < y.end && y.start < x.end {
                        hit = DateInterval(start: max(x.start, y.start), end: min(x.end, y.end)); break search
                    }
                }
                guard let w = hit else { continue }
                // Two jobs overlap only when they are on the same machine (or resource) at the same time. Jobs on
                // different machines do not overlap. A job that uses two machines overlaps on each of them.
                let common = machines(a.allResources).intersection(machines(b.allResources))
                let reason = conflictReason(a, b)
                if reason == nil && common.isEmpty { continue }
                let where_ = (common.subtracting(shared).isEmpty ? common : common.subtracting(shared)).sorted().joined(separator: ", ")
                out.append(Overlap(id: "\(a.id)|\(b.id)", level: reason == nil ? .overlap : .conflict, jobIds: [a.id, b.id], when: w,
                                   headline: "\(a.title)  ↔  \(b.title)",
                                   reason: reason ?? "both run on \(where_) at the same time; no conflict by the calendar's rule",
                                   recurring: a.isRecurring && b.isRecurring))
            }
        }

        // 2. Routines (cron, launchd, Claude tasks) that start within 5 minutes of each other.
        let routines = jobs.filter { $0.source != .calendar && $0.enabled && !$0.isFrequent && $0.coveredBy == nil }
        var starts: [(Date, Job)] = []
        for r in routines { for o in r.occurrences(from: now, to: end) where o.start >= now { starts.append((o.start, r)) } }
        starts.sort { $0.0 < $1.0 }
        var seen = Set<String>()
        var k = 0
        while k < starts.count {
            var group = [starts[k]]
            var n = k + 1
            while n < starts.count, starts[n].0.timeIntervalSince(starts[k].0) < 300 { group.append(starts[n]); n += 1 }
            k = n
            let ids = group.map { $0.1.id }.uniqued()
            guard ids.count > 1 else { continue }
            let key = ids.sorted().joined(separator: "|")
            guard seen.insert(key).inserted else { continue }
            let names = group.map { $0.1.title }.uniqued()
            out.append(Overlap(id: "same:" + key, level: .sameTime, jobIds: ids,
                               when: DateInterval(start: group[0].0, end: group.last!.0.addingTimeInterval(300)),
                               headline: names.joined(separator: "  ·  "),
                               reason: "\(ids.count) routines start within 5 minutes",
                               recurring: group.allSatisfy { $0.1.isRecurring }))
        }
        return out.sorted { ($0.level.rawValue, $0.when.start) < ($1.level.rawValue, $1.when.start) }
    }
}
