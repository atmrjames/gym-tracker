import SwiftUI
import SwiftData
import Synchronization
import GymCore
import GymStore

/// Colours shared across the app, matched to Apple Fitness where it has them.
extension HeartZones {
    static func colour(_ zone: Int) -> Color {
        switch zone {
        case 1: Color(red: 0.35, green: 0.60, blue: 0.98)   // blue
        case 2: Color(red: 0.42, green: 0.90, blue: 0.86)   // cyan
        case 3: Color(red: 0.80, green: 0.97, blue: 0.30)   // lime
        case 4: Color(red: 0.97, green: 0.58, blue: 0.20)   // orange
        default: Color(red: 0.95, green: 0.25, blue: 0.47)  // pink
        }
    }
}

/// Apple Fitness's effort scale: 1-3 Easy, 4-6 Moderate, 7-8 Hard, 9-10 All out.
enum EffortScale {
    static func label(_ n: Int) -> String {
        switch n { case ...3: "Easy"; case 4...6: "Moderate"; case 7...8: "Hard"; default: "All out" }
    }

    static func colour(_ n: Int) -> Color {
        switch n {
        case ...3: Color(red: 0.30, green: 0.78, blue: 0.47)  // green
        case 4...6: Color(red: 0.35, green: 0.38, blue: 0.95) // indigo, as Fitness shows Moderate
        case 7...8: Color(red: 0.97, green: 0.58, blue: 0.20) // orange
        default: Color(red: 0.95, green: 0.25, blue: 0.40)    // red
        }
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
        case .chest: .red
        case .back: .blue
        case .lowerBack: .indigo
        case .shoulders: .orange
        case .arms: .yellow
        case .core: .cyan
        case .upperLegs: .green
        case .lowerLegs: .mint
        case .fullBody: .purple
        case .cardio: .pink
        case .mobility: .brown
        }
    }
}

/// How a workout or Health activity looks in lists: its type's symbol, colour and tag (James, 11 Dec).
struct ActivityStyle {
    var symbol: String
    var colour: Color
    var tag: String

    init(kind: Activity.Kind, name: String) {
        switch kind {
        case .gym: self.init("figure.strengthtraining.traditional", .teal, "Gym")
        case .run: self.init("figure.run", .orange, "Run")
        case .walk: self.init(name == "Hiking" ? "figure.hiking" : "figure.walk", .yellow, name == "Hiking" ? "Hike" : "Walk")
        case .swim: self.init("figure.pool.swim", .blue, "Swim")
        case .football: self.init("figure.soccer", .green, name)
        case .other:
            switch name {
            case "Golf": self.init("figure.golf", .mint, name)
            case "Cycling": self.init("figure.outdoor.cycle", .green, "Ride")
            case "Yoga": self.init("figure.yoga", .purple, name)
            case "Tennis": self.init("figure.tennis", .green, name)
            case "Boxing": self.init("figure.boxing", .red, name)
            case "Rowing": self.init("figure.rower", .cyan, name)
            case "Elliptical": self.init("figure.elliptical", .pink, name)
            case "HIIT": self.init("figure.highintensity.intervaltraining", .pink, name)
            default: self.init("figure.mixed.cardio", .purple, name == "Workout" ? "Other" : name)
            }
        }
    }

    private init(_ symbol: String, _ colour: Color, _ tag: String) { self.symbol = symbol; self.colour = colour; self.tag = tag }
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
        if n.contains("boxing") { return "figure.boxing" }
        if n.contains("kettlebell") { return "figure.strengthtraining.functional" }
        if n.contains("dumbbell") { return "dumbbell.fill" }
        if n.contains("tower") { return "figure.core.training" }
        if n.contains("bench") { return "figure.strengthtraining.traditional" }
        if n.contains("pulley") { return "arrow.up.and.down.circle.fill" }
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
        return ExerciseClass(ref)
    }
}

/// The exercise's symbol in its region's colour; a plain dumbbell when it isn't in the library.
struct ExerciseIcon: View {
    let exercise: Exercise?
    let name: String
    var size: Font = .title3

    var body: some View {
        let c = exercise?.exerciseClass
        Image(systemName: Self.checked(c?.symbol(name: name) ?? "dumbbell.fill"))
            .font(size)
            .foregroundStyle(exercise?.muscleGroup.colour ?? .secondary)
            .frame(minWidth: 26)
            .accessibilityLabel(exercise.map { $0.muscleGroup.label } ?? "Exercise")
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
