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

extension Exercise {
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
        Image(systemName: c?.symbol(name: name) ?? "dumbbell")
            .font(size)
            .foregroundStyle(c?.region.colour ?? .secondary)
            .frame(minWidth: 26)
            .accessibilityLabel(c?.label ?? "Exercise")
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
