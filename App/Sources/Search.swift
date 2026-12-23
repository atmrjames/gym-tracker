import AppIntents
import CoreSpotlight
import SwiftData
import SwiftUI
import GymCore
import GymStore

// Search across exercises and workouts: the search screen, and the same things handed to Spotlight and Siri
// (James, 23 Dec).

struct SearchRequest: Identifiable {
    let id = UUID()
    var text = ""
}

/// The exercises and finished workouts as plain values, read in the background.
struct SearchCatalogue: Sendable {
    struct ExerciseHit: Sendable, Identifiable {
        var id: UUID
        var name: String
        var aliases: [String]
        var muscles: String
        /// Finished workouts it was done in, and the latest.
        var count = 0
        var last: Date?
    }
    struct WorkoutHit: Sendable, Identifiable {
        var id: UUID
        /// Its own name; empty for FitBod history, which has none.
        var name: String
        var date: Date
        var exercises: [String]
        /// Those exercises' other names, so a search by one finds the workout too.
        var otherNames: [String] = []
        var title: String { name.isEmpty ? exercises.prefix(3).joined(separator: ", ") : name }
    }
    /// Most done first.
    var exercises: [ExerciseHit] = []
    /// Newest first.
    var workouts: [WorkoutHit] = []

    /// Flat fetches, then to-one links between rows already loaded (see ActivityBuilder.build).
    @Sendable static func build(_ context: ModelContext) throws -> SearchCatalogue {
        let all = try context.fetch(FetchDescriptor<Exercise>())
        let workouts = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "completed" }))
        _ = try context.fetch(FetchDescriptor<WorkoutBlock>())
        _ = try context.fetch(FetchDescriptor<WorkoutExercise>())
        let sets = try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.statusRaw == "completed" }))

        struct Use { var block: Int; var order: Int; var name: String; var aliases: [String] }
        var seen = Set<PersistentIdentifier>()
        var uses: [PersistentIdentifier: [Use]] = [:]
        var doneIn: [PersistentIdentifier: [PersistentIdentifier: Date]] = [:]
        for s in sets {
            guard let e = s.workoutExercise, seen.insert(e.persistentModelID).inserted, let b = e.block, let w = b.workout,
                  w.statusRaw == WorkoutStatus.completed.rawValue else { continue }
            uses[w.persistentModelID, default: []].append(Use(block: b.order, order: e.order, name: e.exerciseName, aliases: e.exercise?.aliases ?? []))
            if let x = e.exercise, let d = w.startedAt { doneIn[x.persistentModelID, default: [:]][w.persistentModelID] = d }
        }
        var out = SearchCatalogue()
        out.exercises = all.map { x in
            let done = doneIn[x.persistentModelID] ?? [:]
            return ExerciseHit(id: x.uid, name: x.name, aliases: x.aliases, muscles: Fmt.muscles(x.primaryMuscles),
                               count: done.count, last: done.values.max())
        }.sorted { ($1.count, $0.name) < ($0.count, $1.name) }
        out.workouts = workouts.compactMap { w in
            guard let date = w.startedAt else { return nil }
            let used = uses[w.persistentModelID] ?? []
            var names: [String] = []
            for u in used.sorted(by: { ($0.block, $0.order) < ($1.block, $1.order) })
            where !names.contains(u.name) { names.append(u.name) }
            let name = w.sourceRaw == WorkoutSource.fitbod.rawValue ? "" : w.name
            guard !(name.isEmpty && names.isEmpty) else { return nil }
            return WorkoutHit(id: w.uid, name: name, date: date, exercises: names, otherNames: Array(Set(used.flatMap(\.aliases))))
        }.sorted { $0.date > $1.date }
        return out
    }

    func exercises(matching text: String) -> [ExerciseHit] {
        ExerciseSearch.ranked(text, exercises, name: \.name, aliases: \.aliases)
    }

    func workouts(matching text: String) -> [WorkoutHit] {
        WorkoutSearch.find(text, in: workouts, calendar: .current, name: \.name,
                           exercises: { $0.exercises + $0.otherNames }, date: \.date)
    }

    @MainActor static func exercise(_ uid: UUID, _ context: ModelContext) -> Exercise? {
        var d = FetchDescriptor<Exercise>(predicate: #Predicate { $0.uid == uid })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }
}

/// Keeps Spotlight and Siri's exercise names in step with the store. Only what changed since last time is sent.
@MainActor
final class SearchIndex {
    static let shared = SearchIndex()
    private static let index = "Gym"
    private static let sentKey = "search.sent"
    private var pending: Task<Void, Never>?
    private var cached: (key: String, catalogue: SearchCatalogue)?

    /// Read again only when workouts changed, or anything did that calls for an export (a renamed exercise).
    func catalogue() async throws -> SearchCatalogue {
        guard let container = AppStore.container else { throw GymActions.Failure.noStore }
        let key = try await Background.run(container, ActivityBuilder.key)
        if let cached, cached.key == key { return cached.catalogue }
        let built = try await Background.run(container, SearchCatalogue.build)
        cached = (key, built)
        return built
    }

    /// Some seconds after the last change, and not during a workout: ending one calls this again.
    func schedule() {
        cached = nil
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let context = AppStore.container?.mainContext, GymActions.active(context) == nil else { return }
            try? await send()
        }
    }

    /// `all` sends everything again, when Spotlight has lost its index and asks.
    func send(all: Bool = false) async throws {
        let c = try await catalogue()
        let exercises = c.exercises.map(ExerciseEntity.init), workouts = c.workouts.map(WorkoutEntity.init)
        let before = all ? [:] : (UserDefaults.standard.dictionary(forKey: Self.sentKey) as? [String: Int] ?? [:])
        var now: [String: Int] = [:]
        for e in exercises { now["e" + e.id.uuidString] = Self.print(e.fingerprint) }
        for w in workouts { now["w" + w.id.uuidString] = Self.print(w.fingerprint) }
        guard now != before else { return }

        let index = CSSearchableIndex(name: Self.index)
        let newExercises = exercises.filter { now["e" + $0.id.uuidString] != before["e" + $0.id.uuidString] }
        let newWorkouts = workouts.filter { now["w" + $0.id.uuidString] != before["w" + $0.id.uuidString] }
        let gone = before.keys.filter { now[$0] == nil }
        func ids(_ prefix: String) -> [UUID] { gone.filter { $0.hasPrefix(prefix) }.compactMap { UUID(uuidString: String($0.dropFirst())) } }
        if !newExercises.isEmpty { try await index.indexAppEntities(newExercises) }
        if !newWorkouts.isEmpty { try await index.indexAppEntities(newWorkouts) }
        if !ids("e").isEmpty { try await index.deleteAppEntities(identifiedBy: ids("e"), ofType: ExerciseEntity.self) }
        if !ids("w").isEmpty { try await index.deleteAppEntities(identifiedBy: ids("w"), ofType: WorkoutEntity.self) }
        UserDefaults.standard.set(now, forKey: Self.sentKey)
        // The names Siri listens for in "What did I last do for …".
        if !newExercises.isEmpty || !ids("e").isEmpty { GymShortcuts.updateAppShortcutParameters() }
    }

    /// FNV-1a: String.hashValue differs on every launch.
    private static func print(_ s: String) -> Int {
        Int(truncatingIfNeeded: s.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 })
    }
}

// MARK: Entities

struct ExerciseEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Exercise"
    static let defaultQuery = ExerciseQuery()

    let id: UUID
    let name: String
    let aliases: [String]
    let muscles: String

    init(_ hit: SearchCatalogue.ExerciseHit) { id = hit.id; name = hit.name; aliases = hit.aliases; muscles = hit.muscles }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(muscles)", image: .init(systemName: "dumbbell.fill"),
                              synonyms: aliases.map { "\($0)" })
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let a = defaultAttributeSet
        a.keywords = aliases + [muscles]
        a.contentDescription = muscles.isEmpty ? "Exercise" : "Exercise: \(muscles)"
        return a
    }

    var fingerprint: String { ([name, muscles] + aliases).joined(separator: "|") }
}

struct WorkoutEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Workout"
    static let defaultQuery = WorkoutQuery()

    let id: UUID
    let title: String
    let date: Date
    let exercises: [String]

    init(_ hit: SearchCatalogue.WorkoutHit) { id = hit.id; title = hit.title; date = hit.date; exercises = hit.exercises }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(date.formatted(date: .long, time: .omitted))",
                              image: .init(systemName: "figure.strengthtraining.traditional"))
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let a = defaultAttributeSet
        a.keywords = exercises
        a.contentDescription = exercises.joined(separator: ", ")
        a.contentCreationDate = date
        return a
    }

    var fingerprint: String { ([title, String(Int(date.timeIntervalSince1970))] + exercises).joined(separator: "|") }
}

struct ExerciseQuery: EntityStringQuery, IndexedEntityQuery {
    @MainActor func entities(for identifiers: [UUID]) async throws -> [ExerciseEntity] {
        try await SearchIndex.shared.catalogue().exercises.filter { identifiers.contains($0.id) }.map(ExerciseEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [ExerciseEntity] {
        try await SearchIndex.shared.catalogue().exercises(matching: string).map(ExerciseEntity.init)
    }

    /// The ones he's done, most often first: also the names Siri knows in the shortcut's phrases.
    @MainActor func suggestedEntities() async throws -> [ExerciseEntity] {
        try await SearchIndex.shared.catalogue().exercises.filter { $0.count > 0 }.prefix(300).map(ExerciseEntity.init)
    }

    func reindexEntities(for identifiers: [UUID], indexDescription: CSSearchableIndexDescription) async throws {
        try await SearchIndex.shared.send(all: true)
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        try await SearchIndex.shared.send(all: true)
    }
}

struct WorkoutQuery: EntityStringQuery, IndexedEntityQuery {
    @MainActor func entities(for identifiers: [UUID]) async throws -> [WorkoutEntity] {
        try await SearchIndex.shared.catalogue().workouts.filter { identifiers.contains($0.id) }.map(WorkoutEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [WorkoutEntity] {
        try await SearchIndex.shared.catalogue().workouts(matching: string).prefix(50).map(WorkoutEntity.init)
    }

    @MainActor func suggestedEntities() async throws -> [WorkoutEntity] {
        try await SearchIndex.shared.catalogue().workouts.prefix(20).map(WorkoutEntity.init)
    }

    func reindexEntities(for identifiers: [UUID], indexDescription: CSSearchableIndexDescription) async throws {
        try await SearchIndex.shared.send(all: true)
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        try await SearchIndex.shared.send(all: true)
    }
}

// MARK: Intents

/// "Search for lat pulldown in Gym": Siri's in-app search, opening the search screen with it filled in.
@AppIntent(schema: .system.searchInApp)
struct SearchGymIntent: ShowInAppSearchResultsIntent {
    static let searchScopes: [StringSearchScope] = [.general]

    var criteria: StringSearchCriteria

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.search = SearchRequest(text: criteria.term)
        return .result()
    }
}

/// Tapping an exercise in Spotlight, or asking Siri to open one.
@AppIntent(schema: .system.open)
struct OpenExerciseIntent: OpenIntent {
    var target: ExerciseEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.openExercise = target.id
        return .result()
    }
}

@AppIntent(schema: .system.open)
struct OpenWorkoutIntent: OpenIntent {
    var target: WorkoutEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.openWorkout = target.id
        return .result()
    }
}

// MARK: The search screen

struct SearchView: View {
    let request: SearchRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var text: String
    @State private var focused: Bool
    @State private var catalogue: SearchCatalogue?
    @State private var exercises: [SearchCatalogue.ExerciseHit] = []
    @State private var workouts: [SearchCatalogue.WorkoutHit] = []
    @State private var path = NavigationPath()

    enum Route: Hashable { case exercise(UUID), workout(UUID) }

    init(request: SearchRequest) {
        self.request = request
        _text = State(initialValue: request.text)
        _focused = State(initialValue: request.text.isEmpty)   // from Siri: show the results, not the keyboard
    }

    private var typed: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !exercises.isEmpty {
                    Section(typed.isEmpty ? "Most done exercises" : "Exercises (\(exercises.count))") {
                        ForEach(exercises) { x in
                            NavigationLink(value: Route.exercise(x.id)) {
                                row(x.name, [x.muscles, x.last.map { "last " + Self.day($0) } ?? "", x.count > 0 ? "\(x.count)×" : ""])
                            }
                        }
                    }
                }
                if !workouts.isEmpty {
                    Section(typed.isEmpty ? "Latest workouts" : "Workouts (\(workouts.count))") {
                        ForEach(workouts) { w in
                            NavigationLink(value: Route.workout(w.id)) {
                                row(w.title, [Self.day(w.date), w.name.isEmpty ? "" : w.exercises.joined(separator: ", ")])
                            }
                        }
                    }
                }
            }
            .overlay {
                if catalogue == nil { ProgressView() }
                else if exercises.isEmpty && workouts.isEmpty && !typed.isEmpty { ContentUnavailableView.search(text: typed) }
            }
            .searchable(text: $text, isPresented: $focused, prompt: "Exercise, workout or date")
            .autocorrectionDisabled()
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: typed) { await find() }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .exercise(let id):
                    if let x = SearchCatalogue.exercise(id, context) { ExerciseDetailView(exercise: x) }
                case .workout(let id):
                    if let w = try? GymStore(context).workout(uid: id) { WorkoutDetailView(workout: w) }
                }
            }
            .navigationDestination(for: Exercise.self) { ExerciseDetailView(exercise: $0) }
            .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        }
    }

    private static func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle.dateTime.weekday(.abbreviated).day().month().withYear(unlessThisYear: date))
    }

    private func row(_ title: String, _ details: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).lineLimit(1)
            Text(details.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    /// Off the main thread, so typing stays smooth over years of workouts.
    private func find() async {
        if catalogue == nil { catalogue = (try? await SearchIndex.shared.catalogue()) ?? SearchCatalogue() }
        guard let catalogue else { return }
        let query = typed
        let found = await Task.detached(priority: .userInitiated) {
            query.isEmpty ? (Array(catalogue.exercises.filter { $0.count > 0 }.prefix(8)), Array(catalogue.workouts.prefix(8)))
                : (catalogue.exercises(matching: query), catalogue.workouts(matching: query))
        }.value
        guard !Task.isCancelled else { return }
        (exercises, workouts) = found
    }
}
