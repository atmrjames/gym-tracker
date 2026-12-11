import Foundation

/// What kind of exercise this is, worked out from the library (James, 11 Dec: push/pull and upper/lower/core,
/// with a symbol for each). Primary muscles decide; equipment and name pick out cardio and mobility.
public struct ExerciseClass: Equatable, Sendable {
    public enum Region: String, Sendable, CaseIterable { case upper, lower, core, fullBody, cardio, mobility }
    public enum Pattern: String, Sendable { case push, pull }

    public var region: Region
    public var pattern: Pattern?

    public init(region: Region, pattern: Pattern? = nil) { self.region = region; self.pattern = pattern }

    public var label: String {
        let r: String = switch region {
        case .upper: "Upper"
        case .lower: "Lower"
        case .core: "Core"
        case .fullBody: "Full body"
        case .cardio: "Cardio"
        case .mobility: "Mobility"
        }
        return pattern.map { "\(r) · \($0.rawValue.capitalized)" } ?? r
    }

    /// An SF Symbol for the class; cardio machines get their own figure.
    public func symbol(name: String = "") -> String {
        let n = name.lowercased()
        switch region {
        case .cardio:
            if n.contains("row") { return "figure.rower" }
            if n.contains("bike") || n.contains("cycl") { return "figure.indoor.cycle" }
            if n.contains("elliptical") || n.contains("cross trainer") { return "figure.elliptical" }
            if n.contains("box") || n.contains("bag") { return "figure.boxing" }
            if n.contains("run") || n.contains("treadmill") { return "figure.run" }
            return "figure.mixed.cardio"
        case .mobility: return "figure.flexibility"
        case .core: return "figure.core.training"
        case .fullBody: return "figure.cross.training"
        case .lower: return "figure.step.training"
        case .upper: return pattern == .pull ? "figure.strengthtraining.functional" : "figure.strengthtraining.traditional"
        }
    }

    static let upper: Set<Muscle> = [.chest, .frontDelts, .sideDelts, .rearDelts, .rotatorCuff, .lats, .upperBack, .traps,
                                     .biceps, .triceps, .forearms]
    static let lower: Set<Muscle> = [.glutes, .quads, .hamstrings, .adductors, .abductors, .calves]
    static let core: Set<Muscle> = [.abs, .obliques, .lowerBack, .hipFlexors]
    static let push: Set<Muscle> = [.chest, .frontDelts, .sideDelts, .triceps, .quads, .calves]
    static let pull: Set<Muscle> = [.lats, .upperBack, .rearDelts, .traps, .biceps, .forearms, .hamstrings]
    static let cardioWords = ["elliptical", "bike", "cycling", "rowing", "rower", "treadmill", "running", "run", "boxing",
                              "bag work", "skipping", "jump rope", "swim", "walk", "stairs", "cross trainer"]
    static let mobilityWords = ["stretch", "mobility", "wall slide", "foam roll", "dislocate", "cars", "90/90", "pass-through", "cat cow", "arm circle"]

    public init(_ ref: ExerciseRef) {
        let name = ref.name.lowercased()
        let words = name.split(whereSeparator: { !$0.isLetter && $0 != "/" && $0 != "-" }).map(String.init)
        func has(_ list: [String]) -> Bool {
            list.contains { w in w.contains(" ") || w.contains("/") || w.contains("-") ? name.contains(w) : words.contains(w) }
        }
        if has(Self.mobilityWords) { self.init(region: .mobility); return }
        let muscles = ref.primaryMuscles.isEmpty ? ref.secondaryMuscles : ref.primaryMuscles
        if ref.measurement == .durationDistance || (muscles.isEmpty && has(Self.cardioWords)) {
            self.init(region: .cardio); return
        }
        let up = muscles.filter(Self.upper.contains).count
        let low = muscles.filter(Self.lower.contains).count
        let mid = muscles.filter(Self.core.contains).count
        let region: Region
        if up > 0 && low > 0 { region = .fullBody }
        else if up > 0 && up >= mid { region = .upper }
        else if low > 0 && low >= mid { region = .lower }
        else if mid > 0 { region = .core }
        else if has(Self.cardioWords) { region = .cardio }
        else { region = .fullBody }
        let pushes = muscles.filter(Self.push.contains).count
        let pulls = muscles.filter(Self.pull.contains).count
        let pattern: Pattern? = (region == .upper || region == .lower) && pushes != pulls ? (pushes > pulls ? .push : .pull) : nil
        self.init(region: region, pattern: pattern)
    }
}
