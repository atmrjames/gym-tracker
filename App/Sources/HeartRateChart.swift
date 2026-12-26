import SwiftUI
import Charts
import GymCore
import GymStore

/// Heart rate across a finished workout, coloured by James's Fitness zones, with each exercise's stretch shaded
/// behind it (James, 11 Dec). Drag along it to see which exercise and the bpm at that moment. Needs the Watch's
/// readings in Apple Health; FitBod-only sessions have none.
struct HeartRateChart: View {
    /// A workout from the app: its exercises are shaded and its average is kept. Nil for a Health activity.
    var workout: Workout?
    var start: Date?
    var end: Date?
    /// A swim's sections, shaded like a gym workout's exercises (James, 23 Dec).
    var swim: SwimLog?
    @Environment(\.modelContext) private var context
    /// Active calories, shown beside the average and peak (James, 24 Dec).
    var calories: Double?
    @State private var points: [HeartRate.Reading]?
    /// The 3 minutes after the end: on the chart, but not in the average, peak or zones (James, 24 Dec).
    @State private var recovery: [HeartRate.Reading] = []
    @State private var link = WatchLink.shared
    @State private var spans: [BlockTimes.Span] = []
    @State private var selected: Date?
    /// A ride's levels and cadence (James, 26 Dec), and which of them are switched off.
    @State private var ride: [RideStep] = []
    @AppStorage("ride.chart.noLevel") private var noLevel = false
    @AppStorage("ride.chart.noRpm") private var noRpm = false
    /// What's switched on beside a swim's heart rate, kept for the next swim.
    @AppStorage("swim.chart.measures") private var measuresOn = ""

    private let zones = HeartZones.mine

    var body: some View {
        Group {
            if let points, points.count > 2 {
                VStack(alignment: .leading, spacing: 14) {
                    chart(points)
                    // A run or swim's recovery here; a gym workout's is after its exercises (James, 24 Dec).
                    if workout == nil, let end, HeartRateRecovery(tail, end: end) != nil {
                        Divider()
                        Text("Recovery").font(.headline)
                        RecoveryDetails(readings: tail, end: end)
                    }
                }
            } else if points == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Label("No heart rate in Apple Health for this workout.", systemImage: "heart.slash")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: (workout?.startedAt ?? start).map { $0.timeIntervalSince1970 } ?? 0) {
            await load()
            // Health on the iPhone can take minutes to have the Watch's last readings: look again for a while after a
            // workout that's just ended.
            while let end, workout != nil, !Task.isCancelled, Date.now < end.addingTimeInterval(900),
                  (recovery.last?.date ?? .distantPast) < end.addingTimeInterval(HeartRateRecovery.seconds - 20) {
                try? await Task.sleep(for: .seconds(20))
                await load()
            }
        }
    }

    /// The Watch is still measuring after this workout.
    private var recording: Bool { workout.map { link.recovering($0) } ?? false }
    /// The recovery readings: live while the Watch records them.
    private var tail: [HeartRate.Reading] { recording && link.recovery.count > recovery.count ? link.recovery : recovery }

    /// Minutes between time labels: about five across, whatever the length (James, 12 Dec: a round of golf's
    /// labels overlapped at every 10 minutes).
    private var axisStep: Int {
        let span: Double
        if let first = points?.first?.date, let last = points?.last?.date { span = last.timeIntervalSince(first) / 60 }
        else if let start, let end { span = end.timeIntervalSince(start) / 60 } else { span = 60 }
        return [5, 10, 15, 30, 60, 90, 120].first { span / Double($0) <= 5 } ?? 180
    }

    init(workout: Workout, calories: Double? = nil) { self.workout = workout; self.calories = calories; start = workout.startedAt; end = workout.endedAt }
    init(start: Date, end: Date, swim: SwimLog? = nil) { self.start = start; self.end = end; self.swim = swim }

    private struct SwimBand: Identifiable {
        var id: UUID
        var type: SwimSectionType
        var lengths: Int
        var stroke: SwimStroke?
        var interruptions: [SwimInterruption]
        var start: Date
        var end: Date
        /// "Push · 4 lengths · Freestyle · Traffic"
        var name: String {
            ([type.label, SwimText.lengths(lengths), stroke?.label].compactMap { $0 } + interruptions.map(\.label)).joined(separator: " · ")
        }
    }

    /// The sections he swam, from the first length's start to the last one's end; the rests between are left clear.
    private var swimBands: [SwimBand] {
        guard let swim else { return [] }
        return swim.sections.indices.compactMap { i in
            let s = swim.sections[i], f = swim.figures(i)
            guard let start = f.start, let end = f.end, end > start else { return nil }
            return SwimBand(id: s.id, type: s.type, lengths: s.lengths, stroke: f.stroke, interruptions: s.interruptions, start: start, end: end)
        }
    }

    /// Where the finger is on a swim: its section, or the rest between two.
    private func swimPlace(_ t: Date, _ bands: [SwimBand]) -> String? {
        if let b = bands.first(where: { $0.start <= t && t <= $0.end }) { return b.name }
        guard let first = bands.first, let last = bands.last, t > first.start, t < last.end else { return nil }
        return "Rest"
    }

    private func load() async {
        guard let start else { points = []; return }
        let end = self.end ?? start.addingTimeInterval(3600)
        if let workout { spans = BlockTimes.spans(workout.orderedBlocks, start: start); ride = RideStep.steps(workout) }
        // Each set's average first (at its start and its end), so there's a chart at once; Health's samples
        // replace it when they arrive.
        let perSet = (workout?.orderedBlocks ?? []).flatMap(\.orderedExercises).flatMap(\.orderedSets).flatMap { s -> [HeartRate.Reading] in
            guard let hr = s.avgHR, let logged = s.loggedAt else { return [] }
            return [s.startedAt.map { HeartRate.Reading(date: $0, bpm: hr) }, HeartRate.Reading(date: logged, bpm: hr)].compactMap { $0 }
        }
        .sorted { $0.date < $1.date }
        if points == nil, perSet.count > 2 { points = perSet }
        let readings = await HealthWorkout.heartRates(from: start, to: end).sorted { $0.date < $1.date }
        points = readings.isEmpty ? perSet : Self.smoothed(readings)
        if let finished = self.end {
            // Drawn finer than the workout itself, as it's the fall that matters. Joined on from the last point.
            let found = await RecoveryReadings.load(end: finished, workout: workout)
            if found.count >= 2, (found.last?.date ?? finished) > finished {
                recovery = found
                if let workout { RecoveryStore.shared.readings[workout.uid] = found }
            }
        }
        // Keep the whole-workout average for the recent list, where Health had none to give.
        if let workout, workout.avgHeartRate == nil, !readings.isEmpty {
            workout.avgHeartRate = (readings.map(\.bpm).reduce(0, +) / Double(readings.count)).rounded()
            workout.maxHeartRate = readings.map(\.bpm).max()
            try? context.save()
        }
    }

    /// Averages readings into 15-second buckets so the line is readable and quick to draw.
    static func smoothed(_ readings: [HeartRate.Reading]) -> [HeartRate.Reading] {
        guard let first = readings.first else { return [] }
        var buckets: [Int: (sum: Double, n: Int)] = [:]
        for r in readings {
            let k = Int(r.date.timeIntervalSince(first.date) / 15)
            buckets[k, default: (0, 0)].sum += r.bpm
            buckets[k, default: (0, 0)].n += 1
        }
        return buckets.keys.sorted().map { k in
            HeartRate.Reading(date: first.date.addingTimeInterval(Double(k) * 15 + 7.5), bpm: buckets[k]!.sum / Double(buckets[k]!.n))
        }
    }

    /// Contiguous runs in one zone. Where the line crosses a zone's edge a point is added exactly on it and shared
    /// by both runs, so the colour always changes at the same bpm, going up or down (James, 16 Dec: it changed
    /// lower on the way up than on the way down).
    private struct Segment: Identifiable { var id: Int; var zone: Int; var points: [HeartRate.Reading] }

    private func segments(_ points: [HeartRate.Reading]) -> [Segment] {
        var out: [Segment] = []
        for p in points {
            let z = zones.zone(for: p.bpm)
            guard let last = out.last, let prev = last.points.last else {
                out.append(Segment(id: 0, zone: z, points: [p])); continue
            }
            if last.zone == z { out[out.count - 1].points.append(p); continue }
            var zone = last.zone
            while zone != z {
                let up = z > zone
                // The edge between zone n and n + 1 is halfway between n's top and the next whole bpm.
                let edge = Double(zones.tops[(up ? zone : zone - 1) - 1]) + 0.5
                let f = p.bpm == prev.bpm ? 0 : min(1, max(0, (edge - prev.bpm) / (p.bpm - prev.bpm)))
                let cross = HeartRate.Reading(date: prev.date.addingTimeInterval(f * p.date.timeIntervalSince(prev.date)), bpm: edge)
                out[out.count - 1].points.append(cross)
                zone += up ? 1 : -1
                out.append(Segment(id: out.count, zone: zone, points: [cross]))
            }
            out[out.count - 1].points.append(p)
        }
        return out
    }

    @ViewBuilder
    private func chart(_ points: [HeartRate.Reading]) -> some View {
        // Paused time is shaded and left out of the average, peak and zones (James, 14 Dec).
        let pauses = workout?.pauses ?? []
        let counted = pauses.isEmpty ? points : points.filter { p in !pauses.contains { $0.contains(p.date) } }
        let bpm = (counted.count > 2 ? counted : points).map(\.bpm)
        // Joined to the workout's last point, unless its readings stopped long before the end.
        let after = end.map { e in tail.filter { $0.date >= e } } ?? []
        let joined = after.isEmpty ? [] : (points.last.map { l in after[0].date.timeIntervalSince(l.date) < 60 ? [l] : [] } ?? []) + after
        let all = (points + after).map(\.bpm)
        let lo = (all.min()! - 8).rounded(.down), hi = (all.max()! + 8).rounded(.up)
        let avg = bpm.reduce(0, +) / Double(bpm.count)
        let current = selected.flatMap { t in (points + after).min { abs($0.date.timeIntervalSince(t)) < abs($1.date.timeIntervalSince(t)) } }
        let span = selected.flatMap { t in spans.first { $0.start <= t && t <= $0.end } }
        let bands = swimBands
        // Off any exercise: between two in a gym workout; a swim's section or rest; nothing on a run.
        let recovering = selected.flatMap { t in after.first.map { t >= $0.date } } ?? false
        let elsewhere: String? = recovering ? "Recovery" : workout == nil ? selected.flatMap { swimPlace($0, bands) } : "Between exercises"
        let band = selected.flatMap { t in bands.first { $0.start <= t && t <= $0.end } }
        // The set logged nearest the finger, within a minute and a half.
        let mark = selected.flatMap { t in
            span?.marks.filter { abs($0.time.timeIntervalSince(t)) < 90 }.min { abs($0.time.timeIntervalSince(t)) < abs($1.time.timeIntervalSince(t)) }
        }

        let traces = swimTraces
        let length = max(1, (points.last?.date ?? .now).timeIntervalSince(points.first?.date ?? .now))

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let current {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(Int(current.bpm.rounded())) bpm").font(.title3.bold().monospacedDigit())
                            .foregroundStyle(HeartZones.colour(zones.zone(for: current.bpm)))
                        // In a superset the set's own label already names its exercise: no need for the whole pairing too.
                        let paused = pauses.contains { $0.contains(current.date) }
                        // Paused first, with its icon (James, 15 Dec).
                        ((paused ? Text("\(Image(systemName: "pause.fill")) Paused · ") : Text(""))
                         // A run, walk or swim has no exercises, so just the time (James, 16 Dec).
                         + Text(((mark.map { m in (span.map { $0.marks.contains { $0.label.contains(" · ") } } ?? false) ? m.label : (span?.name ?? "") + " · " + m.label }
                              ?? span?.name ?? elsewhere).map { $0 + " · " } ?? "")
                             + current.date.formatted(date: .omitted, time: .shortened)))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)   // wraps, not "…" (James, 15 Dec)
                        if let t = selected, let text = traceText(t, traces) { Text(text).font(.caption.weight(.semibold).monospacedDigit()) }
                        if let t = selected, let step = ride.first(where: { $0.start <= t && t <= $0.end }), !step.text.isEmpty {
                            Text(step.text).font(.caption.weight(.semibold).monospacedDigit())
                        }
                    }
                } else {
                    stat("Average", avg)
                    Spacer()
                    stat("Peak", bpm.max()!)
                    if let calories {
                        Spacer()
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Active").font(.caption).foregroundStyle(.secondary)
                            Text("\(Int(calories.rounded())) kcal").font(.title3.bold().monospacedDigit()).foregroundStyle(.orange)
                        }
                    }
                }
            }
            .frame(minHeight: 56, alignment: .topLeading)
            // Time in each zone just under the average and peak, above the line (James, 15 Dec).
            zoneBar(counted.count > 2 ? counted : points)

            if swim != nil { measurePicker }
            if !ride.isEmpty { ridePicker }

            Chart {
                ForEach(spans) { s in
                    RectangleMark(xStart: .value("Start", s.start), xEnd: .value("End", s.end),
                                  yStart: .value("Low", lo), yEnd: .value("High", hi))
                        .foregroundStyle(s.colour.opacity(span?.id == s.id ? 0.28 : 0.12))
                }
                sections(bands, picked: band?.id, lo: lo, hi: hi, total: length)
                // Each timed set's countdown as a band along the foot of the chart (James, 15 Dec).
                ForEach(spans) { s in
                    ForEach(s.marks.filter { $0.timerStart != nil }) { m in
                        RectangleMark(xStart: .value("Timer", m.timerStart!), xEnd: .value("Done", m.time),
                                      yStart: .value("Low", lo), yEnd: .value("Band", lo + 6))
                            .foregroundStyle(s.colour.opacity(0.7))
                    }
                }
                ForEach(Array(pauses.enumerated()), id: \.offset) { _, p in
                    RectangleMark(xStart: .value("Paused", p.start), xEnd: .value("Resumed", p.end),
                                  yStart: .value("Low", lo), yEnd: .value("High", hi))
                        .foregroundStyle(.gray.opacity(0.3))
                }
                // The end of the workout, and the recovery after it shaded apart (James, 24 Dec).
                recoveryMarks(joined, lo: lo, hi: hi)
                ForEach(segments(points)) { seg in
                    ForEach(seg.points, id: \.date) { p in
                        LineMark(x: .value("Time", p.date), y: .value("bpm", p.bpm), series: .value("Segment", "\(seg.id)"))
                            .foregroundStyle(HeartZones.colour(seg.zone))
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)   // never overshoots a zone edge
                    }
                }
                ForEach(traces) { traceLines($0, lo: lo, hi: hi) }
                // Each set where it was logged, along the foot of the chart: ramps hollow, working sets filled.
                ForEach(spans) { s in
                    ForEach(s.marks) { m in
                        PointMark(x: .value("Logged", m.time), y: .value("bpm", lo + 3))
                            .symbol(m.ramp ? .circle : .circle)
                            .symbolSize(m.ramp ? 18 : 30)
                            .foregroundStyle(s.colour.opacity(m.ramp ? 0.55 : 1))
                    }
                }
                // Each exercise's icon at the top of its stretch, so the timeline reads at a glance (James, 18 Dec).
                // Too narrow a stretch for an icon gets none rather than overlapping its neighbours.
                let total = max(1, (points.last?.date ?? .now).timeIntervalSince(points.first?.date ?? .now))
                ForEach(spans.filter { $0.end.timeIntervalSince($0.start) / total > 0.035 }) { s in
                    PointMark(x: .value("Exercise", s.start.addingTimeInterval(s.end.timeIntervalSince(s.start) / 2)), y: .value("bpm", hi))
                        .symbolSize(0)
                        .annotation(position: .bottom, spacing: 2) {
                            HStack(spacing: 1) {
                                ForEach(s.exercises.prefix(2)) { e in
                                    ExerciseIcon(exercise: e.exercise, name: e.exerciseName, size: .caption2)
                                }
                            }
                            .opacity(span == nil || span?.id == s.id ? 1 : 0.45)
                        }
                }
                swimLabels(bands, picked: band?.id, hi: hi, total: total)
                if let current {
                    RuleMark(x: .value("Selected", current.date)).foregroundStyle(.secondary.opacity(0.6))
                    PointMark(x: .value("Time", current.date), y: .value("bpm", current.bpm))
                        .foregroundStyle(HeartZones.colour(zones.zone(for: current.bpm)))
                        .symbolSize(60)
                }
            }
            .chartYScale(domain: lo...hi)
            .chartXSelection(value: $selected)
            .chartYAxis {
                AxisMarks()
                // One measure alone gets its own scale on the left; two would only confuse, so their values are read
                // by dragging.
                if traces.count == 1, let t = traces.first {
                    AxisMarks(position: .leading, values: [0, 0.5, 1].map { Self.height($0, lo, hi) }) { v in
                        AxisValueLabel { Text(t.measure.text(t.trace.value(at: Double(v.index) / 2), unit: false)).foregroundStyle(t.measure.colour) }
                    }
                }
            }
            .chartXAxis { AxisMarks(values: .stride(by: .minute, count: axisStep)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour().minute()) } }
            .frame(height: 180)
            .sensoryFeedback(.selection, trigger: span?.id)
            .sensoryFeedback(.selection, trigger: band?.id)
            if !bands.isEmpty { swimKey(bands) }
        }
        .padding(.vertical, 4)
    }

    @ChartContentBuilder
    private func recoveryMarks(_ joined: [HeartRate.Reading], lo: Double, hi: Double) -> some ChartContent {
        if let end, let last = joined.last {
            RectangleMark(xStart: .value("End", end), xEnd: .value("Recovered", last.date),
                          yStart: .value("Low", lo), yEnd: .value("High", hi))
                .foregroundStyle(.pink.opacity(0.1))
            RuleMark(x: .value("End", end)).foregroundStyle(.pink.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            // An icon at its top, as each exercise has (James, 24 Dec).
            PointMark(x: .value("Recovery", end.addingTimeInterval(last.date.timeIntervalSince(end) / 2)), y: .value("bpm", hi))
                .symbolSize(0)
                .annotation(position: .bottom, spacing: 2) {
                    Image(systemName: "arrow.down.heart.fill").font(.caption2).foregroundStyle(.pink).accessibilityLabel("Recovery")
                }
        }
        ForEach(segments(joined)) { seg in
            ForEach(seg.points, id: \.date) { p in
                LineMark(x: .value("Time", p.date), y: .value("bpm", p.bpm), series: .value("Segment", "after \(seg.id)"))
                    .foregroundStyle(HeartZones.colour(seg.zone))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
        }
    }

    // MARK: Speed, SWOLF and strokes with a swim's heart rate (James, 24 Dec)

    private struct Trace: Identifiable {
        var measure: SwimMeasure
        var trace: SwimTrace
        var id: SwimMeasure { measure }
    }

    private var shown: Set<SwimMeasure> { Set(measuresOn.split(separator: ",").compactMap { SwimMeasure(rawValue: String($0)) }) }

    private var swimTraces: [Trace] {
        guard let swim else { return [] }
        let on = shown
        return SwimMeasure.allCases.filter(on.contains).compactMap { m in SwimTrace(m, of: swim).map { Trace(measure: m, trace: $0) } }
    }

    /// A measure's 0 to 1 on the bpm scale, clear of the section numbers along the top.
    private static func height(_ place: Double, _ lo: Double, _ hi: Double) -> Double { lo + (0.06 + 0.72 * place) * (hi - lo) }

    /// Flat across each length, as a length has one value, and broken at the rests.
    @ChartContentBuilder
    private func traceLines(_ t: Trace, lo: Double, hi: Double) -> some ChartContent {
        ForEach(Array(t.trace.runs.enumerated()), id: \.offset) { n, run in
            ForEach(Array(run.enumerated()), id: \.offset) { _, step in
                let y = Self.height(t.trace.place(step.value), lo, hi)
                LineMark(x: .value("Time", step.start), y: .value("bpm", y), series: .value("Segment", "\(t.measure.rawValue) \(n)"))
                    .foregroundStyle(t.measure.colour).lineStyle(t.measure.stroke)
                LineMark(x: .value("Time", step.end), y: .value("bpm", y), series: .value("Segment", "\(t.measure.rawValue) \(n)"))
                    .foregroundStyle(t.measure.colour).lineStyle(t.measure.stroke)
            }
        }
    }

    /// The length under the finger: "1:44 /100 m · SWOLF 37".
    private func traceText(_ t: Date, _ traces: [Trace]) -> String? {
        guard let swim, !traces.isEmpty, let l = swim.lengths.first(where: { $0.start <= t && t <= $0.end }) else { return nil }
        return traces.compactMap { x in x.measure.value(l, poolLengthM: swim.poolLengthM).map { x.measure.text($0) } }.joined(separator: " · ")
    }

    private var measurePicker: some View {
        HStack(spacing: 8) {
            ForEach(SwimMeasure.allCases) { m in
                let on = shown.contains(m)
                Button {
                    var now = shown
                    if on { now.remove(m) } else { now.insert(m) }
                    measuresOn = SwimMeasure.allCases.filter(now.contains).map(\.rawValue).joined(separator: ",")
                } label: {
                    HStack(spacing: 5) {
                        Line().stroke(m.colour, style: m.stroke).frame(width: 18, height: 3)
                        Text(m.label)
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(on ? .primary : .secondary)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(on ? AnyShapeStyle(m.colour.opacity(0.22)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: measuresOn)
    }

    /// What's drawn behind the heart rate: a swim's sections, or a ride's levels and cadence.
    @ChartContentBuilder
    private func sections(_ bands: [SwimBand], picked: UUID?, lo: Double, hi: Double, total: Double) -> some ChartContent {
        swimShading(bands, picked: picked, lo: lo, hi: hi)
        if !noLevel { rideLevels(lo: lo, hi: hi, total: total) }
        if !noRpm { rideCadence(lo: lo, hi: hi) }
    }

    /// Bars standing on the foot of the chart, as tall as the level is hard, each numbered where there's room.
    @ChartContentBuilder
    private func rideLevels(lo: Double, hi: Double, total: Double) -> some ChartContent {
        let top = max(10, ride.compactMap(\.level).max() ?? 10)
        ForEach(ride.filter { $0.level != nil }) { s in
            let y = lo + 0.5 * (hi - lo) * s.level! / top
            RectangleMark(xStart: .value("Start", s.start), xEnd: .value("End", s.end), yStart: .value("Low", lo), yEnd: .value("Level", y))
                .foregroundStyle(RideStep.levelColour.opacity(0.35))
            PointMark(x: .value("Level", s.start.addingTimeInterval(s.end.timeIntervalSince(s.start) / 2)), y: .value("bpm", y))
                .symbolSize(0)
                .annotation(position: .top, spacing: 1) {
                    if s.end.timeIntervalSince(s.start) / total > 0.03 {
                        Text(PlanParser.format(s.level!)).font(.caption2.bold().monospacedDigit()).foregroundStyle(RideStep.levelColour)
                    }
                }
        }
    }

    /// The cadence logged as a line, over a faint band for the range aimed for. 50 to 110 rpm fills the chart.
    @ChartContentBuilder
    private func rideCadence(lo: Double, hi: Double) -> some ChartContent {
        ForEach(ride) { s in
            if let a = s.low, let b = s.high {
                RectangleMark(xStart: .value("Start", s.start), xEnd: .value("End", s.end),
                              yStart: .value("From", Self.rpmHeight(a, lo, hi) - (a == b ? 0.5 : 0)), yEnd: .value("To", Self.rpmHeight(b, lo, hi) + (a == b ? 0.5 : 0)))
                    .foregroundStyle(RideStep.rpmColour.opacity(0.2))
            }
            if let rpm = s.rpm {
                RuleMark(xStart: .value("Start", s.start), xEnd: .value("End", s.end), y: .value("rpm", Self.rpmHeight(rpm, lo, hi)))
                    .foregroundStyle(RideStep.rpmColour).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }
    }

    private static func rpmHeight(_ rpm: Double, _ lo: Double, _ hi: Double) -> Double {
        height(min(1, max(0, (rpm - 50) / 60)), lo, hi)
    }

    private var ridePicker: some View {
        HStack(spacing: 8) {
            ridePill("Level", RideStep.levelColour, on: !noLevel) { noLevel.toggle() }
            ridePill("RPM", RideStep.rpmColour, on: !noRpm) { noRpm.toggle() }
        }
    }

    private func ridePill(_ label: String, _ colour: Color, on: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(colour).frame(width: 12, height: 8)
                Text(label)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(on ? .primary : .secondary)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(on ? AnyShapeStyle(colour.opacity(0.22)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private struct Line: Shape {
        func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } }
    }

    @ChartContentBuilder
    private func swimShading(_ bands: [SwimBand], picked: UUID?, lo: Double, hi: Double) -> some ChartContent {
        ForEach(bands) { b in
            RectangleMark(xStart: .value("Start", b.start), xEnd: .value("End", b.end),
                          yStart: .value("Low", lo), yEnd: .value("High", hi))
                .foregroundStyle(b.type.colour.opacity(picked == b.id ? 0.32 : 0.15))
            // Where each starts, so two of a type with a short rest between still read as two.
            RuleMark(x: .value("Section", b.start)).foregroundStyle(b.type.colour.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1))
        }
    }

    /// Each section's number of lengths at its top, with a warning sign if something interrupted it. One too narrow
    /// for its number gets none.
    @ChartContentBuilder
    private func swimLabels(_ bands: [SwimBand], picked: UUID?, hi: Double, total: Double) -> some ChartContent {
        ForEach(bands.filter { $0.end.timeIntervalSince($0.start) / total > 0.045 }) { b in
            PointMark(x: .value("Section", b.start.addingTimeInterval(b.end.timeIntervalSince(b.start) / 2)), y: .value("bpm", hi))
                .symbolSize(0)
                .annotation(position: .bottom, spacing: 2) {
                    VStack(spacing: 0) {
                        Text("\(b.lengths)").font(.caption2.bold().monospacedDigit()).foregroundStyle(b.type.colour)
                        if !b.interruptions.isEmpty { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 8)).foregroundStyle(.yellow) }
                    }
                    .opacity(picked == nil || picked == b.id ? 1 : 0.45)
                    .accessibilityElement(children: .ignore).accessibilityLabel(b.name)
                }
        }
    }

    /// What the swim's shading means: its section types, in the order they come. What the numbers are goes on the
    /// same line if it fits whole, else under it.
    private func swimKey(_ bands: [SwimBand]) -> some View {
        let types = HStack(spacing: 12) {
            ForEach(SwimSectionType.allCases.filter { t in bands.contains { $0.type == t } }, id: \.self) { t in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(t.colour.opacity(0.6)).frame(width: 10, height: 10)
                    Text(t.label)
                }
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { types; Spacer(minLength: 0); Text("Number = lengths") }
            VStack(alignment: .leading, spacing: 4) { types; Text("Number = lengths") }
        }
        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
    }

    private func stat(_ title: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text("\(Int(value.rounded())) bpm").font(.title3.bold().monospacedDigit())
                .foregroundStyle(HeartZones.colour(zones.zone(for: value)))
        }
    }

    /// Time in each zone as one bar, as Fitness shows it after a workout.
    private func zoneBar(_ points: [HeartRate.Reading]) -> some View {
        var seconds = [Int: Double]()
        for (a, b) in zip(points, points.dropFirst()) {
            seconds[zones.zone(for: a.bpm), default: 0] += min(60, b.date.timeIntervalSince(a.date))
        }
        let total = max(1, seconds.values.reduce(0, +))
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(1...5, id: \.self) { z in
                        if let s = seconds[z], s > 0 {
                            HeartZones.colour(z).frame(width: max(2, geo.size.width * s / total - 2))
                        }
                    }
                }
                .clipShape(.capsule)
            }
            .frame(height: 8)
            HStack {
                ForEach(1...5, id: \.self) { z in
                    VStack(spacing: 0) {
                        Text("Z\(z)").font(.caption2.bold()).foregroundStyle(HeartZones.colour(z))
                        Text(Fmt.minutes(seconds[z] ?? 0)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}


/// Heart rate during a workout, from a tap on it (James, 18 Dec): the last minute rolling by, or the whole
/// workout so far coloured by zone.
struct LiveHeartSheet: View {
    let workout: Workout
    @State private var whole = false
    @State private var link = WatchLink.shared

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Show", selection: $whole) {
                    Text("Last minute").tag(false)
                    Text("Whole workout").tag(true)
                }
                .pickerStyle(.segmented)
                if whole {
                    HeartRateChart(workout: workout)   // with its exercises shaded and their icons
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { t in
                        let from = t.date.addingTimeInterval(-60)
                        let points = link.readings.filter { $0.date >= from }
                        if let last = points.last {
                            let zone = HeartZones.mine.zone(for: last.bpm)
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(Int(last.bpm))").font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                                Text("bpm · Zone \(zone)").font(.headline).foregroundStyle(.secondary)
                            }
                            Chart(points, id: \.date) { p in
                                LineMark(x: .value("Time", p.date), y: .value("bpm", p.bpm))
                                    .interpolationMethod(.monotone).lineStyle(.init(lineWidth: 3))
                                    .foregroundStyle(HeartZones.colour(HeartZones.mine.zone(for: p.bpm)))
                                PointMark(x: .value("Time", p.date), y: .value("bpm", p.bpm))
                                    .symbolSize(18).foregroundStyle(HeartZones.colour(HeartZones.mine.zone(for: p.bpm)))
                            }
                            .chartXScale(domain: from...t.date)
                            .chartYScale(domain: .automatic(includesZero: false))
                            .chartXAxis { AxisMarks(values: .stride(by: .second, count: 15)) { _ in AxisGridLine() } }
                            .frame(minHeight: 200)
                        } else {
                            Label("Heart rate comes from the Watch while it's running the workout.", systemImage: "applewatch")
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 200)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("Heart rate").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

/// The heart rate readings around a workout's end: Apple Health's, or the ones kept live from the Watch while Health
/// on the iPhone is still waiting for them.
@MainActor enum RecoveryReadings {
    static func load(end: Date, workout: Workout?) async -> [HeartRate.Reading] {
        let health = await HealthWorkout.heartRates(from: end.addingTimeInterval(-10), to: end.addingTimeInterval(HeartRateRecovery.seconds + 5))
            .sorted { $0.date < $1.date }
        let live = workout?.recoveryRaw.map { HeartRateRecovery.decode($0, end: end) } ?? []
        // Whichever goes on longer after the end: Health may only have the first few yet.
        return (health.last?.date ?? .distantPast) >= (live.last?.date ?? .distantPast).addingTimeInterval(-15) ? health : live
    }
}

/// Recovery readings by workout, as its heart rate chart finds them, for the figures further down its summary.
@MainActor @Observable final class RecoveryStore {
    static let shared = RecoveryStore()
    var readings: [UUID: [HeartRate.Reading]] = [:]
}

/// A gym workout's recovery figures, after its last exercise (James, 24 Dec). Live while the Watch still measures it.
struct HeartRecoverySection: View {
    let workout: Workout

    var body: some View {
        let link = WatchLink.shared, recording = link.recovering(workout)
        let found = RecoveryStore.shared.readings[workout.uid] ?? []
        let readings = recording && link.recovery.count > found.count ? link.recovery : found
        if let end = workout.endedAt, recording || HeartRateRecovery(readings, end: end) != nil {
            Section("Heart rate recovery") { RecoveryDetails(readings: readings, end: end, recording: recording) }
        }
    }
}

/// How far heart rate fell in the first and second minute after a workout, as Fitness shows it (James, 20 Dec). The
/// readings themselves are on the heart rate chart.
struct RecoveryDetails: View {
    let readings: [HeartRate.Reading]
    let end: Date
    var recording = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let r = HeartRateRecovery(readings, end: end) {
                HStack(alignment: .top) {
                    figure("At the end", r.atEnd, nil)
                    figure("After 1 min", r.after1, r.drop1)
                    figure("After 2 min", r.after2, r.drop2)
                }
            }
            if recording {
                Label("Recording recovery heart rate on your Watch", systemImage: "applewatch").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func figure(_ title: String, _ bpm: Double?, _ drop: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(bpm.map { "\(Int($0.rounded())) bpm" } ?? "–").font(.title3.bold().monospacedDigit())
                .foregroundStyle(bpm.map { HeartZones.colour(HeartZones.mine.zone(for: $0)) } ?? .secondary)
            if let drop {
                Text(drop >= 0 ? "Down \(drop)" : "Up \(-drop)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
