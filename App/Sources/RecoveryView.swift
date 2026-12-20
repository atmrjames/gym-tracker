import SwiftUI
import Charts
import SwiftData
import GymCore
import GymStore

// Muscle recovery map (James, 12 Dec): how fresh each muscle is from the last week's sets (GymCore Recovery).

/// Freshness colours: calm green when ready, then yellow through orange to red as a muscle gets more tired.
enum RecoveryColour {
    static func colour(_ freshness: Double) -> Color {
        freshness >= Recovery.readyLevel ? .green.opacity(0.4) : solid(freshness)
    }
    /// The same without the softened green, for bars and text.
    static func solid(_ freshness: Double) -> Color {
        if freshness >= Recovery.readyLevel { return .green }
        return Color(hue: max(0, freshness - 0.2) / 0.7 * 0.16, saturation: 0.8, brightness: 0.95)
    }
}

/// A front or back figure with each muscle drawn in its freshness colour. Shapes live in a 100 x 220 box.
struct BodyMap: View {
    enum Side { case front, back }
    let side: Side
    let freshness: [Muscle: Double]
    var selected: Muscle? = nil
    var onTap: ((Muscle) -> Void)? = nil
    /// Another colouring, such as the strength map's; freshness otherwise.
    var colour: ((Muscle) -> Color)? = nil

    var body: some View {
        ZStack {
            BodyShape(outline: true).fill(.quaternary)
            ForEach(BodyPart.all.indices.filter { BodyPart.all[$0].side == side }, id: \.self) { i in
                let part = BodyPart.all[i]
                let shape = BodyShape(part: part)
                shape.fill(colour?(part.muscle) ?? RecoveryColour.colour(freshness[part.muscle] ?? 1))
                    .overlay(shape.stroke(selected == part.muscle ? AnyShapeStyle(.primary) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                                          lineWidth: selected == part.muscle ? 1.6 : 0.8))
                    .contentShape(shape)
                    .onTapGesture { onTap?(part.muscle) }
            }
        }
        .aspectRatio(100 / 220, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(side == .front ? "Front of the body" : "Back of the body")
    }
}

struct BodyPart {
    enum Form { case poly([(Double, Double)]), ellipse(Double, Double, Double, Double, Double) }
    let muscle: Muscle
    let side: BodyMap.Side
    let form: Form
    var mirrored = true

    init(_ muscle: Muscle, _ side: BodyMap.Side, _ form: Form, mirrored: Bool = true) {
        self.muscle = muscle; self.side = side; self.form = form; self.mirrored = mirrored
    }

    /// The left half of the figure (x under 50), mirrored for the right.
    static let outline: [(Double, Double)] = [(46, 23), (45, 30), (36, 32), (27, 35), (22, 41), (20, 52), (20, 64), (18, 72), (17, 86), (17, 93), (16, 99), (19, 104), (23, 103), (24, 96), (25, 90), (27, 76), (29, 66), (31, 56), (33, 64), (34, 78), (33, 90), (31, 100), (31, 118), (33, 140), (34, 150), (33, 160), (34, 178), (37, 200), (35, 209), (38, 214), (45, 214), (45, 206), (44, 198), (45, 178), (46, 160), (46, 150), (48, 132), (49, 116), (50, 108)]

    static let all: [BodyPart] = [
        .init(.traps, .front, .poly([(45, 29), (40, 33), (46, 33)])),
        .init(.frontDelts, .front, .ellipse(32, 40, 5.5, 6.5, 0)),
        .init(.sideDelts, .front, .ellipse(25.5, 43, 3.2, 6.5, 0)),
        .init(.chest, .front, .poly([(49, 36), (38, 36.5), (34, 43), (36, 52), (43, 55), (49, 54)])),
        .init(.biceps, .front, .ellipse(25, 57, 4.2, 9, 8)),
        .init(.forearms, .front, .poly([(20, 68), (27, 67), (25.5, 88), (19.5, 90), (18.5, 80)])),
        .init(.abs, .front, .poly([(44.5, 59), (55.5, 59), (56.5, 90), (50, 96), (43.5, 90)]), mirrored: false),
        .init(.obliques, .front, .poly([(42.5, 58), (36, 57), (35, 72), (36.5, 86), (42.5, 92)])),
        .init(.hipFlexors, .front, .poly([(37, 94), (43, 96), (47, 106), (41, 104)])),
        .init(.abductors, .front, .poly([(31.8, 97), (34.6, 98.5), (33.2, 112), (31.5, 108)])),
        .init(.quads, .front, .poly([(36.5, 100), (41, 106), (46, 111), (45.5, 136), (43, 148), (37, 147), (33.5, 132), (34, 114)])),
        .init(.adductors, .front, .poly([(47.5, 108), (49.6, 111), (49, 128), (47, 122)])),
        .init(.calves, .front, .poly([(34.5, 158), (39, 155), (42.5, 162), (41.5, 182), (37.5, 187), (34.5, 172)])),
        .init(.traps, .back, .poly([(50, 25), (45, 29.5), (38, 34), (44, 40), (50, 56), (56, 40), (62, 34), (55, 29.5)]), mirrored: false),
        .init(.rearDelts, .back, .ellipse(32, 40, 5.5, 6.5, 0)),
        .init(.sideDelts, .back, .ellipse(25.5, 43, 3.2, 6.5, 0)),
        .init(.rotatorCuff, .back, .ellipse(38, 45, 4, 3.4, -20)),
        .init(.upperBack, .back, .poly([(44, 42), (48.5, 51), (48.5, 58), (42, 56), (38.5, 51)])),
        .init(.lats, .back, .poly([(35, 52), (42, 58), (48, 62), (46, 76), (40, 82), (35, 70), (33.5, 60)])),
        .init(.lowerBack, .back, .poly([(47.5, 64), (52.5, 64), (54.5, 80), (53, 92), (47, 92), (45.5, 80)]), mirrored: false),
        .init(.triceps, .back, .ellipse(25, 57, 4.2, 9, 8)),
        .init(.forearms, .back, .poly([(20, 68), (27, 67), (25.5, 88), (19.5, 90), (18.5, 80)])),
        .init(.abductors, .back, .poly([(31.6, 90), (35.4, 90.5), (34.6, 99), (31.6, 101)])),
        .init(.glutes, .back, .poly([(37.5, 93), (46, 94), (49.5, 100), (49, 110), (42, 113), (35, 109), (35, 101)])),
        .init(.hamstrings, .back, .poly([(34, 113), (41, 115.5), (48.5, 114.5), (47, 140), (44, 148), (38, 148), (34, 136)])),
        .init(.calves, .back, .poly([(34, 156), (40, 154), (45.5, 158), (45, 176), (41, 188), (36, 184), (33.5, 170)])),
    ]
}

struct BodyShape: Shape {
    var part: BodyPart? = nil
    var outline = false

    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 100, sy = rect.height / 220
        func pt(_ p: (Double, Double), _ flip: Bool) -> CGPoint {
            CGPoint(x: rect.minX + (flip ? 100 - p.0 : p.0) * sx, y: rect.minY + p.1 * sy)
        }
        var path = Path()
        if outline {
            let half = BodyPart.outline
            path.addPath(Self.smooth((half + half.reversed().map { (100 - $0.0, $0.1) }).map { pt($0, false) }))
            path.addEllipse(in: CGRect(x: rect.minX + 42 * sx, y: rect.minY + 3 * sy, width: 16 * sx, height: 20 * sy))
            return path
        }
        guard let part else { return path }
        for flip in part.mirrored ? [false, true] : [false] {
            switch part.form {
            case .poly(let points):
                path.addPath(Self.smooth(points.map { pt($0, flip) }))
            case .ellipse(let cx, let cy, let rx, let ry, let degrees):
                let centre = pt((cx, cy), flip)
                let oval = Path(ellipseIn: CGRect(x: -rx * sx, y: -ry * sy, width: 2 * rx * sx, height: 2 * ry * sy))
                let turn = CGAffineTransform(rotationAngle: (flip ? -degrees : degrees) * .pi / 180)
                    .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y))
                path.addPath(oval.applying(turn))
            }
        }
        return path
    }

    /// A closed Catmull-Rom curve through every point, so the outlines read as muscles rather than polygons.
    static func smooth(_ p: [CGPoint], tension t: CGFloat = 0.18) -> Path {
        var path = Path()
        guard p.count > 2 else { return path }
        let n = p.count
        path.move(to: p[0])
        for i in 0..<n {
            let p0 = p[(i - 1 + n) % n], p1 = p[i], p2 = p[(i + 1) % n], p3 = p[(i + 2) % n]
            path.addCurve(to: p2,
                          control1: CGPoint(x: p1.x + (p2.x - p0.x) * t, y: p1.y + (p2.y - p0.y) * t),
                          control2: CGPoint(x: p2.x - (p3.x - p1.x) * t, y: p2.y - (p3.y - p1.y) * t))
        }
        path.closeSubpath()
        return path
    }
}

extension MuscleRecovery {
    /// "Ready", "Ready tomorrow 9 pm" or "Ready Sun 10 am".
    var readyText: String {
        guard let at = readyAt else { return "Ready" }
        let cal = Calendar.current
        // To the hour, in the phone's own clock style ("01:00" or "1:00 am"): .hour() alone gave a bare "01".
        let hour = cal.dateInterval(of: .hour, for: at.addingTimeInterval(1800))?.start ?? at
        let time = hour.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(at) { return "Ready today \(time)" }
        if cal.isDateInTomorrow(at) { return "Ready tomorrow \(time)" }
        return "Ready " + at.formatted(.dateTime.weekday(.abbreviated)) + " \(time)"
    }
}

/// Home's card: both figures small, and the muscles that need more time.
struct RecoverySection: View {
    let log: ActivityLog

    struct Route: Hashable {}

    var body: some View {
        let muscles = log.recovery
        let fresh = Dictionary(uniqueKeysWithValues: muscles.map { ($0.muscle, $0.freshness) })
        let tired = muscles.filter { $0.status != .ready }.sorted { $0.freshness < $1.freshness }
        Section("Recovery") {
            NavigationLink(value: Route()) {
                HStack(spacing: 14) {
                    HStack(spacing: 2) {
                        BodyMap(side: .front, freshness: fresh)
                        BodyMap(side: .back, freshness: fresh)
                    }
                    .frame(height: 118)
                    VStack(alignment: .leading, spacing: 6) {
                        if muscles.isEmpty {
                            Text("Working it out…").foregroundStyle(.secondary)
                        } else if tired.isEmpty {
                            Text("All recovered").font(.headline)
                            Text("Every muscle is ready to train.").font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            ForEach(tired.prefix(4), id: \.muscle) { m in
                                HStack(spacing: 6) {
                                    Circle().fill(RecoveryColour.colour(m.freshness)).frame(width: 8, height: 8)
                                    Text(m.muscle.displayName).font(.subheadline).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text("\(m.percent)%").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                            if tired.count > 4 {
                                Text("and \(tired.count - 4) more").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// The full map: tap a muscle for when it's ready and what tired it.
struct RecoveryView: View {
    let log: ActivityLog
    @Environment(\.modelContext) private var context
    @State private var selected: Muscle?
    /// The selected muscle's last four weeks (James, 16 Dec).
    @State private var history: FatigueHistory?
    @State private var weekly: [WeeklySets.Entry] = []
    /// List every muscle most fatigued first, instead of by body area (James, 14 Dec).
    @AppStorage("recovery.byFatigue") private var byFatigue = false

    var body: some View {
        let muscles = log.recovery
        let byMuscle = Dictionary(uniqueKeysWithValues: muscles.map { ($0.muscle, $0) })
        let fresh = byMuscle.mapValues(\.freshness)
        List {
            Section {
                HStack(spacing: 16) {
                    ForEach([BodyMap.Side.front, .back], id: \.self) { side in
                        VStack(spacing: 6) {
                            BodyMap(side: side, freshness: fresh, selected: selected) { m in
                                withAnimation(.snappy) { selected = selected == m ? nil : m }
                            }
                            Text(side == .front ? "Front" : "Back").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(height: 330)
                .frame(maxWidth: .infinity)
                .sensoryFeedback(.selection, trigger: selected)
                if let m = selected.flatMap({ byMuscle[$0] }) {
                    MuscleRecoveryRow(recovery: m, detailed: true)
                    if let history { FatigueChart(history: history) }
                    // What loaded it lately, newest first (James, 19 Dec).
                    if let history, !history.entries.isEmpty { MuscleRecentList(entries: history.entries).id(m.muscle) }
                    // Its exercises, most used first, each opening its page (James, 15 Dec), only when there's no
                    // recent list: under the recent list's Show more they read as more of it (James, 19 Dec: hide).
                    if history?.entries.isEmpty ?? true { MuscleExerciseLinks(muscle: m.muscle) }
                    else { MuscleExerciseLinks(muscle: m.muscle, allOnly: true) }
                } else {
                    legend
                }
            }
            if byFatigue {
                Section("Most fatigued first") {
                    ForEach(muscles.sorted { $0.freshness < $1.freshness }, id: \.muscle) { m in
                        Button { withAnimation(.snappy) { selected = m.muscle } } label: { MuscleRecoveryRow(recovery: m) }
                            .tint(.primary)
                            // The selected muscle stands out in the list too (James, 20 Dec).
                            .listRowBackground(selected == m.muscle ? Color.accentColor.opacity(0.15) : nil)
                    }
                }
            }
            ForEach(byFatigue ? [] : MuscleGroup.allCases, id: \.self) { group in
                let rows = muscles.filter { MuscleGroup($0.muscle) == group }.sorted { $0.freshness < $1.freshness }
                if !rows.isEmpty {
                    Section(group.label) {
                        ForEach(rows, id: \.muscle) { m in
                            Button { withAnimation(.snappy) { selected = m.muscle } } label: { MuscleRecoveryRow(recovery: m) }
                                .tint(.primary)
                            // The selected muscle stands out in the list too (James, 20 Dec).
                            .listRowBackground(selected == m.muscle ? Color.accentColor.opacity(0.15) : nil)
                        }
                    }
                }
            }
            // Working sets per muscle against his targets (Claude, 20 Dec).
            if !weekly.isEmpty {
                Section {
                    ForEach(weekly, id: \.muscle) { e in
                        HStack {
                            Text(e.muscle.displayName)
                            Spacer()
                            Text(PlanParser.format((e.sets * 2).rounded() / 2) + (e.target.map { " of \($0.min)-\($0.max)" } ?? ""))
                                .monospacedDigit()
                                .foregroundStyle(e.state == "below" ? .orange : e.state == "on target" ? .green : .secondary)
                        }
                    }
                } header: { Text("Working sets, last 7 days") } footer: {
                    Text("Primary muscles count a set, secondary half. Targets come from Claude.")
                }
            }
            Section {
                Text("Worked out from the last 7 days of working sets. Primary muscles count a full set, secondary half; easy sets (more than 3 reps in reserve) and cardio machines count less. Large muscles take about 2 days to recover, small ones about a day and a half.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .task {
            let targets = WeeklySets.targets(json: UserDefaults.standard.string(forKey: "weeklySetTargets"))
            weekly = (try? await Background.run(context.container) { ctx in
                let store = GymStore(ctx)
                return WeeklySets.compute(try store.completedRecords(since: .now.addingTimeInterval(-8 * 86_400)),
                                          library: try store.library(), targets: targets)
            }) ?? []
            weekly.sort { ($0.target == nil ? 1 : 0, -$0.sets) < ($1.target == nil ? 1 : 0, -$1.sets) }
        }
        .task(id: selected) {
            history = nil
            guard let m = selected else { return }
            let to = Date.now, from = to.addingTimeInterval(-28 * 86_400)
            let cardio = ActivityLog.shared.cardio ?? []
            history = try? await Background.run(context.container) { ctx in
                let store = GymStore(ctx)
                return Recovery.history(try store.completedRecords(since: from.addingTimeInterval(-Recovery.window)),
                                        library: try store.library(), muscle: m, from: from, to: to, cardio: cardio)
            }
        }
        .navigationTitle("Recovery")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Sort", selection: $byFatigue.animation()) {
                        Label("By body area", systemImage: "figure.stand").tag(false)
                        Label("Most fatigued first", systemImage: "arrow.down.circle").tag(true)
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                .accessibilityLabel("Sort muscles")
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach([(1.0, "Ready"), (0.75, "Recovering"), (0.3, "Fatigued")], id: \.1) { f, label in
                HStack(spacing: 5) {
                    Circle().fill(RecoveryColour.colour(f)).frame(width: 9, height: 9)
                    Text(label).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("Tap a muscle").font(.caption).foregroundStyle(.tertiary)
        }
    }
}

struct MuscleRecoveryRow: View {
    let recovery: MuscleRecovery
    var detailed = false

    var body: some View {
        let m = recovery
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(m.muscle.displayName).font(detailed ? .headline : .body)
                Spacer()
                Text("\(m.percent)%").font(.body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(m.status == .ready ? AnyShapeStyle(.secondary) : AnyShapeStyle(RecoveryColour.solid(m.freshness)))
            }
            ProgressView(value: m.freshness).tint(RecoveryColour.solid(m.freshness))
            HStack {
                Text(m.readyText)
                Spacer()
                if let last = m.lastTrained {
                    Text("Last " + last.formatted(.relative(presentation: .named)))
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if detailed, !m.lastExercises.isEmpty {
                Text(m.lastExercises.prefix(4).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// A muscle's recovery over the last four weeks: the line dips at each workout that worked it (marked along the
/// top) and climbs back towards 100% (James, 16 Dec).
struct FatigueChart: View {
    let history: FatigueHistory
    /// Where a finger is on the chart (James, 20 Dec: scrub to see the details).
    @State private var scrub: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading
            Chart {
                if let scrub, let p = nearestPoint(scrub) {
                    RuleMark(x: .value("Selected", p.date)).foregroundStyle(.primary.opacity(0.35))
                    PointMark(x: .value("Selected", p.date), y: .value("Recovery", p.freshness * 100))
                        .foregroundStyle(.orange).symbolSize(50)
                }
                RuleMark(y: .value("Ready", Recovery.readyLevel * 100))
                    .foregroundStyle(.green.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                ForEach(history.workouts, id: \.date) { w in
                    RuleMark(x: .value("Workout", w.date)).foregroundStyle(.secondary.opacity(0.25))
                    let style = w.fromHealth ? ActivityStyle.cardio(exerciseName: w.name) : .gym
                    PointMark(x: .value("Workout", w.date), y: .value("Recovery", 104))
                        .symbol(.circle).symbolSize(20 + 6 * min(w.sets, 10))
                        .foregroundStyle(style.colour)
                        // Its type's small icon above the dot (James, 19 Dec).
                        .annotation(position: .top, spacing: 2) {
                            Image(systemName: style.symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(style.colour)
                        }
                }
                ForEach(history.points, id: \.date) { p in
                    AreaMark(x: .value("Time", p.date), y: .value("Recovery", p.freshness * 100))
                        .foregroundStyle(LinearGradient(colors: [.orange.opacity(0.25), .green.opacity(0.05)], startPoint: .bottom, endPoint: .top))
                    LineMark(x: .value("Time", p.date), y: .value("Recovery", p.freshness * 100))
                        .foregroundStyle(.orange)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            .chartYScale(domain: 0...108)
            .chartXSelection(value: $scrub)
            .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month()) } }
            .frame(height: 150)
            .padding(.top, 10)
            Text("Dots mark workouts that worked it; bigger means more sets.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func nearestPoint(_ d: Date) -> FatigueHistory.Point? {
        history.points.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }
    }

    /// The title, or while a finger is on the chart the day, the recovery then and any workout within 12 hours.
    /// Always two lines, so the chart doesn't move. (A callout on the chart drew as a black box and was cut off.)
    private var heading: some View {
        let point = scrub.flatMap(nearestPoint)
        let near = point.map { p in history.workouts.filter { abs($0.date.timeIntervalSince(p.date)) < 12 * 3600 } } ?? []
        return VStack(alignment: .leading, spacing: 2) {
            if let p = point {
                Text(p.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                     + " · \(Int((p.freshness * 100).rounded()))% recovered")
                    .font(.caption.weight(.semibold).monospacedDigit())
                Text(near.isEmpty ? "No workout" : near.map { ($0.name.isEmpty ? "Workout" : $0.name) + " · " + MuscleRecentList.sets($0.sets) }
                        .joined(separator: ", "))
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("Last 4 weeks").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text("Touch and drag for details").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.8)
    }
}

/// The exercises and Health workouts that loaded the selected muscle in the last 4 weeks, newest first: the last
/// week's (five at most), then "Show more" adds ten at a time (James, 19 Dec).
struct MuscleRecentList: View {
    let entries: [FatigueHistory.Entry]
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    /// The last week's, at most five, above Show more (James, 19 Dec).
    @State private var shown: Int

    init(entries: [FatigueHistory.Entry]) {
        self.entries = entries
        let weekAgo = Date.now.addingTimeInterval(-7 * 86_400)
        _shown = State(initialValue: min(5, entries.prefix { $0.date >= weekAgo }.count))
    }

    var body: some View {
        let byName = Dictionary(exercises.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        Text("Recent").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        ForEach(Array(entries.prefix(shown).enumerated()), id: \.offset) { _, e in
            if !e.fromHealth, let ex = byName[e.name] {
                NavigationLink(value: ex) { row(e, icon: AnyView(ExerciseIcon(exercise: ex, name: ex.name))) }
            } else {
                let style = ActivityStyle.cardio(exerciseName: e.name)
                row(e, icon: AnyView(Image(systemName: e.fromHealth ? style.symbol : "dumbbell")
                    .font(.title3).foregroundStyle(e.fromHealth ? style.colour : .secondary).frame(minWidth: 26)))
            }
        }
        if entries.count > shown {
            Button { withAnimation(.snappy) { shown += 10 } } label: {
                Label("Show more (\(entries.count - shown))", systemImage: "chevron.down")
            }
        }
    }

    private func row(_ e: FatigueHistory.Entry, icon: AnyView) -> some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(e.name)
                Text(Self.day(e.date)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Self.sets(e.sets)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    /// "Today 7:10 am", "Yesterday", "Thu 17 Dec".
    static func day(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today, " + d.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// Set-equivalents, to the half: "3 sets", "1.5 sets" (a secondary muscle counts half; a ride counts per 10 min).
    static func sets(_ x: Double) -> String {
        let r = (x * 2).rounded() / 2
        let n = r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
        return n + (r == 1 ? " set" : " sets")
    }
}

/// The selected muscle's most used exercises, and the whole list filtered to it.
struct MuscleExerciseLinks: View {
    let muscle: Muscle
    /// Just the link to the whole list.
    var allOnly = false
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @State private var activity = ActivityLog.shared

    var body: some View {
        let mine = exercises.filter { $0.primaryMuscles.contains(muscle.rawValue) }
            .sorted { (activity.usage[$0.persistentModelID]?.count ?? 0) > (activity.usage[$1.persistentModelID]?.count ?? 0) }
        ForEach(allOnly ? [] : Array(mine.prefix(5))) { e in
            NavigationLink(value: e) {
                HStack(spacing: 10) {
                    ExerciseIcon(exercise: e, name: e.name)
                    Text(e.name)
                    Spacer()
                    if let n = activity.usage[e.persistentModelID]?.count, n > 0 {
                        Text("\(n)×").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        // Swims, runs, rides and other Health workouts that work it too (James, 19 Dec), with the last 4 weeks' count.
        let kinds = allOnly ? [] : Recovery.activities(for: muscle)
        let since = Date.now.addingTimeInterval(-28 * 86_400)
        ForEach(kinds, id: \.self) { name in
            let recent = activity.health.filter { $0.date >= since && Recovery.load(for: $0)?[muscle] != nil && ActivityName.matches($0, name) }
            HStack(spacing: 10) {
                let style = ActivityStyle.cardio(exerciseName: name)
                Image(systemName: style.symbol).font(.title3).foregroundStyle(style.colour).frame(minWidth: 26)
                Text(name)
                Spacer()
                Text(recent.isEmpty ? "none in 4 weeks" : "\(recent.count)× in 4 weeks").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        // Counted as the list it opens does, secondary muscles too.
        let all = exercises.filter { $0.primaryMuscles.contains(muscle.rawValue) || $0.secondaryMuscles.contains(muscle.rawValue) }.count
        if all > 5 || (allOnly && all > 0) {
            NavigationLink { LibraryView(muscle: muscle) } label: {
                Label("All \(all) \(muscle.displayName.lowercased()) exercises", systemImage: "list.bullet")
            }
        }
    }
}

/// A Health workout's kind by the name Recovery lists it under ("Running" is a run, "Cycling" a ride).
enum ActivityName {
    static func matches(_ a: Activity, _ name: String) -> Bool {
        switch name {
        case "Running": a.kind == .run
        case "Swimming": a.kind == .swim
        case "Walking": a.kind == .walk
        case "Football": a.kind == .football
        case "Golf": a.kind == .golf
        default: a.name.lowercased() == name.lowercased()
        }
    }
}
