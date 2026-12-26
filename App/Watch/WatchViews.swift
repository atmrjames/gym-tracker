import SwiftUI
import WatchKit

struct WatchRootView: View {
    @State private var workout = WatchWorkout.shared
    @State private var page = 1
    private static let built = Bundle.main.executableURL.flatMap {
        try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    var body: some View {
        if let until = workout.cooldownUntil {
            CooldownView(workout: workout, until: until)
        } else if let snapshot = workout.snapshot, !snapshot.ended {
            TabView(selection: $page) {
                // Left: End and the overview; middle: the set; right: Now Playing, as in the Workout app (James, 14 Dec).
                ControlsPage(workout: workout, snapshot: snapshot).tag(0)
                SetPage(workout: workout, snapshot: snapshot).tag(1)
                // The system's own player: see and control what's playing; the Digital Crown sets the volume.
                NowPlayingView().tag(2)
            }
            .tabViewStyle(.page)
        } else {
            VStack(spacing: 8) {
                BarbellLogo(height: 24)
                Text(workout.running ? "Connecting to your iPhone…" : "Start a workout on your iPhone and it opens here.")
                    .multilineTextAlignment(.center).font(.footnote)
                if let problem = workout.problem { Text(problem).font(.caption2).foregroundStyle(.orange) }
                // Which build is on the Watch, as Settings shows it on the iPhone (James, 17 Dec).
                if let built = Self.built {
                    Text("Build " + built.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Like the Workout app's left page: end the workout (with its session effort), from anywhere.
struct ControlsPage: View {
    let workout: WatchWorkout
    let snapshot: WatchSnapshot

    /// Apple Fitness's effort labels.
    static func label(_ n: Int) -> String {
        switch n { case ...3: "Easy"; case 4...6: "Moderate"; case 7...8: "Hard"; default: "All out" }
    }
    @State private var confirming = false
    @State private var askingEffort = false
    @State private var effort = 7

    var body: some View {
        List {
            Section {
                // Heart rate above the time, and the time with when it should finish (James, 20 Dec).
                HStack {
                    if let hr = workout.heartRate { Label("\(Int(hr))", systemImage: "heart.fill").foregroundStyle(.red) }
                    Spacer(minLength: 4)
                    if let kcal = workout.calories { Label("\(Int(kcal.rounded()))", systemImage: "flame.fill").foregroundStyle(.orange) }
                }
                .font(.title3.monospacedDigit())
                VStack(alignment: .leading, spacing: 0) {
                    WorkoutClock(snapshot: snapshot).font(.title2.monospacedDigit().bold())
                    if let f = snapshot.finishAt {
                        Text("done ~" + f.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                // Pause and resume beside End, as in the Workout app (James, 14 Dec).
                if snapshot.paused == true {
                    Button { workout.resume() } label: { Label("Resume", systemImage: "play.fill") }.tint(.green)
                } else {
                    Button { workout.pause() } label: { Label("Pause", systemImage: "pause.fill") }.tint(.yellow)
                }
                Button(role: .destructive) { confirming = true } label: { Label("End workout", systemImage: "xmark") }
                    .tint(.red)
            }
            UpNextPage.sections(snapshot)
            // Which build is on the Watch, as in the iPhone's Settings (James, 15 Dec).
            let built = Bundle.main.executableURL.flatMap {
                try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
            Text("Build " + (built?.formatted(date: .abbreviated, time: .shortened) ?? "–")).font(.caption2).foregroundStyle(.secondary)
        }
        .confirmationDialog("End the workout?", isPresented: $confirming) {
            Button("End workout", role: .destructive) { askingEffort = true }
            Button("Keep going", role: .cancel) {}
        }
        .sheet(isPresented: $askingEffort) {
            VStack {
                Text("How hard was it?").font(.headline)
                Picker("Effort", selection: $effort) {
                    ForEach(1...10, id: \.self) { n in Text("\(n) · \(Self.label(n))").tag(n) }
                }
                    .pickerStyle(.wheel).frame(height: 60)
                Button("Save") { askingEffort = false; workout.end(rpe: Double(effort)) }.tint(.green)
                Button("Skip") { askingEffort = false; workout.end(rpe: nil) }.font(.footnote)
            }
        }
    }
}

struct SetPage: View {
    let workout: WatchWorkout
    let snapshot: WatchSnapshot
    /// Moved on when the rest ends, so the page switches from the countdown to the next set by itself.
    @State private var now = Date.now

    var body: some View {
        page
            .task(id: snapshot.restEnds) {
                now = .now
                guard let ends = snapshot.restEnds, ends > .now else { return }
                try? await Task.sleep(for: .seconds(ends.timeIntervalSinceNow))
                guard !Task.isCancelled else { return }
                now = .now
                WKInterfaceDevice.current().play(.notification)   // rest done
            }
    }

    @ViewBuilder private var page: some View {
        if snapshot.paused == true {
            VStack(spacing: 8) {
                Image(systemName: "pause.circle.fill").font(.largeTitle).foregroundStyle(.yellow)
                Text("Paused").font(.headline)
                Button { workout.resume() } label: { Label("Resume", systemImage: "play.fill") }
                    .tint(.green).handGestureShortcut(.primaryAction)
            }
        } else if let c = snapshot.countdown, c.ends > now, snapshot.next?.id == c.set {
            CountdownPage(workout: workout, countdown: c, name: snapshot.next?.exercise ?? "",
                          level: snapshot.next?.level)
        } else if let r = snapshot.rir {
            RIRPage(workout: workout, rir: r, restEnds: snapshot.restEnds)
        } else if let r = snapshot.rated, workout.ratedHere == r.set, snapshot.restEnds.map({ $0 > now }) ?? true {
            // Its RIR is in: the quick notes stay until Done or the end of the rest (James, 24 Dec).
            RIRPage(workout: workout, rir: r, restEnds: snapshot.restEnds)
        } else if let ends = snapshot.restEnds, ends > now {
            RestView(workout: workout, ends: ends, next: snapshot.next)
        } else if let set = snapshot.next {
            LogSetView(workout: workout, set: set).id(set.id)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(.green)
                Text("All sets done. Swipe right to end.").font(.footnote).multilineTextAlignment(.center)
            }
        }
    }
}

struct RestView: View {
    let workout: WatchWorkout
    let ends: Date
    let next: WatchSet?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 4) {
                // Plainly the rest (James, 20 Dec: the workout time beside "Rest" read as the rest): REST and its
                // timer in indigo, the heart rate with the workout time under it on the right.
                HStack(alignment: .top, spacing: 4) {
                    Label("REST", systemImage: "timer").font(.caption.bold()).foregroundStyle(.indigo)
                    Spacer()
                    HRAndClock(workout: workout)
                }
                if context.date < ends {
                    Text(timerInterval: context.date...ends, countsDown: true, showsHours: false)
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.indigo)
                }
                if let next {
                    VStack(spacing: 0) {
                        Text(next.exercise).font(.footnote.bold()).lineLimit(1)
                        Text(Self.values(next)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                HStack {
                    Button("+10 s") { workout.addRest() }
                    // Double tap skips the rest (James, 14 Dec).
                    Button("Skip") { workout.skipRest() }.handGestureShortcut(.primaryAction)
                }
                .font(.footnote)
            }
        }
    }

    /// "12 reps × 100 kg · Set 2 of 4"
    static func values(_ s: WatchSet) -> String {
        var v: [String] = []
        if s.timed { v.append("\(Int(s.seconds ?? 0)) s") }
        else {
            if let r = s.reps { v.append("\(r) reps") }
            if let kg = s.kg { v.append(LogSetView.kg(kg)) }
        }
        return v.joined(separator: " × ") + " · " + s.label
    }
}

/// The set to do: tap reps or kg to choose which, adjust with − and +, then Log. No Digital Crown: gloves turned it
/// mid-set and changed the reps (James, 14 Dec).
struct LogSetView: View {
    let workout: WatchWorkout
    let set: WatchSet
    @State private var reps = 0.0
    @State private var kgIndex = 0.0
    @State private var seconds = 0.0
    @State private var editingKg = false
    /// − and + show only once reps, kg or seconds is tapped; tap it again to hide them (James, 14 Dec).
    @State private var stepping = false

    private var loads: [Double] {
        self.set.loads.isEmpty ? stride(from: 0, through: 300, by: 0.5).map { $0 } : set.loads
    }
    private var kg: Double? { self.set.kg == nil && set.loads.isEmpty ? nil : loads[min(max(Int(kgIndex.rounded()), 0), loads.count - 1)] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let symbol = set.symbol { Image(systemName: symbol).foregroundStyle(.tint) }
                    Text(set.exercise).font(.headline).lineLimit(2)
                    Spacer(minLength: 2)
                    HRAndClock(workout: workout)
                }
                Text(set.label + " · " + set.target).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                HStack {
                    if set.timed {
                        value("\(Int(seconds)) s", selected: stepping).onTapGesture { stepping.toggle() }
                    } else {
                        value("\(Int(reps)) reps", selected: stepping && !editingKg).onTapGesture { tap(kg: false) }
                        if let kg { value(Self.kg(kg), selected: stepping && editingKg).onTapGesture { tap(kg: true) } }
                    }
                }
                if stepping {
                    HStack {
                        Button { nudge(-1) } label: { Image(systemName: "minus") }
                        Button { nudge(1) } label: { Image(systemName: "plus") }
                    }
                }
                if set.timed && set.countdown != false {
                    // The countdown runs on the iPhone and shows on both (James, 15 Dec).
                    Button { workout.startCountdown(set) } label: { Label("Start timer", systemImage: "stopwatch.fill") }
                        .tint(.orange)
                }
                HStack {
                    Button { workout.log(set, reps: set.timed ? nil : Int(reps), kg: set.timed ? nil : kg, seconds: set.timed ? seconds : nil) }
                        label: { Label("Log", systemImage: "checkmark") }
                        // Double tap (finger and thumb) logs the set; deliberate enough not to fire mid-lift.
                        .handGestureShortcut(.primaryAction)
                        .tint(.green)
                    Button { workout.skip(set) } label: { Image(systemName: "forward.end") }.frame(width: 44)
                }
            }
        }
        .onAppear {
            reps = Double(set.reps ?? 0)
            seconds = (set.seconds ?? 60).rounded()
            if let target = set.kg { kgIndex = Double(loads.enumerated().min { abs($0.element - target) < abs($1.element - target) }?.offset ?? 0) }
        }
    }

    private func tap(kg: Bool) {
        if stepping && editingKg == kg { stepping = false } else { editingKg = kg; stepping = true }
    }

    /// One step of the chosen value: 5 s, the next available load, or one rep.
    private func nudge(_ step: Double) {
        if self.set.timed { seconds = min(max(seconds + step * 5, 0), 3600) }
        else if editingKg { kgIndex = min(max(kgIndex.rounded() + step, 0), Double(loads.count - 1)) }
        else { reps = min(max(reps + step, 0), 100) }
    }

    private func value(_ text: String, selected: Bool) -> some View {
        Text(text).font(.title3.monospacedDigit().bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(selected ? Color.green.opacity(0.3) : .clear, in: .rect(cornerRadius: 6))
    }

    static func kg(_ v: Double) -> String { (v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)) + " kg" }
}

enum UpNextPage {
    @MainActor static func sections(_ snapshot: WatchSnapshot) -> some View {
        Group {
            Section("\(snapshot.done) of \(snapshot.sets.filter { $0.status != .skipped }.count) done") {
                ForEach(snapshot.sets.filter { $0.status == .planned }.prefix(8)) { s in
                    VStack(alignment: .leading) {
                        Text(s.exercise).font(.footnote).lineLimit(1)
                        Text(s.label + " · " + s.target).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }
}

/// The workout's running time, as the iPhone counts it (pauses left out); still while paused (James, 15 Dec).
struct WorkoutClock: View {
    let snapshot: WatchSnapshot
    var body: some View {
        if let frozen = snapshot.pausedElapsed {
            time(frozen)
        } else {
            // Its own width: a timer Text takes all it can and squeezes the exercise name beside it.
            let start = snapshot.clockStart ?? snapshot.startedAt
            TimelineView(.periodic(from: start, by: 1)) { t in time(max(0, t.date.timeIntervalSince(start))) }
        }
    }

    private func time(_ s: Double) -> some View {
        Text(Duration.seconds(s.rounded(.down)).formatted(.time(pattern: s >= 3600 ? .hourMinuteSecond : .minuteSecond))).fixedSize()
    }
}

/// Heart rate, then calories, then the workout time, for the right of a page (James, 20 and 26 Dec).
struct HRAndClock: View {
    let workout: WatchWorkout
    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if let hr = workout.heartRate {
                Label("\(Int(hr))", systemImage: "heart.fill").font(.caption.monospacedDigit()).foregroundStyle(.red)
            }
            if let kcal = workout.calories {
                Label("\(Int(kcal.rounded()))", systemImage: "flame.fill").font(.caption2.monospacedDigit()).foregroundStyle(.orange)
                    .accessibilityLabel("\(Int(kcal.rounded())) active calories")
            }
            if let s = workout.snapshot {
                WorkoutClock(snapshot: s).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .fixedSize()
    }
}

/// A timed set counting down (started on either device): 3, 2, 1, then the time left, with Log and Discard.
struct CountdownPage: View {
    let workout: WatchWorkout
    let countdown: WatchCountdown
    let name: String
    /// A bike section's level and cadence to aim for (James, 26 Dec).
    var level: String? = nil

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let now = context.date
            VStack(spacing: 6) {
                HStack(alignment: .top) {
                    Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 2)
                    HRAndClock(workout: workout)   // heart rate during the hold too (James, 20 Dec)
                }
                Group {
                    if now < countdown.starts {
                        Text("\(Int(countdown.starts.timeIntervalSince(now).rounded(.up)))")
                            .font(.system(size: 50, weight: .heavy, design: .rounded).monospacedDigit())
                    } else {
                        // A fixed range and a fixed frame: counting from `now` made it jump about when the screen
                        // dimmed near the end (James, 20 Dec).
                        Text(timerInterval: countdown.starts...countdown.ends, countsDown: true, showsHours: false)
                            .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                    }
                }
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, minHeight: 56)
                .contentTransition(.identity)
                if let level { Text(level).font(.footnote.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8) }
                HStack {
                    Button("Discard") { workout.stopCountdown(log: false) }
                    Button("Log") { workout.stopCountdown(log: true) }.tint(.green).handGestureShortcut(.primaryAction)
                }
            }
        }
    }
}

/// RIR for the exercise just finished, then optional quick notes (James, 14 and 17 Dec: full logging on the Watch).
/// The rest keeps counting on top.
struct RIRPage: View {
    let workout: WatchWorkout
    let rir: WatchRIR
    let restEnds: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let restEnds, restEnds > .now {
                    Text(timerInterval: Date.now...restEnds, countsDown: true).font(.caption.monospacedDigit()).foregroundStyle(.indigo)
                }
                Text("RIR · \(rir.exercise)").font(.headline).lineLimit(2)
                HStack(spacing: 4) {
                    ForEach(0...4, id: \.self) { n in
                        // Tap the one picked again to clear it.
                        let chosen = rir.value == n
                        Button(n == 4 ? "4+" : "\(n)") { workout.setRIR(rir.set, chosen ? nil : n) }
                            .font(.body.bold().monospacedDigit())
                            .buttonStyle(.bordered).tint(rir.value == nil || chosen ? .green : .gray)
                    }
                }
                ForEach(rir.tags, id: \.self) { tag in
                    let on = rir.chosenTags.contains(tag)
                    Button { workout.toggleTag(rir.set, tag) } label: {
                        Label(tag, systemImage: on ? "checkmark.circle.fill" : "circle").font(.footnote)
                    }
                    .tint(on ? .green : .gray)
                }
                if rir.value != nil {
                    Button("Done") { workout.closeNotes() }.tint(.green).handGestureShortcut(.primaryAction)
                }
            }
        }
    }
}

/// The 3 minutes after a workout: still measuring heart rate for the post-workout heart rate (James, 20 Dec).
struct CooldownView: View {
    let workout: WatchWorkout
    let until: Date
    var body: some View {
        VStack(spacing: 6) {
            Text("Workout saved").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            // Always whole: with the heart rate and the time on lines of their own there was no room left for its second
            // line, and it was cut short (James, 26 Dec).
            Text("Recording recovery heart rate").font(.headline).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if let hr = workout.heartRate {
                    Label("\(Int(hr))", systemImage: "heart.fill").font(.title3.monospacedDigit()).foregroundStyle(.red).fixedSize()
                }
                // A timer Text takes all the width it can.
                Text(timerInterval: Date.now...max(.now, until), countsDown: true, showsHours: false)
                    .font(.title3.monospacedDigit()).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 60)
            }
            Button("Done") { workout.finishCooldown() }.handGestureShortcut(.primaryAction)
        }
    }
}
