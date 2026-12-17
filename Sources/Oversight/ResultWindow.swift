import AppKit
import SwiftUI

// MARK: - numbers as a grid

/// Numbers named like `mxfp4_0334_first32k_s`, `iq3_0334_first32k_s`, `mxfp4_0334_load_s` belong in a table:
/// one row per thing measured (mxfp4_0334, iq3_0334), one column per measure (first32k_s, load_s).
struct NumberGrid {
    var rows: [String] = []
    var columns: [String] = []
    var cells: [String: String] = [:]          // "row\u{1}column" -> value
    var rest: [[String]] = []                  // numbers that fit no grid

    func value(_ row: String, _ column: String) -> String? { cells[row + "\u{1}" + column] }

    static func make(_ numbers: [[String]]) -> NumberGrid? {
        let named = numbers.filter { $0.count == 2 }
        let tokens = named.map { $0[0].split(separator: "_").map(String.init) }
        var prefixCount: [String: Int] = [:], suffixCount: [String: Int] = [:]
        for t in tokens where t.count > 1 {
            for k in 1..<t.count {
                prefixCount[t[..<k].joined(separator: "_"), default: 0] += 1
                suffixCount[t[k...].joined(separator: "_"), default: 0] += 1
            }
        }
        var split: [Int: (String, String)] = [:]
        // 1. the longest start that other numbers share, with an ending that other numbers share
        for (i, t) in tokens.enumerated() where t.count > 1 {
            for k in stride(from: t.count - 1, through: 1, by: -1) {
                let p = t[..<k].joined(separator: "_"), s = t[k...].joined(separator: "_")
                if prefixCount[p, default: 0] >= 2 && suffixCount[s, default: 0] >= 2 { split[i] = (p, s); break }
            }
        }
        let knownRows = Set(split.values.map { $0.0 }), knownColumns = Set(split.values.map { $0.1 })
        // 2. a number that starts like a known row (a measure only that row has); 3. one that ends like a known column
        for (i, t) in tokens.enumerated() where t.count > 1 && split[i] == nil {
            for k in stride(from: t.count - 1, through: 1, by: -1) where knownRows.contains(t[..<k].joined(separator: "_")) {
                split[i] = (t[..<k].joined(separator: "_"), t[k...].joined(separator: "_")); break
            }
            if split[i] != nil { continue }
            for k in 1..<t.count where knownColumns.contains(t[k...].joined(separator: "_")) {
                split[i] = (t[..<k].joined(separator: "_"), t[k...].joined(separator: "_")); break
            }
        }
        var g = NumberGrid()
        for (i, n) in named.enumerated() {
            guard let (r, c) = split[i] else { g.rest.append(n); continue }
            if !g.rows.contains(r) { g.rows.append(r) }
            if !g.columns.contains(c) { g.columns.append(c) }
            g.cells[r + "\u{1}" + c] = n[1]
        }
        return g.rows.count >= 2 && g.columns.count >= 2 && g.cells.count >= 4 ? g : nil
    }

    /// "write_coding_tok_s" -> ("write coding", "tok/s"); "load_s" -> ("load", "s"); "rounds" -> ("rounds", "").
    static func measure(_ name: String) -> (title: String, unit: String) {
        var t = name.split(separator: "_").map(String.init)
        var unit = ""
        if t.count >= 2, t.suffix(2) == ["tok", "s"] { unit = "tok/s"; t.removeLast(2); if t.isEmpty { t = ["speed"] } }
        else if t.count > 1, let u = ["s": "s", "ms": "ms", "min": "min", "h": "h", "gb": "GB", "mb": "MB", "pct": "%", "percent": "%"][t.last!.lowercased()] {
            unit = u; t.removeLast()
        }
        return (t.joined(separator: " "), unit)
    }
}

// MARK: - a report written as Markdown

enum MdBlock {
    case heading(Int, String)
    case lines([String])
    case bullets([(level: Int, mark: String, text: String)])
    case table(header: [String], rows: [[String]])
    case code(String)

    static func cells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.replacingOccurrences(of: "\\|", with: "\u{1}").split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{1}", with: "|") }
    }

    static func parse(_ text: String) -> [MdBlock] {
        let lines = text.components(separatedBy: "\n")
        var out: [MdBlock] = []
        var para: [String] = []
        func flush() { if !para.isEmpty { out.append(.lines(para)); para = [] } }
        func isRule(_ l: String) -> Bool { l.contains("-") && l.allSatisfy { "|:- \t".contains($0) } }
        var i = 0
        while i < lines.count {
            let raw = lines[i], l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("```") {
                flush()
                var body: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { body.append(lines[i]); i += 1 }
                out.append(.code(body.joined(separator: "\n")))
                i += 1
            } else if l.hasPrefix("|"), i + 1 < lines.count, isRule(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                flush()
                let header = cells(l)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") { rows.append(cells(lines[i])); i += 1 }
                out.append(.table(header: header, rows: rows))
            } else if let h = l.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                flush()
                out.append(.heading(l[h].filter { $0 == "#" }.count, String(l[h.upperBound...])))
                i += 1
            } else if let m = raw.range(of: #"^\s*([-*•]|\d+[.)])\s+"#, options: .regularExpression) {
                flush()
                var items: [(level: Int, mark: String, text: String)] = []
                var at = m
                while true {
                    let lead = lines[i][at]
                    let indent = lead.prefix { $0 == " " || $0 == "\t" }.count
                    let mark = lead.trimmingCharacters(in: .whitespaces)
                    items.append((indent / 2, mark.first?.isNumber == true ? mark : "•", String(lines[i][at.upperBound...])))
                    i += 1
                    // a line that goes on under a bullet
                    while i < lines.count, lines[i].hasPrefix("  "), lines[i].range(of: #"^\s*([-*•]|\d+[.)])\s+"#, options: .regularExpression) == nil,
                          !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        items[items.count - 1].text += " " + lines[i].trimmingCharacters(in: .whitespaces); i += 1
                    }
                    guard i < lines.count, let next = lines[i].range(of: #"^\s*([-*•]|\d+[.)])\s+"#, options: .regularExpression) else { break }
                    at = next
                }
                out.append(.bullets(items))
            } else if l.isEmpty {
                flush(); i += 1
            } else {
                para.append(l); i += 1
            }
        }
        flush()
        return out
    }
}

/// Bold, `code` and links inside a line.
private func inline(_ s: String) -> AttributedString {
    (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}

struct TableView: View {
    let header: [String]
    let rows: [[String]]
    var numeric: Set<Int> = []                 // columns set right, in digits of equal width

    var body: some View {
        // as narrow as its content when that fits; else as wide as the window, with long cells wrapping
        ViewThatFits(in: .horizontal) {
            grid.fixedSize(horizontal: true, vertical: false)
            grid
        }
    }

    private var grid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 6) {
            if !header.allSatisfy({ $0.isEmpty }) {          // a table of name and value has no header line
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { i, h in
                        Text(inline(h)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { n, row in
                GridRow {
                    ForEach(0..<header.count, id: \.self) { i in
                        Text(inline(i < row.count ? row[i] : ""))
                            .font(numeric.contains(i) ? .system(size: 13).monospacedDigit() : .system(size: 13))
                            .fontWeight(i == 0 || (header.count == 4 && header[0].isEmpty && i == 2) ? .medium : .regular)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .gridColumnAlignment(numeric.contains(i) ? .trailing : .leading)
                    }
                }
                if n < rows.count - 1 { Divider().opacity(0.35) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
    }
}

struct MarkdownView: View {
    let text: String

    var body: some View {
        let blocks = MdBlock.parse(text)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b {
                case .heading(let level, let t):
                    Text(inline(t)).font(.system(size: level == 1 ? 17 : (level == 2 ? 15 : 13), weight: .semibold))
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                case .lines(let ls):
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(ls.enumerated()), id: \.offset) { _, l in
                            Text(inline(l)).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                case .bullets(let items):
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text(it.mark).font(.system(size: 13)).foregroundStyle(.secondary).frame(minWidth: 10, alignment: .trailing)
                                Text(inline(it.text)).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.leading, CGFloat(it.level) * 16)
                        }
                    }
                case .table(let header, let rows):
                    TableView(header: header, rows: rows)
                case .code(let c):
                    Text(c).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                }
            }
        }
    }
}

// MARK: - the window

/// One result in a window of its own: the facts, the numbers as tables, the report with its tables, the files,
/// and the other results of the same task.
struct ResultWindow: View {
    @EnvironmentObject var store: Store
    @State var resultId: String
    @State private var full: RunResult?
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss

    private static let shownText = 120_000

    var body: some View {
        let listed = store.listed(resultId)
        let r = full?.id == resultId ? full : listed
        ScrollView {
            if let r {
                page(r).padding(24).frame(maxWidth: 1180, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(store.loadedAt == nil ? "Loading…" : "Result \(resultId) is not in the list any more (removed, or older than the run log keeps).")
                    .foregroundStyle(.secondary).padding(40).frame(maxWidth: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        // macOS can bring a result window back at launch without its result: such a window closes itself
        .onAppear { if resultId.isEmpty { dismiss() } }
        .navigationTitle(r.map { "Result" + ($0.number.map { " #\($0)" } ?? "") + " · " + $0.title } ?? "Result")
        .task(id: resultId + "|" + (listed == nil ? "0" : "1") + (store.loadedAt == nil ? "|loading" : "")) {
            guard store.loadedAt != nil else { return }        // the run log is found through the loaded jobs
            let jobs = store.jobs, all = store.calendarAll, now = store.now, id = resultId
            // not in the lists (an old run the search found, or a window macOS brought back): read it from its store
            let loaded = await Task.detached { listed.map { ResultStore.full($0, jobs: jobs) } ?? ResultStore.one(id, calendar: all, jobs: jobs, now: now) }.value
            if let loaded, loaded.id == resultId { full = loaded }
        }
    }

    @ViewBuilder private func page(_ r: RunResult) -> some View {
        let job = store.job(r.task)
        VStack(alignment: .leading, spacing: 18) {
            // what and how it went
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: r.kind.symbol).font(.system(size: 20)).foregroundStyle(r.kind.color)
                    Text(r.title).font(.system(size: 22, weight: .semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Text(r.kind.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(r.kind.color)
                    tag(r.from.label + (r.number.map { " #\($0)" } ?? ""), r.from.color)
                    ForEach(r.kinds, id: \.self) { k in tag(ResultStore.kindTitle(k), .purple) }
                }
                Text(inline(r.summary)).font(.system(size: 14)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button { ClaudeLink.open(r, job: job) } label: { Label("Open in Claude", systemImage: "arrow.up.forward.app.fill") }
                    .buttonStyle(.borderedProminent)
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Self.markdown(r), forType: .string)
                    copied = true
                } label: { Label(copied ? "Copied" : "Copy as Markdown", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .help("Copies the whole result, with its tables, as Markdown")
                if let thread = ClaudeLink.liveSession(r.sessionId)?.title {
                    Text("Thread: “\(thread)”").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }

            section("Facts") {
                // two facts side by side, to keep the block short
                let f = facts(r, job), half = (f.count + 1) / 2
                TableView(header: ["", "", "", ""], rows: (0..<half).map { i in f[i] + (i + half < f.count ? f[i + half] : ["", ""]) })
            }

            if !r.numbers.isEmpty { numbers(r) }
            else if !r.speeds.isEmpty {
                section("Speeds written in the text") { Text(r.speeds.joined(separator: "   ")).font(.system(size: 13).monospacedDigit()).textSelection(.enabled) }
            }

            if !r.details.isEmpty {
                section(r.from == .runLog ? "Last output" : "Report") {
                    let shown = r.details.count > Self.shownText ? String(r.details.prefix(Self.shownText)) : r.details
                    if r.from == .runLog {
                        Text(shown).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    } else {
                        MarkdownView(text: shown)
                    }
                    if r.details.count > Self.shownText {
                        Text("… \(r.details.count - Self.shownText) more characters: Copy as Markdown has all of it.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            } else if r.hasDetails {
                Text("Loading the report…").font(.system(size: 12)).foregroundStyle(.secondary)
            }

            if !r.files.isEmpty {
                section("Files") {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(r.files, id: \.self) { f in
                            if FileManager.default.fileExists(atPath: f) {
                                HStack(spacing: 10) {
                                    Button { NSWorkspace.shared.open(URL(fileURLWithPath: f)) } label: { Label(f, systemImage: "doc.text").font(.system(size: 12)) }
                                        .buttonStyle(.link).help("Open the file")
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f)]) }.controlSize(.mini)
                                }
                            } else {
                                Label(f, systemImage: "doc").font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                    }
                }
            }

            others(r)
        }
    }

    private func section<Content: View>(_ name: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 11)).padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(color.opacity(0.18)))
    }

    private func facts(_ r: RunResult, _ job: Job?) -> [[String]] {
        var rows: [[String]] = []
        rows.append([r.runStart != nil && r.runEnd != nil ? "Ran" : (r.from == .runLog ? "Ended" : "When"), r.whenText(now: store.now)])
        if let s = r.runStart, let e = r.runEnd, e > s { rows.append(["Took", Fmt.duration(e.timeIntervalSince(s))]) }
        if r.from != .runLog { rows.append([r.from == .calendar ? "Closed" : "Saved", "\(Fmt.dayShort(r.saved)) \(Fmt.time(r.saved))"]) }
        if !r.machines.isEmpty { rows.append(["On", r.machines.map(Machines.title).joined(separator: ", ")]) }
        if !r.session.isEmpty { rows.append(["Session", r.session]) }
        if let j = job { rows.append(["Task", (j.dbId.map { "#\($0) · " } ?? "") + j.source.label + " · " + j.scheduleText]) }
        if !r.kinds.isEmpty { rows.append(["Kind", r.kinds.map(ResultStore.kindTitle).joined(separator: ", ") + (r.kindGuessed ? " (recognised from the text)" : "")]) }
        return rows
    }

    // MARK: numbers

    private static func plainRows(_ numbers: [[String]]) -> [[String]] {
        numbers.filter { $0.count == 2 }.map { n in
            let m = NumberGrid.measure(n[0])
            return [m.title, n[1], m.unit]
        }
    }

    @ViewBuilder private func numbers(_ r: RunResult) -> some View {
        section("Numbers") {
            if let g = NumberGrid.make(r.numbers) {
                let cols = g.columns.map(NumberGrid.measure)
                TableView(header: [""] + cols.map { $0.unit.isEmpty ? $0.title : "\($0.title) (\($0.unit))" },
                          rows: g.rows.map { row in [row.replacingOccurrences(of: "_", with: " ")] + g.columns.map { g.value(row, $0) ?? "–" } },
                          numeric: Set(1...g.columns.count))
                if !g.rest.isEmpty {
                    TableView(header: ["Measure", "Value", "Unit"], rows: Self.plainRows(g.rest), numeric: [1]).frame(maxWidth: 520, alignment: .leading)
                }
            } else {
                TableView(header: ["Measure", "Value", "Unit"], rows: Self.plainRows(r.numbers), numeric: [1]).frame(maxWidth: 520, alignment: .leading)
            }
        }
    }

    // MARK: the other results of the same task

    @ViewBuilder private func others(_ r: RunResult) -> some View {
        let same = store.results.filter { $0.id != r.id && (r.task.isEmpty ? ($0.task.isEmpty && $0.title == r.title) : $0.task == r.task) }
        if !same.isEmpty {
            section("Other results of this task (\(same.count))") {
                // the measures this result shares with the others, to compare run by run
                let shared = r.shownNumbers.map { $0[0] }.filter { name in same.contains { $0.numbers.contains { $0.first == name } } }.prefix(4)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(same.prefix(30)) { o in
                        Button { resultId = o.id; copied = false } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: o.kind.symbol).font(.system(size: 12)).foregroundStyle(o.kind.color).frame(width: 16)
                                Text(o.whenText(now: store.now)).font(.system(size: 12).monospacedDigit()).frame(width: 170, alignment: .leading)
                                Text(o.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 8)
                                ForEach(Array(shared), id: \.self) { name in
                                    Text("\(NumberGrid.measure(name).title) \(o.numbers.first { $0.first == name }?.last ?? "–")")
                                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                                }
                                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 6).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().opacity(0.35)
                    }
                    if same.count > 30 { Text("\(same.count - 30) more in the Results view").font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 6) }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }
        }
    }

    // MARK: copy

    static func markdown(_ r: RunResult) -> String {
        var s = "# \(r.title)\n\n**\(r.kind.label)** · \(Fmt.db.string(from: r.when))"
        if !r.machines.isEmpty { s += " · \(r.machines.map(Machines.title).joined(separator: ", "))" }
        if !r.session.isEmpty { s += " · \(r.session)" }
        s += "\n\n\(r.summary)\n"
        if !r.numbers.isEmpty {
            s += "\n## Numbers\n\n"
            func table(_ header: [String], _ rows: [[String]]) -> String {
                "| " + header.joined(separator: " | ") + " |\n|" + header.map { _ in "---" }.joined(separator: "|") + "|\n"
                    + rows.map { "| " + $0.joined(separator: " | ") + " |" }.joined(separator: "\n") + "\n"
            }
            if let g = NumberGrid.make(r.numbers) {
                let cols = g.columns.map(NumberGrid.measure)
                s += table([" "] + cols.map { $0.unit.isEmpty ? $0.title : "\($0.title) (\($0.unit))" },
                           g.rows.map { row in [row.replacingOccurrences(of: "_", with: " ")] + g.columns.map { g.value(row, $0) ?? "–" } })
                if !g.rest.isEmpty { s += "\n" + table(["Measure", "Value", "Unit"], plainRows(g.rest)) }
            } else {
                s += table(["Measure", "Value", "Unit"], plainRows(r.numbers))
            }
        }
        if !r.details.isEmpty { s += "\n## " + (r.from == .runLog ? "Last output\n\n```\n\(r.details)\n```\n" : "Report\n\n\(r.details)\n") }
        if !r.files.isEmpty { s += "\n## Files\n\n" + r.files.map { "- \($0)" }.joined(separator: "\n") + "\n" }
        return s
    }
}
