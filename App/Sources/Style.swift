import SwiftUI
import SwiftData
import Synchronization
import GymCore
import GymStore

/// Colours shared across the app, matched to Apple Fitness where it has them.
extension HeartZones {
    static func colour(_ zone: Int) -> Color {
        GymColours.zone(zone)
    }
}

/// Apple Fitness's effort scale: 1-3 Easy, 4-6 Moderate, 7-8 Hard, 9-10 All out.
enum EffortScale {
    static func label(_ n: Int) -> String {
        switch n { case ...3: "Easy"; case 4...6: "Moderate"; case 7...8: "Hard"; default: "All out" }
    }

    static func colour(_ n: Int) -> Color {
        GymColours.effort(n)
    }
}

extension ExerciseClass.Region {
    var colour: Color {
        switch self {
        case .upper: .teal
        case .lower: .indigo
        case .core: .pink
        case .fullBody: .purple
        case .cardio: .red
        case .mobility: .green
        }
    }
}

/// A colour for each muscle group (James, 11 Dec), used on exercise icons, filters and charts.
extension MuscleGroup {
    var colour: Color {
        switch self {
        // Kept clear of the activity colours (gym teal, run orange, walk yellow, swim blue), so a colour means
        // one thing across the app (James, 11 Dec). Cardio exercises take their activity's colour instead.
        case .chest: .red
        case .back: .indigo
        case .lowerBack: .purple
        case .shoulders: .pink
        case .arms: .brown
        case .core: .mint
        case .upperLegs: .green
        case .lowerLegs: Color(red: 0.62, green: 0.80, blue: 0.20)
        case .fullBody: .gray
        case .cardio: ActivityStyle.other.colour
        case .mobility: .cyan
        }
    }
}

/// One look per activity type everywhere in the app (James, 11 Dec): the same symbol, colour and name on Home,
/// the recent list, the calendar, the charts and the cardio exercises in the library.
struct ActivityStyle: Hashable {
    var symbol: String
    var colour: Color
    var tag: String

    static let gym = ActivityStyle("figure.strengthtraining.traditional", .teal, "Gym")
    static let run = ActivityStyle("figure.run", .orange, "Run")
    /// Runs by intensity (James, 14 Dec): the run icon and orange, darker as it gets harder.
    static let runZ2 = ActivityStyle("figure.run", .orange, "Run Z2")
    static let runZ3 = ActivityStyle("figure.run", Color(red: 0.86, green: 0.42, blue: 0.0), "Run Z3")
    static let runAllOut = ActivityStyle("figure.run", Color(red: 0.66, green: 0.27, blue: 0.0), "Run All")

    /// A run's intensity, for the streak tiles: "Z2", "Z3" or "All" (James, 14 Dec).
    var badge: String? {
        switch tag { case "Run Z2": "Z2"; case "Run Z3": "Z3"; case "Run All": "All"; default: nil }
    }

    /// As init(kind:name:), with a run shaded by its average heart rate.
    init(activity a: Activity) {
        if a.kind == .run, a.avgHR != nil { self = DayPlan.run(avgHR: a.avgHR).style }
        // An indoor ride has the indoor bike's badge, as an indoor ride planned on Home does (James, 19 Dec).
        else if a.indoor == true, a.name == "Cycling" { self = ActivityStyle("figure.indoor.cycle", .green, "Cycle") }
        else { self.init(kind: a.kind, name: a.name) }
    }
    static let walk = ActivityStyle("figure.walk", .yellow, "Walk")
    static let hike = ActivityStyle("figure.hiking", .yellow, "Hike")
    static let swim = ActivityStyle("figure.pool.swim", .blue, "Swim")
    static let football = ActivityStyle("figure.soccer", Color(red: 0.20, green: 0.62, blue: 0.36), "Football")
    static let golf = ActivityStyle("figure.golf", .mint, "Golf")
    static let ride = ActivityStyle("figure.outdoor.cycle", .green, "Cycle")   // "Cycle", not "Ride" (James, 19 Dec)
    static let bike = ActivityStyle("figure.indoor.cycle", .green, "Bike")
    static let row = ActivityStyle("figure.rower", .cyan, "Row")
    static let elliptical = ActivityStyle("figure.elliptical", .pink, "Elliptical")
    static let boxing = ActivityStyle("figure.boxing", .red, "Boxing")
    static let yoga = ActivityStyle("figure.yoga", .purple, "Yoga")
    static let hiit = ActivityStyle("figure.highintensity.intervaltraining", .pink, "HIIT")
    static let tennis = ActivityStyle("figure.tennis", .green, "Tennis")
    static let other = ActivityStyle("figure.mixed.cardio", .purple, "Other")
    /// A planned rest day (as the rest moon on Home).
    static let rest = ActivityStyle("moon.zzz.fill", .gray, "Rest")   // monochrome (James, 14 Dec)

    init(kind: Activity.Kind, name: String) {
        switch kind {
        case .gym: self = .gym
        case .run: self = .run
        case .walk: self = name == "Hiking" ? .hike : .walk
        case .swim: self = .swim
        case .football: self = .football
        case .golf: self = .golf
        case .other:
            switch name {
            case "Cycling": self = .ride
            case "Yoga": self = .yoga
            case "Tennis": self = .tennis
            case "Boxing": self = .boxing
            case "Rowing": self = .row
            case "Elliptical": self = .elliptical
            case "HIIT": self = .hiit
            default: self = .other
            }
        }
    }

    /// A cardio exercise in the library or a workout looks like the activity it is: Walking like a walk.
    static func cardio(exerciseName name: String) -> ActivityStyle {
        let n = name.lowercased()
        if n.contains("walk") { return .walk }
        if n.contains("run") || n.contains("treadmill") { return .run }
        if n.contains("swim") { return .swim }
        if n.contains("bike") || n.contains("cycl") { return .bike }
        if n.contains("row") { return .row }
        if n.contains("elliptical") || n.contains("cross trainer") { return .elliptical }
        if n.contains("box") || n.contains("bag") { return .boxing }
        return .other
    }

    /// The History filter an activity falls under: "Gym", "Runs", "Cycling", "Rowing" (James, 19 Dec).
    static func filterLabel(kind: Activity.Kind, name: String) -> String {
        switch kind {
        case .gym: "Gym"
        case .run: "Runs"
        case .walk: "Walks"
        case .swim: "Swims"
        case .football: "Football"
        case .golf: "Golf"
        case .other:
            switch ActivityStyle(kind: .other, name: name).tag {
            case "Cycle": "Cycling"
            case "Row": "Rowing"
            case let t: t
            }
        }
    }

    /// The filters for the types done in the last 90 days, Gym first, then the most often done (James, 19 Dec:
    /// "the filter list should show all the exercise options that have been used recently").
    static func filters(health: [Activity], keeping current: String?) -> [(label: String, style: ActivityStyle)] {
        let since = Date.now.addingTimeInterval(-90 * 86_400)
        var counts: [String: (n: Int, style: ActivityStyle)] = ["Gym": (Int.max, .gym)]
        for a in health where a.date >= since && a.kind != .gym {
            let label = filterLabel(kind: a.kind, name: a.name)
            counts[label] = ((counts[label]?.n ?? 0) &+ 1, counts[label]?.style ?? ActivityStyle(kind: a.kind, name: a.name))
        }
        var list = counts.sorted { $0.value.n != $1.value.n ? $0.value.n > $1.value.n : $0.key < $1.key }.map { ($0.key, $0.value.style) }
        if let current, !list.contains(where: { $0.0 == current }) { list.append((current, .other)) }
        return list
    }

    init(_ symbol: String, _ colour: Color, _ tag: String) { self.symbol = symbol; self.colour = colour; self.tag = tag }
}

/// The type's symbol in a tinted rounded square, as Fitness shows workouts.
struct ActivityBadge: View {
    let style: ActivityStyle
    var size: CGFloat = 36
    var body: some View {
        Image(systemName: style.symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(style.colour)
            .frame(width: size, height: size)
            .background(style.colour.opacity(0.18), in: .rect(cornerRadius: size * 0.28))
            .accessibilityLabel(style.tag)
    }
}

/// Equipment by kind: a symbol and colour each (James, 11 Dec).
extension GymEquipment {
    var symbol: String {
        let n = name.lowercased()
        if n.contains("elliptical") { return "figure.elliptical" }
        if n.contains("bike") { return "figure.indoor.cycle" }
        if n.contains("rowing") { return "figure.rower" }
        if n.contains("boxing") || n.contains("speed bag") { return "figure.boxing" }
        if n.contains("ball") || n.contains("bosu") { return "circle.circle.fill" }
        if n.contains("barbell") || n.contains("plate") { return "scalemass.fill" }
        if n.contains("kettlebell") { return "figure.strengthtraining.functional" }
        if n.contains("dumbbell") { return "dumbbell.fill" }
        if n.contains("tower") { return "figure.core.training" }
        if n.contains("bench") { return "figure.strengthtraining.traditional" }
        if n.contains("pulley") || n.contains("cable") { return "arrow.up.and.down.circle.fill" }
        if n.contains("leg") { return "figure.step.training" }
        switch EquipmentKind(rawValue: kind) {
        case .weightStack: return "square.stack.3d.up.fill"
        case .freeWeights: return "dumbbell.fill"
        case .station: return "figure.strengthtraining.traditional"
        case .cardio: return "figure.mixed.cardio"
        default: return "bag.fill"
        }
    }

    var colour: Color {
        switch EquipmentKind(rawValue: kind) {
        case .weightStack: .orange
        case .freeWeights: .teal
        case .station: .indigo
        case .cardio: .pink
        default: .gray
        }
    }

    var kindLabel: String {
        switch EquipmentKind(rawValue: kind) {
        case .weightStack: "Weight stack"
        case .freeWeights: "Free weights"
        case .station: "Station"
        case .cardio: "Cardio"
        default: "Accessory"
        }
    }
}

extension Exercise {
    /// Its drawn icon, by name or by an old name (Machine Bench Press's drawing for Bench Press).
    var glyph: ExerciseGlyph? { ExerciseGlyph.named(name) ?? aliases.lazy.compactMap { ExerciseGlyph.named($0) }.first }

    /// The ways it can be done (merged exercises have several).
    var options: [EquipmentOption] { GymStore.ref(self).options }

    /// The names it was merged from or renamed from, for Split back.
    var mergedFrom: [String]? {
        guard let parts = LibraryRework.Variants.read(variantsJSON).mergedFrom else { return nil }
        return parts.count > 1 ? parts.map(\.name) : parts.first.map { $0.name == name ? [] : [$0.name] }
    }

    /// Cardio in its activity's colour (a walk is yellow everywhere); everything else in its muscle group's.
    var colour: Color {
        muscleGroup == .cardio ? ActivityStyle.cardio(exerciseName: name).colour : muscleGroup.colour
    }

    /// The colour group: cardio and mobility by class, else from the primary muscles.
    var muscleGroup: MuscleGroup {
        MuscleGroup(class: exerciseClass, primary: primaryMuscles.compactMap(Muscle.init(rawValue:)),
                    secondary: secondaryMuscles.compactMap(Muscle.init(rawValue:)))
    }

    /// Push/pull and upper/lower/core from the library's muscles (GymCore.ExerciseClass).
    /// Cached per exercise (the Exercises list asked for it several times per row on every redraw); worked out
    /// again if the name, measurement or muscles change.
    var exerciseClass: ExerciseClass {
        let signature = [name, measurementRaw, primaryMuscles.joined(separator: ","), secondaryMuscles.joined(separator: ",")]
            .joined(separator: "|")
        let id = persistentModelID
        if let hit = ExerciseClassCache.shared.withLock({ $0[id] }), hit.signature == signature { return hit.value }
        let value = makeExerciseClass()
        ExerciseClassCache.shared.withLock { $0[id] = (signature, value) }
        return value
    }

    private func makeExerciseClass() -> ExerciseClass {
        var ref = ExerciseRef(name: name, measurement: GymCore.Measurement(rawValue: measurementRaw) ?? .repsWeight)
        ref.primaryMuscles = primaryMuscles.compactMap(Muscle.init(rawValue:))
        ref.secondaryMuscles = secondaryMuscles.compactMap(Muscle.init(rawValue:))
        ref.equipmentNames = equipmentNames
        return ExerciseClass(ref)
    }
}

/// The exercise's symbol in its region's colour; a plain dumbbell when it isn't in the library.
struct ExerciseIcon: View {
    let exercise: Exercise?
    let name: String
    var size: Font = .title3
    /// Instead of the muscle group's colour, for the floating bar's coloured background.
    var tint: Color? = nil
    /// A fixed box the symbol is fitted into, so wide symbols line up with narrow ones in a column (James, 16 Dec).
    var box: CGFloat? = nil

    var body: some View {
        let c = exercise?.exerciseClass
        let image = Image(systemName: Self.checked(exercise?.symbol ?? c?.symbol(name: name) ?? "dumbbell.fill"))
        Group {
            // A drawn icon for his most-done exercises, unless he picked a symbol (James, 17 Dec).
            if exercise?.symbol == nil, let glyph = exercise?.glyph ?? ExerciseGlyph.named(name) {
                ExerciseGlyphView(glyph: glyph).frame(width: Self.side(box: box, size: size), height: Self.side(box: box, size: size))
            } else if let box {
                image.resizable().scaledToFit().frame(width: box, height: box * 0.8)
            } else {
                image.font(size).frame(minWidth: 26)
            }
        }
        .foregroundStyle(tint ?? exercise?.colour ?? .secondary)
        .accessibilityLabel(exercise.map { $0.muscleGroup.label } ?? "Exercise")
    }

    /// The drawn icon's side for a font size (about an SF Symbol's height at it), or the box.
    static func side(box: CGFloat?, size: Font) -> CGFloat {
        if let box { return box }
        switch size {
        case .largeTitle: return 38
        case .title: return 32
        case .title2: return 27
        case .title3: return 24
        case .headline, .body: return 21
        default: return 18
        }
    }

    /// A symbol this iOS doesn't have would draw nothing: fall back to the dumbbell.
    @MainActor private static var known: [String: String] = [:]
    @MainActor static func checked(_ name: String) -> String {
        if let hit = known[name] { return hit }
        let result = UIImage(systemName: name) != nil ? name : "dumbbell.fill"
        known[name] = result
        return result
    }
}

enum ExerciseClassCache {
    static let shared = Mutex<[PersistentIdentifier: (signature: String, value: ExerciseClass)]>([:])
}

/// A weather condition's symbol in Apple's colours. WeatherKit names the outline symbol ("cloud.sun"), which draws
/// in one colour; the filled one ("cloud.sun.fill") has the multicolour look.
struct WeatherIcon: View {
    let symbol: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        // Filled clouds are white in multicolour, so in light mode they vanish: use the outline there.
        let name = symbol ?? "thermometer.medium"
        Image(systemName: scheme == .dark ? Self.filled(name) : name).symbolRenderingMode(.multicolor)
    }

    @MainActor private static var names: [String: String] = [:]

    @MainActor static func filled(_ name: String) -> String {
        if let known = names[name] { return known }
        let result = !name.hasSuffix(".fill") && UIImage(systemName: name + ".fill") != nil ? name + ".fill" : name
        names[name] = result
        return result
    }
}

extension View {
    /// The run-intensity tag in a tile's corner, when the style has one.
    func runBadge(_ style: ActivityStyle?) -> some View {
        overlay(alignment: .topTrailing) {
            if let b = style?.badge {
                Text(b).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(style!.colour, in: .rect(cornerRadius: 4))
                    .padding(3)
            }
        }
    }
}

/// A summary row whose value can run to several lines: the title stays on one line at the top, and the value
/// (and any detail under it) wraps on the right, as a long muscle list or the sweatiness detail does (James, 19 Dec).
/// When the value runs to two or more lines, the icon and title sit centred in the row's height (James, 20 Dec).
struct InfoRow: View {
    let title: String
    let icon: String
    let value: String
    var detail: String? = nil
    @ScaledMetric(relativeTo: .body) private var iconWidth = 28.0

    var body: some View {
        // Value always to the right of the title, wrapping there (James, 20 Dec: LabeledContent dropped a long
        // muscles list under the title).
        // Icon and title are laid out by hand: in a list, a Label with fixedSize shrinks to its icon and loses the title.
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon).foregroundStyle(.tint).frame(width: iconWidth).accessibilityHidden(true)
            Text(title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            VStack(alignment: .trailing, spacing: 2) {
                Text(value).multilineTextAlignment(.trailing).foregroundStyle(.secondary)
                if let detail { Text(detail).font(.caption).multilineTextAlignment(.trailing).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
