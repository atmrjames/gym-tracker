import SwiftUI
import SwiftData
import UIKit
import GymCore
import GymStore

extension Workout {
    /// Summary with PRs and "vs last" measured against workouts done before this one.
    var summary: WorkoutSummary {
        let start = startedAt ?? .distantFuture
        func working(_ use: WorkoutExercise) -> [SetRecord] {
            use.orderedSets.filter { $0.status == .completed && $0.kind == .working }.map(\.record)
        }
        let entries = orderedBlocks.flatMap(\.orderedExercises)
        var summary = WorkoutSummary(
            name: sourceRaw == WorkoutSource.fitbod.rawValue ? "" : name, startedAt: startedAt,
            endedAt: endedAt.map { $0.addingTimeInterval(-(pausedS ?? 0)) },   // paused time isn't workout time
            sessionRPE: sessionRPE, notes: notes, estimatedMinutes: estimatedMinutes,
            exercises: entries.map { e in
                // Earlier completed workouts with this exercise, whichever app logged them, grouped per workout so a
                // ramp block and its superset count as one session.
                var byWorkout: [UUID: (date: Date, sets: [SetRecord])] = [:]
                for use in e.exercise?.uses ?? [] {
                    guard let w = use.block?.workout, w !== self, w.status == .completed,
                          let date = w.startedAt, date < start else { continue }
                    byWorkout[w.uid, default: (date, [])].sets += working(use)
                }
                let last = byWorkout.values.filter { !$0.sets.isEmpty }.max { $0.date < $1.date }
                let block = e.block
                let grouped = block.map { $0.kindRaw != BlockType.single.rawValue } ?? false
                    && e.orderedSets.contains { $0.kind == .working }
                return .init(name: e.exerciseName,
                             primaryMuscles: (e.exercise?.primaryMuscles ?? []).compactMap(Muscle.init(rawValue:)),
                             sets: e.orderedSets.map(\.record), effortRPE: e.effortRPE, tags: e.feedbackTags,
                             notes: e.notes, history: byWorkout.values.flatMap(\.sets),
                             lastTime: last?.sets ?? [], lastDate: last?.date,
                             volumeFactor: volumeFactor(e.exercise?.weightModeRaw.flatMap(WeightMode.init(rawValue:)),
                                                        e.exercise?.sideModeRaw.flatMap(SideMode.init(rawValue:))),
                             group: grouped ? "\(block!.kindRaw.capitalized) \(block!.order + 1)" : nil,
                             effortRPERight: e.effortRPERight)
            })
        summary.temperatureC = temperatureC
        summary.humidity = humidity
        summary.weatherCondition = weatherCondition
        return summary
    }
}

/// After End, and from History, around the workout's sets: totals, PRs, session effort and notes above them,
/// Copy summary for the AI below. One page for a finished workout (James, 11 Dec).
struct SummarySections<Exercises: View>: View {
    @Bindable var workout: Workout
    /// Nil until it's worked out in the background: the sets show first.
    let summary: WorkoutSummary?
    @ViewBuilder var exercises: Exercises
    @Environment(\.modelContext) private var context
    @State private var copied = false
    @State private var calories: Double?
    @State private var weatherProblem: String?
    @FocusState private var editingNotes: Bool
    @State private var choosingEffort = false

    var body: some View {
        Section {
            // Sets and volume stay in the AI's copy, not on screen (James, 11 Dec).
            // A FitBod run or walk has no end time: the same session from Apple Health fills in (James, 11 Dec).
            let health = matchingHealth
            if let s = summary {
                // Planned (the app's estimate from his own pace, set at Start) against actual (Claude, 20 Dec).
                info("Duration", "clock", (s.durationS ?? health.map { $0.minutes * 60 }).map(Fmt.minutes) ?? "–",
                     detail: workout.estimatedMinutes.map { "planned ~\($0) min" })
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if let km = health?.km, km > 0 { info("Distance", "point.topleft.down.to.point.bottomright.curvepath", String(format: "%.2f km", km)) }
            if let kcal = calories ?? workout.activeCalories ?? health?.calories {
                info("Active calories", "flame.fill", "\(Int(kcal.rounded())) kcal")
            }
            if let t = workout.temperatureC {
                LabeledContent {
                    HStack(spacing: 6) {
                        WeatherIcon(symbol: workout.weatherSymbol)
                        Text(WorkoutSummary.weatherText(temperatureC: t, humidity: workout.humidity, condition: workout.weatherCondition))
                    }
                } label: { Label("Weather", systemImage: "thermometer.medium") }
                if let h = workout.humidity { info("Sweatiness", "humidity", Comfort.short(temperatureC: t, humidity: h), detail: Comfort.detail(temperatureC: t, humidity: h)) }
            } else if let weatherProblem {
                info("Weather", "thermometer.medium", weatherProblem).foregroundStyle(.secondary)
            }
            if let lat = workout.latitude, let lon = workout.longitude {
                LabeledContent {
                    if let url = WorkoutPlace.mapsURL(latitude: lat, longitude: lon, name: workout.placeName) {
                        Link(workout.placeName ?? String(format: "%.4f, %.4f", lat, lon), destination: url)
                    }
                } label: { Label("Location", systemImage: "mappin.and.ellipse") }
            }
            if let s = summary, !s.musclesWorked.isEmpty {
                info("Muscles", "figure.strengthtraining.traditional", s.musclesWorked.map(\.displayName).joined(separator: ", "))
                // Where the work landed, on the body map (James, 19 Dec).
                WorkoutMuscleMap(workout: workout)
            }
        }
        .task(id: workout.uid) { weatherProblem = await WorkoutWeather.fill(workout, context) }
        .task(id: workout.healthKitWorkoutID) {
            // A workout the Watch recorded reaches the iPhone's Health a little after it ends: keep looking.
            for _ in 0..<12 where workout.healthKitWorkoutID == nil && HealthWorkout.belongsInHealth(workout) {
                await HealthWorkout.save(workout, context)
                if workout.healthKitWorkoutID == nil { try? await Task.sleep(for: .seconds(10)) }
            }
            calories = await HealthWorkout.calories(workout)
            if workout.activeCalories == nil, let calories { workout.activeCalories = calories; try? context.save() }
        }
        .onDisappear(perform: saveNotes)
        let records = summary?.records ?? []
        if !records.isEmpty {
            Section("Personal records") {
                ForEach(records.map(\.text), id: \.self) { Label($0, systemImage: "trophy.fill").foregroundStyle(.orange) }
            }
        }
        Section("Heart rate") { HeartRateChart(workout: workout) }
        if let end = workout.endedAt { PostWorkoutHeartRate(end: end) }
        // Straight under the chart (James, 17 Dec). The whole row in a light shade of the chosen effort's colour (James, 15 Dec).
        Section("Effort") {
            effort.listRowBackground(workout.sessionRPE.map { EffortScale.colour(Int($0)).opacity(0.15) })
        }
        WatchRestSection(workout: workout)
        if !workout.nowPlaying.isEmpty {
            Section {
                // A line on top: how many tracks and who mostly (James, 20 Dec).
                Text(NowPlayingLog.summary(workout.nowPlaying)).font(.subheadline.weight(.semibold))
                ForEach(Array(workout.nowPlaying.enumerated()), id: \.offset) { _, line in
                    Label(line, systemImage: "music.note").font(.subheadline)
                }
            } header: { Text("Played") } footer: { Text("From the Music app. Other apps, such as Spotify and Podcasts, don't share what they play.") }
        }
        Section("Notes") {
            // Bound straight to the workout: a List drops and rebuilds rows as they scroll, and a copy in @State
            // was reset from the saved value when the top section came back, losing what was typed (14 Dec).
            TextField("How it went, anything to change", text: notesBinding, axis: .vertical)
                .lineLimit(2...).focused($editingNotes)
                .onChange(of: editingNotes) { _, editing in if !editing { saveNotes() } }
                .toolbar {
                    if editingNotes {
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button("Done") { editingNotes = false }.bold()
                        }
                    }
                }
        }
        // Each exercise's own notes, under its name (James, 15 Dec).
        let noted = workout.orderedBlocks.flatMap(\.orderedExercises).filter { $0.notes != nil }
        if !noted.isEmpty {
            Section("Exercise notes") {
                ForEach(noted) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.exerciseName).font(.subheadline.bold())
                        Text(e.notes ?? "").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
        exercises
        Section {
            Button {
                saveNotes()
                UIPasteboard.general.string = workout.summary.text()
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy summary", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            if let s = summary { ShareLink(item: s.text()) { Label("Share summary", systemImage: "square.and.arrow.up") } }
        }
    }

    /// Apple Fitness's scale, colours and descriptions with the app's own numbers (James, 15 Dec): once chosen,
    /// one row with the score, its band and the bars; tap it to choose again from the 1 to 10 row.
    private var effort: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let rpe = workout.sessionRPE, !choosingEffort {
                Button { withAnimation { choosingEffort = true } } label: { EffortRow(score: Int(rpe)) }.buttonStyle(.plain)
            } else {
                // A suggestion from his past ratings, ringed until he picks (James, 15 Dec: estimate my effort).
                let suggested = workout.sessionRPE == nil ? Estimates.shared.suggestedEffort(workout) : nil
                if let suggested {
                    Text("Suggested: \(suggested) \(EffortBand.allCases.first { $0.scores.contains(suggested) }?.name ?? ""). Tap a number to save.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    ForEach(1...10, id: \.self) { n in
                        let chosen = workout.sessionRPE == Double(n)
                        Button {
                            workout.sessionRPE = Double(n)
                            withAnimation { choosingEffort = false }
                            try? context.save()
                            Exporter.shared.schedule()
                            Task { await HealthWorkout.effortChanged(workout) }
                            copied = false
                        } label: {
                            Text("\(n)").font(.headline.monospacedDigit())
                                .foregroundStyle(chosen ? .white : EffortScale.colour(n))
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(EffortScale.colour(n).opacity(chosen ? 1 : suggested == n ? 0.45 : 0.18), in: .rect(cornerRadius: 8))
                                .overlay { if suggested == n { RoundedRectangle(cornerRadius: 8).stroke(EffortScale.colour(n), lineWidth: 2) } }
                        }
                    }
                }
                .buttonStyle(.borderless)
                // The band names only, no descriptions (James, 17 Dec).
                HStack {
                    ForEach(EffortBand.allCases, id: \.self) { band in
                        Text("\(band.scores.lowerBound)–\(band.scores.upperBound) \(band.name)").font(.caption2.bold())
                            .foregroundStyle(EffortScale.colour(band.scores.lowerBound))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    /// The Health workout for the same session, for a run, walk or swim the app only knows from FitBod.
    private var matchingHealth: Activity? {
        guard let start = workout.startedAt else { return nil }
        return ActivityLog.shared.health.first { a in
            a.kind != .gym && abs(a.date.timeIntervalSince(start)) < 15 * 60
        }
    }

    private func info(_ title: String, _ icon: String, _ value: String, detail: String? = nil) -> some View {
        InfoRow(title: title, icon: icon, value: value, detail: detail)
    }

    private var notesBinding: Binding<String> {
        Binding(get: { workout.notes ?? "" }, set: { workout.notes = $0.isEmpty ? nil : $0; copied = false })
    }

    private func saveNotes() {
        if !editingNotes {   // trimming mid-typing would eat the space just typed
            let trimmed = (workout.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            workout.notes = trimmed.isEmpty ? nil : trimmed
        }
        guard context.hasChanges else { return }
        try? context.save()
        Exporter.shared.schedule()
        copied = false
    }
}

/// Set and rest times as the Watch's motion saw them (James, 15 Dec: detect the actual rest between sets).
/// A first version: the detection is rough until it's tuned on real recordings.
struct WatchRestSection: View {
    let workout: Workout

    var body: some View {
        let sets = workout.executionOrder.filter { $0.status == .completed }
        let spans = Dictionary(sets.compactMap { s in
            s.motionStart.flatMap { a in s.motionEnd.map { (s.uid, RestDetector.Span(start: a, end: $0)) } }
        }, uniquingKeysWith: { a, _ in a })
        if spans.count >= 3 {
            let rests = RestDetector.rests(spans, order: sets.map(\.uid))
            let restValues = rests.values.filter { $0 > 0 && $0 < 900 }
            let work = spans.values.map { $0.end.timeIntervalSince($0.start) }
            let planned = sets.dropFirst().map { Double($0.restSeconds) }
            Section {
                if !restValues.isEmpty {
                    LabeledContent("Average rest", value: Fmt.duration(restValues.reduce(0, +) / Double(restValues.count)))
                }
                if !planned.isEmpty {
                    LabeledContent("Planned rest", value: Fmt.duration(planned.reduce(0, +) / Double(planned.count)))
                }
                LabeledContent("Average set", value: Fmt.duration(work.reduce(0, +) / Double(work.count)))
                LabeledContent("Sets found", value: "\(spans.count) of \(sets.count)")
            } header: { Text("From the Watch's motion · experimental") } footer: {
                // Second version (James, 18 Dec): still being checked against his workouts, so a guide only.
                Text("Experimental: when each set started and stopped, from how the Watch moved. Sets where your Watch hand holds a handle aren't seen.")
            }
        }
    }
}

/// A workout's muscles on the front and back figures, darker for more sets: primary muscles count a set each,
/// secondary half and tertiary a quarter, as Recovery counts them (James, 19 Dec).
struct WorkoutMuscleMap: View {
    let workout: Workout

    var body: some View { MuscleLoadMap(load: Self.load(workout)) }

    static func load(_ w: Workout) -> [Muscle: Double] {
        var out: [Muscle: Double] = [:]
        for e in w.orderedBlocks.flatMap(\.orderedExercises) {
            guard let ex = e.exercise else { continue }
            let sets = Double(e.orderedSets.filter { $0.status == .completed && $0.kind == .working }.count)
            guard sets > 0 else { continue }
            var best: [Muscle: Double] = [:]
            for (names, weight) in [(ex.primaryMuscles, 1.0), (ex.secondaryMuscles, 0.5), (ex.tertiaryMuscles, 0.25)] {
                for m in names.compactMap(Muscle.init(rawValue:)) { best[m] = max(best[m] ?? 0, weight) }
            }
            for (m, weight) in best { out[m, default: 0] += sets * weight }
        }
        return out
    }
}

/// Muscles on the front and back figures, darker for more load.
struct MuscleLoadMap: View {
    let load: [Muscle: Double]

    var body: some View {
        let most = load.values.max() ?? 1
        HStack(spacing: 16) {
            ForEach([BodyMap.Side.front, .back], id: \.self) { side in
                BodyMap(side: side, freshness: [:], colour: { m in
                    load[m].map { Color.accentColor.opacity(0.25 + 0.75 * $0 / most) } ?? Color.gray.opacity(0.15)
                })
            }
        }
        .frame(height: 220).frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}
