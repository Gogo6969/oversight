import SwiftUI

// One day as a calendar: one column per machine, 48 half-hour slots each, every slot open or taken.
// Machines are independent: a slot that is taken on one machine is still open on another.

/// One block in the day calendar: one run of a task, snapped to the half-hour slots it touches.
struct DayEvent: Identifiable {
    let id: String
    let job: Job
    let outcome: Outcome
    let real: DateInterval     // the real times of this run
    let first: Int             // first slot it touches (0..<48)
    let last: Int              // last slot it touches, inclusive
    let counts: Bool           // false: cancelled or moved, so it does not take the slot
    var col = 0                // column among the tasks at the same time
    var cols = 1
    var span = 1               // columns it may fill (free ones to its right)
}

/// Tasks that did not fit side by side in one slot.
struct MoreBlock: Identifiable {
    let slot: Int
    let events: [DayEvent]
    let col: Int
    let cols: Int
    var id: Int { slot }
}

/// A run of slots with nothing in them.
struct OpenRange: Identifiable {
    let first: Int
    let last: Int
    var id: Int { first }
}

/// Which machines a task runs on.
enum Machines {
    /// This Mac: every cron, launchd and Claude scheduled task runs here (machines.json "this_mac").
    static var this: String { MachineConfig.current.thisMac }
    /// The machines that always get a column (machines.json "machines"), this Mac last.
    static var known: [String] { MachineConfig.current.ids }

    /// The machines behind a name a calendar job gives in --uses / --restarts (machines.json "runs_on").
    static func machines(of name: String) -> [String] {
        if known.contains(name) { return [name] }
        if let m = OverlapFinder.on[name] { return m.filter { known.contains($0) } }
        if name.hasPrefix(this) { return [this] }        // mini-sound, mini-backup: something on this Mac
        return []
    }

    /// The columns a task belongs in. A job on two machines is in both. A calendar job that names no known
    /// machine gets a column for each name it does give (a browser profile, a cloud service), or "other" when it gives none.
    static func columns(of j: Job) -> [String] {
        if j.source != .calendar { return [this] }
        let names = j.allResources
        let m = Set(names.flatMap(machines(of:)))
        if !m.isEmpty { return m.sorted() }
        return names.isEmpty ? ["other"] : names.sorted()
    }

    /// True when the task is on that machine, or names that resource.
    static func uses(_ j: Job, _ key: String) -> Bool {
        columns(of: j).contains(key) || (j.source == .calendar && OverlapFinder.machines(j.allResources).contains(key))
    }

    /// The columns of one day: the known machines, then other names used that day, this Mac last.
    static func dayKeys(jobs: [Job], start: Date, hidden: Set<Source>) -> [String] {
        var extras = Set<String>()
        let end = start.addingTimeInterval(86400)
        if !hidden.contains(.calendar) {
            for j in jobs where j.source == .calendar {
                let keys = columns(of: j).filter { !known.contains($0) }
                if !keys.isEmpty, !j.occurrences(from: start, to: end).isEmpty { extras.formUnion(keys) }
            }
        }
        return known.filter { $0 != this } + extras.sorted() + [this]
    }

    static func title(_ key: String) -> String { MachineConfig.current.title(key) }
    static func hint(_ key: String) -> String { MachineConfig.current.hint(key) }
}

struct DayPlan {
    static let slotCount = 48
    static let slotLength: TimeInterval = 1800

    let start: Date
    var events: [DayEvent] = []
    var more: [MoreBlock] = []
    var taken = [Bool](repeating: false, count: DayPlan.slotCount)
    var open: [OpenRange] = []
    var firstFuture = 0        // first slot that is not over yet (48: the whole day is over)
    var background = 0         // watchers that run many times a day: not drawn, not counted

    var end: Date { start.addingTimeInterval(Double(DayPlan.slotCount) * DayPlan.slotLength) }
    func time(_ slot: Int) -> Date { start.addingTimeInterval(Double(slot) * DayPlan.slotLength) }
    var openSlots: Int { open.reduce(0) { $0 + $1.last - $1.first + 1 } }

    /// Machines and resources the calendar entries name, most used first (shared names, which many may use at once, are left out).
    static func resources(_ jobs: [Job]) -> [String] {
        var n: [String: Int] = [:]
        for j in jobs where j.source == .calendar {
            for r in OverlapFinder.machines(j.allResources).subtracting(OverlapFinder.shared) { n[r, default: 0] += 1 }
        }
        return n.keys.sorted { (n[$1] ?? 0, $0) < (n[$0] ?? 0, $1) }
    }

    /// only: the tasks that belong here (one machine's column); nil = every task.
    static func make(jobs: [Job], start: Date, now: Date, hidden: Set<Source>, maxCols: Int, only: ((Job) -> Bool)? = nil) -> DayPlan {
        var plan = DayPlan(start: start)
        let end = plan.end
        let lastSlot = slotCount - 1
        var all: [DayEvent] = []

        for j in jobs {
            if hidden.contains(j.source) || j.coveredBy != nil { continue }
            if let only, !only(j) { continue }
            if j.isFrequent { if j.enabled && j.closed.isEmpty { plan.background += 1 }; continue }
            if !j.enabled && j.closed.isEmpty { continue }          // paused
            let outcome = j.outcome(now: now)
            let counts = outcome != .cancelled && outcome != .moved
            for o in j.occurrences(from: start, to: end) {
                // a closed repeating entry has no runs after it was closed
                if !j.closed.isEmpty && j.isRecurring && o.start > (j.closedAt ?? now) { continue }
                let s = o.start.timeIntervalSince(start) / slotLength
                if j.estimated && s < 0 { continue }                 // started on the day before; length unknown
                let first = max(0, Int(s.rounded(.down)))
                guard first <= lastSlot else { continue }
                var last = first
                if !j.estimated {
                    let e = o.end.timeIntervalSince(start) / slotLength
                    last = min(lastSlot, max(first, Int(e.rounded(.up)) - 1))
                }
                all.append(DayEvent(id: "\(j.id)@\(Int(o.start.timeIntervalSince1970))", job: j, outcome: outcome,
                                    real: o, first: first, last: last, counts: counts))
            }
        }

        // Side-by-side columns, like a calendar: calendar entries first, then longer tasks
        // (cancelled and moved ones last, so they are the first to go behind "+N more").
        func rank(_ e: DayEvent) -> Int { (e.counts ? 0 : 2) + (e.job.source == .calendar ? 0 : 1) }
        all.sort {
            ($0.first, rank($0), $1.last - $1.first, $0.real.start, $0.job.title) < ($1.first, rank($1), $0.last - $0.first, $1.real.start, $1.job.title)
        }
        var colEnd: [Int] = []
        var clusterStart = 0, clusterEnd = -1
        for i in all.indices {
            if all[i].first > clusterEnd {
                for k in clusterStart..<i { all[k].cols = colEnd.count }
                clusterStart = i; colEnd = []
            }
            if let c = colEnd.firstIndex(where: { $0 < all[i].first }) { all[i].col = c; colEnd[c] = all[i].last }
            else { all[i].col = colEnd.count; colEnd.append(all[i].last) }
            clusterEnd = max(clusterEnd, all[i].last)
        }
        for k in clusterStart..<all.count { all[k].cols = colEnd.count }

        // More tasks at once than fit: the rest goes behind a "+N more" block in the last column.
        var overflow: [Int: [DayEvent]] = [:]
        var shown: [DayEvent] = []
        for var e in all {
            if e.cols > maxCols {
                if e.col >= maxCols - 1 { for s in e.first...e.last { overflow[s, default: []].append(e) }; continue }
                e.cols = maxCols
            }
            shown.append(e)
        }
        // In that last column a task is drawn itself wherever it is alone; only where several meet they become "+N more".
        var crowded = Set<Int>()
        for (slot, list) in overflow where list.count > 1 {
            crowded.insert(slot)
            plan.more.append(MoreBlock(slot: slot, events: list, col: maxCols - 1, cols: maxCols))
        }
        var placed = Set<String>()
        for list in overflow.values {
            for e in list where placed.insert(e.id).inserted {
                var s = e.first
                while s <= e.last {
                    if crowded.contains(s) { s += 1; continue }
                    var k = s
                    while k + 1 <= e.last, !crowded.contains(k + 1) { k += 1 }
                    shown.append(DayEvent(id: "\(e.id)#\(s)", job: e.job, outcome: e.outcome, real: e.real, first: s, last: k,
                                          counts: e.counts, col: maxCols - 1, cols: maxCols))
                    s = k + 1
                }
            }
        }
        shown.sort { ($0.first, $0.col, $0.id) < ($1.first, $1.col, $1.id) }
        // Let a block use free columns to its right.
        for i in shown.indices {
            let e = shown[i]
            var limit = e.cols
            for o in shown where o.col > e.col && o.first <= e.last && e.first <= o.last { limit = min(limit, o.col) }
            for m in plan.more where m.col > e.col && m.slot >= e.first && m.slot <= e.last { limit = min(limit, m.col) }
            shown[i].span = max(1, limit - e.col)
        }
        plan.events = shown
        plan.more.sort { $0.slot < $1.slot }

        for e in all where e.counts { for s in e.first...e.last { plan.taken[s] = true } }
        plan.firstFuture = min(slotCount, max(0, Int((now.timeIntervalSince(start) / slotLength).rounded(.down))))
        var i = plan.firstFuture
        while i < slotCount {
            if plan.taken[i] { i += 1; continue }
            var k = i
            while k + 1 < slotCount, !plan.taken[k + 1] { k += 1 }
            plan.open.append(OpenRange(first: i, last: k))
            i = k + 1
        }
        return plan
    }
}

/// One machine's day.
struct MachineColumn: Identifiable {
    let key: String
    let width: CGFloat
    let plan: DayPlan
    var id: String { key }
}

// MARK: - Calendar

struct DayCalendar: View {
    @EnvironmentObject var store: Store
    let start: Date
    let hidden: Set<Source>
    let flags: [String: Overlap.Level]
    @Binding var selection: String?
    let trailing: AnyView      // shown at the right of the legend line (the source switches)

    private let pad: CGFloat = 14
    private let gutter: CGFloat = 54
    private let gap: CGFloat = 8
    private let headH: CGFloat = 52

    var body: some View {
        GeometryReader { geo in
            let cols = columns(width: geo.size.width)
            let rowH = max(20, ((geo.size.height - 30 - headH - 16) / CGFloat(DayPlan.slotCount)).rounded(.down))
            let firstFuture = cols.first?.plan.firstFuture ?? 0
            VStack(spacing: 0) {
                legend(cols).frame(height: 30)
                HStack(alignment: .top, spacing: gap) {
                    Color.clear.frame(width: gutter - gap, height: 1)
                    ForEach(cols) { c in ColumnHeader(col: c).frame(width: c.width, alignment: .leading) }
                    Spacer(minLength: 0)
                }
                .frame(height: headH, alignment: .top).padding(.horizontal, pad)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        ZStack(alignment: .topLeading) {
                            DayGrid(start: start, firstFuture: firstFuture, rowH: rowH, gutter: gutter)
                            HStack(alignment: .top, spacing: gap) {
                                ForEach(cols) { c in
                                    DayColumn(plan: c.plan, rowH: rowH, width: c.width, flags: flags, selection: $selection)
                                }
                            }
                            .offset(x: gutter)
                            nowLine(rowH: rowH)
                            // anchors to scroll to a time
                            VStack(spacing: 0) {
                                ForEach(0..<DayPlan.slotCount, id: \.self) { Color.clear.frame(width: 1, height: rowH).id($0) }
                            }
                            .allowsHitTesting(false)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .frame(height: rowH * CGFloat(DayPlan.slotCount), alignment: .topLeading)
                        .padding(.horizontal, pad).padding(.top, 6).padding(.bottom, 8)
                    }
                    .onAppear { jump(proxy, firstFuture) }
                    .onChange(of: start) { _, _ in jump(proxy, firstFuture) }
                }
            }
        }
    }

    /// Today: an hour before now at the top. Any other day: its start.
    private func jump(_ proxy: ScrollViewProxy, _ firstFuture: Int) {
        let target = firstFuture < DayPlan.slotCount ? max(0, firstFuture - 2) : 0
        DispatchQueue.main.async { proxy.scrollTo(target, anchor: .top) }
    }

    /// This Mac's column is twice as wide: it holds the many small routines. A machine with several tasks at
    /// the same time that day gets more room too.
    private func columns(width: CGFloat) -> [MachineColumn] {
        let keys = Machines.dayKeys(jobs: store.jobs, start: start, hidden: hidden)
        let shares = keys.map { key -> CGFloat in
            if key == Machines.this { return 2 }
            let p = DayPlan.make(jobs: store.jobs, start: start, now: store.now, hidden: hidden, maxCols: 99,
                                 only: { Machines.columns(of: $0).contains(key) })
            let atOnce = p.events.map(\.cols).max() ?? 1
            return atOnce >= 3 ? 2 : (atOnce == 2 ? 1.5 : 1)
        }
        let avail = width - pad * 2 - gutter - gap * CGFloat(keys.count - 1)
        let unit = max(70, avail / shares.reduce(0, +))
        return zip(keys, shares).map { key, share in
            let w = unit * share
            let plan = DayPlan.make(jobs: store.jobs, start: start, now: store.now, hidden: hidden,
                                    maxCols: max(2, Int((w - DayColumn.inset) / 105)), only: { Machines.columns(of: $0).contains(key) })
            return MachineColumn(key: key, width: w, plan: plan)
        }
    }

    @ViewBuilder private func nowLine(rowH: CGFloat) -> some View {
        let t = store.now.timeIntervalSince(start)
        if t >= 0 && t < Double(DayPlan.slotCount) * DayPlan.slotLength {
            let y = CGFloat(t / DayPlan.slotLength) * rowH
            Rectangle().fill(Color.red).frame(height: 1.5).frame(maxWidth: .infinity).padding(.leading, gutter - 10)
                .offset(y: y - 0.75).allowsHitTesting(false)
            Circle().fill(Color.red).frame(width: 7, height: 7).offset(x: gutter - 12, y: y - 3.5).allowsHitTesting(false)
        }
    }

    private func legend(_ cols: [MachineColumn]) -> some View {
        let background = cols.first { $0.key == Machines.this }?.plan.background ?? 0
        var notes = ["Each machine has its own open slots; a task on two machines takes both"]
        if background > 0 { notes.append("\(background) background watchers that run many times a day are not counted") }
        if !hidden.isEmpty { notes.append("switched-off sources are not counted") }
        let note = notes.joined(separator: " · ")
        return HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(Color.green).frame(width: 10, height: 10)
            Text("open").font(.system(size: 11)).fixedSize()
            RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.6)).frame(width: 10, height: 10).padding(.leading, 6)
            Text("taken").font(.system(size: 11)).fixedSize()
            Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 10).help(note)
            Spacer(minLength: 4)
            trailing.fixedSize().layoutPriority(2)
        }
        .padding(.horizontal, pad)
    }
}

/// Name of the machine, how much of it is open, and the whole day as a strip.
struct ColumnHeader: View {
    let col: MachineColumn

    var body: some View {
        let p = col.plan
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Machines.title(col.key)).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                Text(Machines.hint(col.key)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(openText).font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(p.openSlots > 0 ? Color.green : Color.secondary).lineLimit(1).help(openText)
            Canvas { ctx, size in
                let w = size.width / CGFloat(DayPlan.slotCount)
                for i in 0..<DayPlan.slotCount {
                    let past = i < p.firstFuture
                    let c: Color = p.taken[i] ? .primary.opacity(past ? 0.28 : 0.65) : (past ? .primary.opacity(0.08) : .green)
                    ctx.fill(Path(CGRect(x: CGFloat(i) * w, y: 0, width: max(w - 0.5, 0.5), height: size.height)), with: .color(c))
                }
            }
            .frame(height: 5)
            .help("The whole day, half hour by half hour: green open, dark taken, pale over")
        }
        .padding(.top, 4)
    }

    private var openText: String {
        let p = col.plan
        if p.firstFuture >= DayPlan.slotCount { return "day is over" }
        if p.openSlots == 0 { return "no open slot" }
        func t(_ d: Date, end: Bool) -> String { end && Fmt.time(d) == "00:00" ? "24:00" : Fmt.time(d) }
        if p.open.count <= 2 {
            return "open " + p.open.map { "\(t(p.time($0.first), end: false))–\(t(p.time($0.last + 1), end: true))" }.joined(separator: ", ")
        }
        return "open \(Fmt.duration(Double(p.openSlots) * DayPlan.slotLength)) in \(p.open.count) stretches"
    }
}

/// The time scale and the row lines behind all columns.
struct DayGrid: View {
    let start: Date
    let firstFuture: Int
    let rowH: CGFloat
    let gutter: CGFloat

    var body: some View {
        Canvas { ctx, size in
            for r in 0..<DayPlan.slotCount {
                let c = cal.dateComponents([.hour, .minute], from: start.addingTimeInterval(Double(r) * DayPlan.slotLength))
                let h = c.hour ?? 0, onHour = (c.minute ?? 0) == 0
                let top = CGFloat(r) * rowH
                if h >= 22 || h < 6 {
                    ctx.fill(Path(CGRect(x: 0, y: top, width: gutter - 6, height: rowH)), with: .color(.indigo.opacity(0.12)))
                }
                if r < firstFuture {
                    ctx.fill(Path(CGRect(x: gutter, y: top, width: size.width - gutter, height: rowH)), with: .color(.primary.opacity(0.04)))
                }
                var line = Path()
                line.move(to: CGPoint(x: onHour ? 0 : gutter, y: top)); line.addLine(to: CGPoint(x: size.width, y: top))
                ctx.stroke(line, with: .color(.primary.opacity(onHour ? 0.18 : 0.07)), lineWidth: 1)
                let label = Text(String(format: onHour ? "%02d:00" : "%02d:30", h))
                    .font(.system(size: onHour ? 11 : 10, weight: onHour ? .semibold : .regular).monospacedDigit())
                    .foregroundColor(onHour ? .primary : .secondary)
                ctx.draw(label, at: CGPoint(x: 4, y: top + rowH / 2), anchor: .leading)
            }
            var bottom = Path()
            bottom.move(to: CGPoint(x: 0, y: size.height - 0.5)); bottom.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
            ctx.stroke(bottom, with: .color(.primary.opacity(0.18)), lineWidth: 1)
        }
    }
}

/// One machine: 48 half-hour rows.
struct DayColumn: View {
    static let inset: CGFloat = 7      // room for the open/taken bar at the left

    let plan: DayPlan
    let rowH: CGFloat
    let width: CGFloat
    let flags: [String: Overlap.Level]
    @Binding var selection: String?
    @State private var moreOpen: Int?

    var body: some View {
        let area = width - DayColumn.inset
        let x0 = DayColumn.inset
        let drawn = drawnSlots
        ZStack(alignment: .topLeading) {
            stateBars
            ForEach(plan.open) { r in
                RoundedRectangle(cornerRadius: 4).fill(Color.green.opacity(0.09))
                    .frame(width: area - 2, height: CGFloat(r.last - r.first + 1) * rowH - 2)
                    .offset(x: x0 + 1, y: y(r.first) + 1)
                    .allowsHitTesting(false)
                // the label goes into the first row of the stretch that no (cancelled) block covers
                if let row = (r.first...r.last).first(where: { !drawn.contains($0) }) {
                    ViewThatFits(in: .horizontal) {
                        openLabel(openText(r, long: true))
                        openLabel(openText(r, long: false))
                        openLabel("Open")
                    }
                    .padding(.horizontal, 7)
                    .frame(width: area - 2, height: rowH, alignment: .leading)
                    .offset(x: x0 + 1, y: y(row))
                    .allowsHitTesting(false)
                }
            }
            ForEach(plan.events) { e in
                let w = area / CGFloat(e.cols)
                EventBlock(ev: e, rows: e.last - e.first + 1, selected: selection == e.job.id, flag: flags[e.job.id])
                    .frame(width: w * CGFloat(e.span) - 2, height: CGFloat(e.last - e.first + 1) * rowH - 2)
                    .offset(x: x0 + CGFloat(e.col) * w + 1, y: y(e.first) + 1)
                    .onTapGesture(count: 2) { selection = e.job.id; ClaudeLink.open(e.job) }
                    .simultaneousGesture(TapGesture().onEnded { selection = e.job.id })
                    .contextMenu {
                        Button("Open in Claude") { ClaudeLink.open(e.job) }
                        Button("Start a new Claude session about it") { ClaudeLink.open(e.job, forceNew: true) }
                    }
            }
            ForEach(plan.more) { m in
                let w = area / CGFloat(m.cols)
                Button { moreOpen = m.slot } label: {
                    Text("+\(m.events.count) more").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.13)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(width: w - 2, height: rowH - 2)
                .offset(x: x0 + CGFloat(m.col) * w + 1, y: y(m.slot) + 1)
                .help(m.events.map { "\(Fmt.time($0.real.start)) \($0.job.title)" }.joined(separator: "\n"))
                .popover(isPresented: Binding(get: { moreOpen == m.slot }, set: { if !$0 { moreOpen = nil } }), arrowEdge: .trailing) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Also at \(Fmt.time(plan.time(m.slot)))").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(m.events) { e in
                            Button { selection = e.job.id; moreOpen = nil } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(e.job.source.color).frame(width: 8, height: 8)
                                    Text(Fmt.time(e.real.start)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                                    Text(e.job.title).font(.system(size: 12)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12).frame(minWidth: 260, maxWidth: 420, alignment: .leading)
                }
            }
        }
        .frame(width: width, height: rowH * CGFloat(DayPlan.slotCount), alignment: .topLeading)
    }

    private func y(_ slot: Int) -> CGFloat { CGFloat(slot) * rowH }

    private func openLabel(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Color.green).lineLimit(1).fixedSize()
    }

    private func openText(_ r: OpenRange, long: Bool) -> String {
        let a = plan.time(r.first), b = plan.time(r.last + 1)
        let n = r.last - r.first + 1
        let endText = r.last == DayPlan.slotCount - 1 && Fmt.time(b) == "00:00" ? "24:00" : Fmt.time(b)
        return "Open  \(Fmt.time(a))–\(endText)" + (long && n > 1 ? "  ·  \(Fmt.duration(Double(n) * DayPlan.slotLength))" : "")
    }

    /// Slots that have a block drawn in them.
    private var drawnSlots: Set<Int> {
        var out = Set<Int>()
        for e in plan.events { out.formUnion(e.first...e.last) }
        for m in plan.more { out.insert(m.slot) }
        return out
    }

    /// The slot's state on this machine: taken or open.
    private var stateBars: some View {
        Canvas { ctx, size in
            for i in 0..<DayPlan.slotCount {
                let past = i < plan.firstFuture
                let state: Color = plan.taken[i] ? .primary.opacity(past ? 0.25 : 0.6) : (past ? .clear : .green)
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: CGFloat(i) * rowH + 1.5, width: 4, height: rowH - 3), cornerRadius: 2), with: .color(state))
            }
        }
        .allowsHitTesting(false)
    }
}

struct EventBlock: View {
    let ev: DayEvent
    let rows: Int
    let selected: Bool
    let flag: Overlap.Level?

    var body: some View {
        let hollow = !ev.counts      // cancelled or moved
        HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let s = symbol { Image(systemName: s).font(.system(size: 10)).foregroundStyle(symbolColor) }
                    Text(rows == 1 ? "\(Fmt.time(ev.real.start))  \(ev.job.title)" : ev.job.title)
                        .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        .strikethrough(hollow)
                }
                if rows >= 2 {
                    Text(second).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary).lineLimit(rows >= 3 ? 2 : 1)
                }
            }
            .padding(.horizontal, 5).padding(.top, 2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(color.opacity(hollow ? 0.05 : (selected ? 0.38 : 0.24)))
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(selected ? Color.accentColor : (flag == .conflict ? Color.red : (hollow ? color : Color.clear)),
                              style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: hollow && !selected ? [3, 2] : []))
        )
        .contentShape(Rectangle())
        .help(tip)
    }

    private var isCalendar: Bool { ev.job.source == .calendar }
    private var closedLook: Bool { isCalendar && (!ev.job.closed.isEmpty || ev.outcome == .unclosed) }

    private var color: Color {
        if closedLook { return ev.outcome.color }
        if flag == .conflict { return .red }
        return ev.job.source.color
    }

    private var symbol: String? {
        if closedLook || (isCalendar && ev.outcome == .running) { return ev.outcome.symbol }
        if flag != nil { return "exclamationmark.triangle.fill" }
        return nil
    }
    private var symbolColor: Color {
        if closedLook || ev.outcome == .running { return ev.outcome.color }
        return flag == .conflict ? .red : .yellow
    }

    private var times: String {
        ev.job.estimated ? Fmt.time(ev.real.start) : "\(Fmt.time(ev.real.start))–\(Fmt.time(ev.real.end))"
    }

    private var second: String {
        var parts = [times]
        if isCalendar {
            parts.append("#\(ev.job.dbId ?? 0)")
            if ev.outcome != .upcoming { parts.append(ev.outcome.label) }
            if !ev.job.owner.isEmpty { parts.append(ev.job.owner) }
        } else {
            parts.append(ev.job.source.label)
        }
        return parts.joined(separator: " · ")
    }

    private var tip: String {
        var s = "\(ev.job.title)\n\(times) · \(ev.job.source.label)"
        if isCalendar && ev.outcome != .upcoming { s += " · \(ev.outcome.label)" }
        if isCalendar && !ev.job.allResources.isEmpty { s += "\nUses: \(ev.job.allResources.sorted().joined(separator: ", "))" }
        if ev.job.estimated { s += "\nLength not known: shown as taking its half hour" }
        if let f = flag { s += f == .conflict ? "\nConflicts with another task" : "\nOverlaps another task on the same machine" }
        return s + "\nDouble-click to open it in Claude"
    }
}
