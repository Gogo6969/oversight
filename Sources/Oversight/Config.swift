import Foundation

/// Where Oversight reads from. Every path can be moved with an environment variable, so the app can run on demo
/// data (scripts/demo.sh) or on a copy of your files without touching the real ones.
enum Paths {
    static let env = ProcessInfo.processInfo.environment

    private static func value(_ key: String) -> String? {
        guard let v = env[key]?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        return (v as NSString).expandingTildeInPath
    }

    /// The home folder whose ~/.claude and ~/Library Oversight reads. OVERSIGHT_HOME points it somewhere else.
    static let home = value("OVERSIGHT_HOME") ?? FileManager.default.homeDirectoryForCurrentUser.path
    /// The calendar of `night-schedule`. NIGHT_SCHEDULE_DB moves it (night-schedule itself reads the same variable).
    static let calendarDB = value("NIGHT_SCHEDULE_DB") ?? home + "/.claude/night-schedule/schedule.db"
    /// Oversight's own store of results: the only thing it writes.
    static let resultsDB = value("OVERSIGHT_RESULTS_DB") ?? home + "/.claude/oversight/results.db"
    /// Names of the machines (see MachineConfig).
    static let machinesFile = value("OVERSIGHT_MACHINES") ?? home + "/.claude/oversight/machines.json"
    /// A file read instead of `crontab -l`.
    static let crontabFile = value("OVERSIGHT_CRONTAB")
    /// The run log of cron and launchd jobs, instead of the database named in the track-run.sh their lines call.
    static let runLogDB = value("OVERSIGHT_RUN_LOG")

    /// A path written in a shell script: ~ and $HOME are the home folder.
    static func expand(_ p: String) -> String {
        var s = p
        for v in ["${HOME}", "$HOME"] where s.hasPrefix(v) { s = home + s.dropFirst(v.count) }
        if s.hasPrefix("~/") { s = home + s.dropFirst(1) }
        return s
    }
}

/// The machines of this setup, read from ~/.claude/oversight/machines.json (read once, at start). Without the file
/// Oversight knows one machine: this Mac. Example (also in docs/machines.example.json):
///
///     { "this_mac": "mini",
///       "machines": [ {"id": "studio", "title": "Mac Studio", "hint": "LLM server"},
///                     {"id": "nas", "title": "NAS"},
///                     {"id": "mini", "title": "Mac mini", "hint": "cron, launchd, Claude tasks"} ],
///       "runs_on": { "llm": ["studio"], "studio-models": ["studio"], "chat-app": ["mini", "studio"] },
///       "shared": ["llm"],
///       "model_resources": ["studio-models"] }
///
/// this_mac: the name of the Mac Oversight runs on; every cron, launchd and Claude scheduled task runs there.
/// machines: the machines that always get a column in the day view, in this order (this_mac comes last).
/// runs_on: a name a calendar job may give in --uses that means "these machines" (a model server, an app on two Macs).
/// shared: names many jobs may use at the same time without a conflict (a model server that answers many callers).
/// model_resources: names that mean "stops or loads models": a job that uses one counts as a model test.
/// engine_words, not_a_test: extra words for recognising tests of LLMs and inference engines in a text.
struct MachineConfig {
    struct Machine { var id: String; var title: String; var hint: String }

    var thisMac = "this-mac"
    var machines: [Machine] = []
    var runsOn: [String: [String]] = [:]
    var shared: Set<String> = []
    var modelResources: Set<String> = []
    var engineWords: [String] = []
    var notATest: [String] = []
    var problem: String?

    static let current = load(Paths.machinesFile)

    static func load(_ path: String) -> MachineConfig {
        var c = MachineConfig()
        guard let data = FileManager.default.contents(atPath: path) else { c.finish(); return c }
        guard let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            c.problem = "\(path) is not valid JSON: Oversight uses one machine (this Mac) until it is fixed"
            c.finish()
            return c
        }
        func names(_ v: Any?) -> [String] {
            ((v as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        }
        if let t = (d["this_mac"] as? String)?.trimmingCharacters(in: .whitespaces).lowercased(), !t.isEmpty { c.thisMac = t }
        for m in (d["machines"] as? [Any]) ?? [] {
            if let id = (m as? String)?.lowercased() {
                c.machines.append(Machine(id: id, title: id, hint: ""))
            } else if let o = m as? [String: Any], let id = (o["id"] as? String)?.lowercased(), !id.isEmpty {
                c.machines.append(Machine(id: id, title: o["title"] as? String ?? id, hint: o["hint"] as? String ?? ""))
            }
        }
        for (k, v) in (d["runs_on"] as? [String: Any]) ?? [:] { c.runsOn[k.lowercased()] = names(v) }
        c.shared = Set(names(d["shared"]))
        c.modelResources = Set(names(d["model_resources"]))
        c.engineWords = names(d["engine_words"])
        c.notATest = names(d["not_a_test"])
        c.finish()
        return c
    }

    /// This Mac is always a machine, and always the last column.
    private mutating func finish() {
        var seen = Set<String>()
        machines = machines.filter { seen.insert($0.id).inserted }
        if let i = machines.firstIndex(where: { $0.id == thisMac }) {
            machines.append(machines.remove(at: i))
        } else {
            machines.append(Machine(id: thisMac, title: thisMac == "this-mac" ? "This Mac" : thisMac, hint: "cron, launchd, Claude tasks"))
        }
    }

    var ids: [String] { machines.map(\.id) }

    func title(_ key: String) -> String {
        if key == "other" { return "No machine named" }
        return machines.first { $0.id == key }?.title ?? key
    }

    func hint(_ key: String) -> String { machines.first { $0.id == key }?.hint ?? "" }

    /// One sentence on which names mean which machines, for the API's texts.
    var runsOnText: String {
        let parts = runsOn.keys.sorted().map { "\($0) is on \(runsOn[$0]!.joined(separator: " and "))" }
        return parts.isEmpty ? "" : parts.joined(separator: "; ")
    }

    /// A regular expression that matches any of the words, or nil when there are none.
    static func pattern(_ words: [String]) -> String? {
        words.isEmpty ? nil : words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
    }
}
