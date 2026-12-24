import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers
import GymCore
import GymStore

/// Settings (was the Data tab; James, 12 Dec): opened from Home. The exercise library and the gym's equipment
/// moved to their own Library button on Home (James, 18 Dec).
struct DataView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var model = ImportModel()
    @State private var picking: Picking = .fitbod
    @State private var showPicker = false
    @State private var counts = (workouts: 0, sets: 0, exercises: 0)
    @State private var exportMessage: String?
    @State private var creating: ExportFile?
    @State private var showCreator = false

    enum Page: String, Hashable { case exercises, equipment, gyms }
    enum Picking: Hashable { case fitbod, library, restore, export(ExportFile), contextLog }
    @State private var pendingRestore: Backup?
    /// Settings' own stack. A page is pushed only from the top: taps that queued up while the sheet was busy
    /// opened Exercises twice (James, 12 Dec).
    @State private var path = NavigationPath()
    @State private var activity = ActivityLog.shared
    @AppStorage("workout.askRIR") private var askRIR = true
    @AppStorage("shortcut.start") private var startShortcut = ""
    @AppStorage("stretches.auto") private var autoStretches = true
    @State private var backfilling = false
    @State private var backfillReport: String?
    @AppStorage("shortcut.end") private var endShortcut = ""

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    LabeledContent("Workouts", value: "\(counts.workouts)")
                    LabeledContent("Sets", value: "\(counts.sets)")
                    LabeledContent("Exercises", value: "\(counts.exercises)")
                }
                Section {
                    Button("Import FitBod history (WorkoutExport.csv)") { picking = .fitbod; showPicker = true }
                    Button("Import exercise library (GymApp_Library_v1.csv)") { picking = .library; showPicker = true }
                    Button("Restore from backup (GymApp_Backup.json)") { picking = .restore; showPicker = true }
                    if let progress = model.progress { ProgressView(value: progress) }
                    if let status = model.status { Text(status).font(.callout) }
                    ForEach(model.issues, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                } footer: {
                    Text("Importing again is safe: nothing is duplicated, and corrected FitBod sets update in place.")
                }
                .disabled(model.progress != nil)
                ExportsSection(pick: { picking = $0; showPicker = true }, message: $exportMessage,
                               create: { creating = $0; showCreator = true })
                Section {
                    if activity.healthConnected {
                        LabeledContent("Workouts from Health, last year", value: "\(activity.health.count)")
                        Button("Stop reading Apple Health") { activity.disconnectHealth() }
                    } else {
                        Button("Connect Apple Health") { Task { await activity.connectHealth() } }
                    }
                    if let problem = activity.healthProblem { Text(problem).font(.caption).foregroundStyle(.orange) }
                    Button {
                        backfilling = true
                        Task {
                            backfillReport = await HealthWorkout.backfill(context, full: true)?.text ?? "Connect Apple Health first."
                            backfilling = false
                        }
                    } label: {
                        HStack {
                            Label("Fill effort and weather from Apple Health", systemImage: "arrow.down.heart")
                            if backfilling { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(backfilling)
                    if let backfillReport { Text(backfillReport).font(.caption).foregroundStyle(.secondary) }
                } header: {
                    Text("Apple Health")
                } footer: {
                    Text("Gym workouts are saved to Health with their effort score, and finished workouts without an effort or weather take them from the matching workout in Apple Health (as Fitness shows them). Runs, swims, football, long walks and other workouts count towards the 3-on/1-off cycle and go in the context pack. If something is missing, check Settings > Health > Data Access > Gym.")
                }
                ClaudeSection()
                MotionSection()
                PlanReminderSection()
                Section {
                    Toggle(isOn: $autoStretches) { Label("Add warm-up stretches to plans", systemImage: "figure.flexibility") }
                } footer: {
                    Text("Picked for the day's muscles, in front of a plan that has no warm-up of its own. Add more from a workout's ⋯ menu.")
                }
                Section {
                    Toggle(isOn: $askRIR) { Label("Ask for RIR and quick notes", systemImage: "gauge.with.dots.needle.50percent") }
                } footer: {
                    Text("After each exercise, the floating bar, full screen and Watch ask how many reps were left. Off, or Skip on the question, and you can still give it in the workout's list.")
                }
                AirPodsSection()
                Section {
                    TextField("Shortcut to run at the start", text: $startShortcut)
                    TextField("Shortcut to run at the end", text: $endShortcut)
                } header: {
                    Text("Shortcuts")
                } footer: {
                    Text("The exact name of a shortcut in the Shortcuts app. It runs when you start or end a workout on the iPhone, then Shortcuts comes back here. The app's own actions (Start workout, End workout, Get cycle status, Get last workout summary, Import plan) are in Shortcuts under Gym.")
                }
                Section {
                    // When this copy of the app was built, to tell which build is installed (James, 14 Dec).
                    let built = Bundle.main.executableURL.flatMap {
                        try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                    }
                    LabeledContent("Build", value: built?.formatted(date: .abbreviated, time: .shortened) ?? "–")
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .exercises: LibraryView()
                case .equipment: EquipmentListView()
                case .gyms: GymsView()
                }
            }
            .navigationDestination(for: GymEquipment.self) { EquipmentDetailView(item: $0) }
            .navigationDestination(for: Exercise.self) { ExerciseDetailView(exercise: $0) }
            .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
            .alert("Restore this backup?", isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
                   presenting: pendingRestore) { backup in
                Button("Restore") {
                    Task {
                        await model.restore(backup, container: context.container)
                        refreshCounts()
                        Exporter.shared.schedule()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { backup in
                Text("Backup from \(backup.exportedAt.formatted(date: .abbreviated, time: .shortened)): \(backup.workouts.count) workouts, "
                     + "\(backup.library.count) exercises. Missing ones are added and changed ones updated; nothing here is deleted.")
            }
            .fileExporter(isPresented: $showCreator, document: TextFile(text: creating.map(ExportsSection.starter) ?? ""),
                          contentType: creating?.contentType ?? .plainText, defaultFilename: creating?.fileName) { result in
                guard let file = creating else { return }
                switch result {
                case .success(let url): exportMessage = Exporter.shared.choose(file, url: url, created: true)
                case .failure(let error): exportMessage = "Couldn't create \(file.fileName): \(error.localizedDescription)"
                }
            }
            .task { refreshCounts() }
            // The picker's binding is cleared before this runs, so the button's choice is kept in `picking`.
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.commaSeparatedText, .plainText, .text, .item]) { result in
                let kind = picking
                guard case .success(let url) = result else { return }
                switch kind {
                case .export(let file): exportMessage = Exporter.shared.choose(file, url: url)
                case .contextLog: exportMessage = Exporter.shared.chooseContextLog(url)
                case .restore: pendingRestore = model.readBackup(from: url)
                case .fitbod, .library:
                    Task {
                        if kind == .fitbod {
                            await model.importFitBod(from: url, container: context.container)
                        } else {
                            model.importLibrary(from: url, context: context)
                        }
                        refreshCounts()
                        Exporter.shared.schedule()
                    }
                }
            }
        }
    }


    private func refreshCounts() {
        counts = ((try? context.fetchCount(FetchDescriptor<Workout>())) ?? 0,
                  (try? context.fetchCount(FetchDescriptor<WorkoutSet>())) ?? 0,
                  (try? context.fetchCount(FetchDescriptor<Exercise>())) ?? 0)
    }
}

/// The exercises and the gym's equipment, from the Library button on Home (James, 18 Dec: out of Settings).
struct LibraryHome: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()
    /// One view with a switch between the two lists (James, 18 Dec).
    @AppStorage("library.tab") private var tab = DataView.Page.exercises

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch tab {
                case .exercises: LibraryView()
                case .equipment: EquipmentListView()
                case .gyms: GymsView()  // third tab (James, 20 Dec)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Library", selection: $tab) {
                    Text("Exercises").tag(DataView.Page.exercises)
                    Text("Equipment").tag(DataView.Page.equipment)
                    Text("Gyms").tag(DataView.Page.gyms)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal).padding(.bottom, 8)
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: GymEquipment.self) { EquipmentDetailView(item: $0) }
            .navigationDestination(for: Exercise.self) { ExerciseDetailView(exercise: $0) }
            .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        }
    }
}

/// AirPods head gestures (see HeadGestures).
struct AirPodsSection: View {
    @State private var gestures = HeadGestures.shared
    @AppStorage("voice.off") private var voiceOff = false
    @AppStorage(HeadGestures.voiceKey) private var voiceID = ""
    @AppStorage(HeadGestures.volumeKey) private var volume = HeadGestures.defaultVolume

    var body: some View {
        Section {
            Toggle(isOn: $gestures.enabled) { Label("Nod to log a set", systemImage: "airpods.pro") }
            Toggle(isOn: Binding(get: { !voiceOff }, set: { voiceOff = !$0 })) {
                Label("Spoken confirmation", systemImage: "speaker.wave.2")
            }
            if !voiceOff {
                // The best installed voice unless one is picked (James, 18 Dec).
                Picker(selection: $voiceID) {
                    Text("Best available" + (HeadGestures.voices.first.map { " (\($0.name))" } ?? "")).tag("")
                    ForEach(HeadGestures.voices, id: \.identifier) { v in
                        Text(v.name + (v.quality == .premium ? " · Premium" : v.quality == .enhanced ? " · Enhanced" : "") + " · " + v.language).tag(v.identifier)
                    }
                } label: { Label("Voice", systemImage: "person.wave.2") }
                .onChange(of: voiceID) { gestures.preview() }
                // How loud, against music that dips while it speaks (James, 24 Dec: it was very loud).
                Slider(value: $volume, in: 0.1...1, step: 0.1) { Text("Voice volume") }
                    minimumValueLabel: { Image(systemName: "speaker.fill") } maximumValueLabel: { Image(systemName: "speaker.wave.3.fill") }
                    onEditingChanged: { if !$0 { gestures.preview() } }
                Button("Hear it", systemImage: "play.circle") { gestures.preview() }
            }
            if gestures.enabled {
                if gestures.listening {
                    LabeledContent("AirPods", value: gestures.connected ? "Listening" : "Not connected")
                } else {
                    Text("Starts listening when a workout starts.").font(.caption).foregroundStyle(.secondary)
                }
                if let last = gestures.lastEvent { Text(last).font(.caption).foregroundStyle(.secondary) }
            }
            if let blocked = gestures.blocked {
                Text(blocked).font(.caption).foregroundStyle(.orange)
            } else if gestures.testing {
                LabeledContent("AirPods", value: gestures.connected ? "Connected" : "Waiting for AirPods…")
                LabeledContent("Head", value: String(format: "tilt %+.0f°, turn %+.0f°", gestures.pitchDegrees, gestures.yawDegrees))
                    .monospacedDigit()
                LabeledContent("Heard", value: "\(gestures.heard.nods) nods, \(gestures.heard.shakes) shakes")
                Button("Stop test", systemImage: "stop.circle") { gestures.setTesting(false) }
            } else {
                Button("Test nod and shake", systemImage: "airpods.pro") { gestures.setTesting(true) }
            }
        } header: {
            Text("AirPods")
        } footer: {
            Text("During a workout, nod twice to log the next set at its target, and shake your head within 10 seconds to undo it. You'll hear what was logged. For a more natural voice, download a Premium or Enhanced one in Settings › Accessibility › Spoken Content › Voices › English. Needs AirPods Pro, AirPods Max or AirPods 3 or later. The test says \"Nod\" or \"Shake\" when it hears one; if the head angles move but nothing is heard, the gesture needs tuning.")
                .onDisappear { gestures.setTesting(false) }
        }
    }
}

/// When to be nudged to plan (James, 15 Dec: the time is set here).
struct PlanReminderSection: View {
    @AppStorage(PlanReminder.enabledKey) private var on = true
    @AppStorage(PlanReminder.timeKey) private var minutes = PlanReminder.defaultMinutes

    var body: some View {
        Section {
            Toggle(isOn: $on) { Label("Remind me to plan", systemImage: "calendar.badge.clock") }
            if on {
                DatePicker("Time", selection: Binding(
                    get: { Calendar.current.date(byAdding: .minute, value: minutes, to: Calendar.current.startOfDay(for: .now))! },
                    set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes = (c.hour ?? 20) * 60 + (c.minute ?? 0) }),
                           displayedComponents: .hourAndMinute)
            }
        } header: { Text("Planning") } footer: {
            Text("A notification when nothing's planned for the next four days, or the day before has nothing logged or planned.")
        }
        .onChange(of: on) { PlanReminder.reschedule() }
        .onChange(of: minutes) { PlanReminder.reschedule() }
    }
}

/// The Watch's motion recordings (James, 15 Dec: collect now, use later).
struct MotionSection: View {
    @State private var count = 0
    @State private var bytes = 0
    @State private var confirmDelete = false

    var body: some View {
        Section {
            LabeledContent("Recordings", value: count == 0 ? "None yet" : "\(count), \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))")
            if count > 0 {
                ShareLink(items: MotionFiles.files) { Label("Export recordings", systemImage: "square.and.arrow.up") }
                Button("Delete recordings", role: .destructive) { confirmDelete = true }
                    .confirmationDialog("Delete all Watch motion recordings?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { MotionFiles.deleteAll(); load() }
                    }
            }
        } header: { Text("Watch motion") } footer: {
            Text("The Watch records its movement during each workout and sends it here afterwards, about 7 MB an hour. It isn't used for anything yet; it's being collected to detect sets, reps, rests and tempo later.")
        }
        .onAppear(perform: load)
    }

    private func load() { let f = MotionFiles.files; count = f.count; bytes = MotionFiles.bytes }
}
