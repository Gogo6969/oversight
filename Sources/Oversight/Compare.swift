import SwiftUI

/// The numbers of several results side by side: one line per thing measured in one run, one column per measure.
struct Comparison {
    struct Row: Identifiable {
        let id: String
        let thing: String              // "mxfp4_0318", or the result's title when its numbers name no thing
        let whole: Bool                // true: the numbers are about the whole run
        let result: RunResult
        let values: [String: String]   // measure -> value as saved
    }

    var measures: [String] = []        // most used first
    var rows: [Row] = []               // as the results came (newest run first)

    static func make(_ results: [RunResult]) -> Comparison {
        var c = Comparison()
        var count: [String: Int] = [:], order: [String] = []
        for r in results {
            let nums = r.numbers.filter { $0.count == 2 && $0[0] != "exit_code" }
            guard !nums.isEmpty else { continue }
            func add(_ thing: String, whole: Bool, _ pairs: [[String]]) {
                var v: [String: String] = [:]
                for p in pairs where v[p[0]] == nil {
                    v[p[0]] = p[1]
                    count[p[0], default: 0] += 1
                    if !order.contains(p[0]) { order.append(p[0]) }
                }
                c.rows.append(Row(id: r.id + "|" + thing, thing: thing, whole: whole, result: r, values: v))
            }
            if let g = NumberGrid.make(nums) {
                for row in g.rows { add(row, whole: false, g.columns.compactMap { col in g.value(row, col).map { [col, $0] } }) }
                if !g.rest.isEmpty { add(r.title, whole: true, g.rest) }
            } else {
                add(r.title, whole: true, nums)
            }
        }
        c.measures = order.enumerated().sorted { a, b in
            count[a.element]! != count[b.element]! ? count[a.element]! > count[b.element]! : a.offset < b.offset
        }.map { $0.element }
        return c
    }

    /// "34.6" -> 34.6, "41 s" -> 41; nil for text.
    static func number(_ s: String) -> Double? {
        if let x = Double(s) { return x }
        guard let r = s.range(of: #"^-?\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return Double(s[r])
    }

    /// +1: a higher value is better (a speed). -1: a lower one is (a time). 0: Oversight cannot tell.
    static func better(_ measure: String) -> Int {
        switch NumberGrid.measure(measure).unit {
        case "tok/s": return 1
        case "s", "ms", "min", "h": return -1
        default: return 0
        }
    }

    /// The best value of each measure among the rows, where "best" is known.
    func best(in rows: [Row]) -> [String: Double] {
        var out: [String: Double] = [:]
        for m in measures {
            let dir = Self.better(m)
            guard dir != 0 else { continue }
            let vals = rows.compactMap { $0.values[m].flatMap(Self.number) }
            guard vals.count > 1, let b = dir > 0 ? vals.max() : vals.min() else { continue }
            out[m] = b
        }
        return out
    }

    /// Rows grouped by thing measured; inside a group the oldest run first, so each line can be read against the one above.
    func byThing() -> [(key: String, rows: [Row])] {
        var keys: [String] = [], groups: [String: [Row]] = [:]
        for r in rows {
            if groups[r.thing] == nil { keys.append(r.thing) }
            groups[r.thing, default: []].append(r)
        }
        // things measured in more than one run first: they are what can be compared
        let sorted = keys.enumerated().sorted { a, b in
            let x = groups[a.element]!.count, y = groups[b.element]!.count
            return (x > 1) != (y > 1) ? x > 1 : a.offset < b.offset
        }.map { $0.element }
        return sorted.map { k in (k, groups[k]!.sorted { $0.result.when < $1.result.when }) }
    }

    func byRun() -> [(key: String, rows: [Row])] {
        var keys: [String] = [], groups: [String: [Row]] = [:]
        for r in rows {
            if groups[r.result.id] == nil { keys.append(r.result.id) }
            groups[r.result.id, default: []].append(r)
        }
        return keys.map { ($0, groups[$0]!) }
    }
}

/// The Compare view: speed test results across runs.
struct CompareView: View {
    @EnvironmentObject var store: Store
    @Binding var selection: String?
    @AppStorage("compareFilter") private var search = ""                     // only lines whose thing, run title or session hold it
    @AppStorage("compareKind") private var kind = ResultStore.modelTest      // "" = every result with numbers
    @AppStorage("compareGroup") private var group = "thing"                  // thing | run
    @State private var left: Set<String> = []                                // runs taken out of the comparison
    @Environment(\.openWindow) private var openWindow

    /// The results that have numbers to compare, newest first.
    private var candidates: [RunResult] {
        store.results.filter { r in
            (kind.isEmpty || r.kinds.contains(kind)) && r.numbers.contains { $0.count == 2 && $0[0] != "exit_code" }
        }
    }

    var body: some View {
        let runs = candidates
        let c = comparison(runs)
        let groups = group == "run" ? c.byRun() : c.byThing()
        let shown = c.measures.filter { m in c.rows.contains { $0.values[m] != nil } }
        VStack(spacing: 0) {
            header(runs, rows: c.rows.count)
            Divider()
            if c.rows.isEmpty {
                VStack(spacing: 8) {
                    Text(runs.isEmpty ? "No results with numbers yet." : "Nothing to compare with these choices.").font(.system(size: 13, weight: .medium))
                    Text("A session saves numbers with `oversight result add --number name=value` and marks a speed test with `--kind model-test`. Notes in the calendar have no numbers.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)
                }
                .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.horizontal, .vertical]) {
                    table(c, groups, shown).padding(14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                legend
            }
        }
    }

    private func comparison(_ runs: [RunResult]) -> Comparison {
        var c = Comparison.make(runs.filter { !left.contains($0.id) })
        let words = Search.words(search)
        if !words.isEmpty { c.rows = c.rows.filter { row in words.allSatisfy { Search.has("\(row.thing) \(row.result.title) \(row.result.session)", $0) } } }
        return c
    }

    private func header(_ runs: [RunResult], rows: Int) -> some View {
        HStack(spacing: 10) {
            Picker("", selection: $kind) {
                Text("LLM and engine tests").tag(ResultStore.modelTest); Text("All results with numbers").tag("")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker("", selection: $group) { Text("By thing measured").tag("thing"); Text("By run").tag("run") }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("By thing measured: every run of the same build or model under each other, oldest first, with the change from the run above. By run: each run's lines together.")
            Menu {
                Button("All runs") { left = [] }
                Divider()
                ForEach(runs) { r in
                    Button { if left.contains(r.id) { left.remove(r.id) } else { left.insert(r.id) } } label: {
                        Label("\(Fmt.dayShort(r.when))  \(r.title)", systemImage: left.contains(r.id) ? "circle" : "checkmark.circle.fill")
                    }
                }
            } label: {
                Text("Runs: \(runs.filter { !left.contains($0.id) }.count) of \(runs.count)").font(.system(size: 11))
            }
            .menuStyle(.button).fixedSize()
            .help("Which runs take part in the comparison")
            FilterField(text: $search, prompt: "Filter", help: "Only lines whose thing measured, run title or session hold this text (q4, qwen, 0334)")
            Spacer(minLength: 8)
            Text("\(rows) line\(rows == 1 ? "" : "s")").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            Label("best of a column", systemImage: "star.fill").foregroundStyle(.yellow)
            HStack(spacing: 4) { Text("▲ ▼").foregroundStyle(.green); Text("better than the run above") }
            HStack(spacing: 4) { Text("▲ ▼").foregroundStyle(.red); Text("worse") }
            Text("Speeds (tok/s): higher is better. Times (s): lower is better. Other measures are not judged.")
            Spacer()
        }
        .font(.system(size: 10)).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
        .padding(.horizontal, 14).padding(.vertical, 5)
        .background(.bar)
    }

    private func title(_ m: String) -> String {
        let x = NumberGrid.measure(m)
        return x.unit.isEmpty ? x.title : "\(x.title) (\(x.unit))"
    }

    private func thingLabel(_ r: Comparison.Row) -> String { r.whole ? r.thing : r.thing.replacingOccurrences(of: "_", with: " ") }

    private func table(_ c: Comparison, _ groups: [(key: String, rows: [Comparison.Row])], _ measures: [String]) -> some View {
        let best = c.best(in: c.rows)
        let byThing = group != "run"
        return Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 6) {
            GridRow {
                Text(byThing ? "Thing measured" : "Run").gridColumnAlignment(.leading)
                Text(byThing ? "Run" : "Thing measured").gridColumnAlignment(.leading)
                ForEach(measures, id: \.self) { m in Text(title(m)).gridColumnAlignment(.trailing).fixedSize() }
            }
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            Divider()
            ForEach(Array(groups.enumerated()), id: \.offset) { gi, g in
                ForEach(Array(g.rows.enumerated()), id: \.element.id) { i, row in
                    GridRow {
                        if byThing {
                            Text(i == 0 ? thingLabel(row) : "").font(.system(size: 13, weight: .semibold)).frame(maxWidth: 300, alignment: .leading)
                            runLabel(row.result, title: row.whole ? false : true)
                        } else {
                            if i == 0 { runLabel(row.result, title: true) } else { Text("") }
                            Text(row.whole ? "whole run" : thingLabel(row)).font(.system(size: 13, weight: .medium))
                        }
                        ForEach(measures, id: \.self) { m in
                            cell(row, m, above: byThing && i > 0 ? g.rows[..<i].last { $0.values[m] != nil } : nil, best: best[m])
                        }
                    }
                    if i < g.rows.count - 1 { Divider().opacity(0.25) }
                }
                if gi < groups.count - 1 { Divider() }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
    }

    /// The run a line comes from: a click shows the result in the side panel, a double-click opens its large window.
    private func runLabel(_ r: RunResult, title: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Image(systemName: r.kind.symbol).font(.system(size: 10)).foregroundStyle(r.kind.color)
                Text(r.whenText(now: store.now)).font(.system(size: 12).monospacedDigit()).fixedSize()
            }
            if title { Text(r.title).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 260, alignment: .leading) }
        }
        .padding(.horizontal, 4).padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: 4).fill(selection == r.selectionId ? Color.accentColor.opacity(0.25) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { selection = r.selectionId; openWindow(id: "result", value: r.id) }
        .simultaneousGesture(TapGesture().onEnded { selection = r.selectionId })
        .help("\(r.title): click for the result, double-click for its large window")
    }

    @ViewBuilder private func cell(_ row: Comparison.Row, _ m: String, above: Comparison.Row?, best: Double?) -> some View {
        if let text = row.values[m] {
            let x = Comparison.number(text)
            let isBest = x != nil && best == x
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if let x, let old = above?.values[m].flatMap(Comparison.number), old != 0, x != old {
                    let pct = (x - old) / abs(old) * 100, dir = Comparison.better(m)
                    let good = dir == 0 || abs(pct) < 1 ? nil : ((pct > 0) == (dir > 0))
                    Text("\(pct > 0 ? "▲" : "▼") \(abs(pct) < 10 ? String(format: "%.1f", abs(pct)) : String(format: "%.0f", abs(pct)))%")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(good == nil ? Color.secondary : (good! ? Color.green : Color.red))
                        .fixedSize()
                }
                if isBest { Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(.yellow) }
                Text(text).font(.system(size: 13, weight: isBest ? .bold : .regular).monospacedDigit()).textSelection(.enabled).fixedSize()
            }
        } else {
            Text("–").font(.system(size: 13)).foregroundStyle(.tertiary)
        }
    }
}
