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

    /// An SF Symbol for the movement (James, 11 Dec: some didn't match): cardio machines and mobility get their
    /// own figure; isolation work a dumbbell; pulls and cable work the functional figure; big lifts the barbell.
    public func symbol(name: String = "") -> String {
        // Matched at the start of a word, so "row" finds "Rows" and "Rowing" but "chin" isn't found in "Machine".
        func words(_ text: String) -> String { " " + String(text.lowercased().map { $0.isLetter || $0.isNumber || $0 == "/" ? $0 : " " }) + " " }
        let n = words(name)
        func has(_ list: String...) -> Bool { list.contains { n.contains(" " + words($0).trimmingCharacters(in: .whitespaces)) } }
        switch region {
        case .cardio:
            if has("row") { return "figure.rower" }
            if has("bike", "cycl") { return "figure.indoor.cycle" }
            if has("elliptical", "cross trainer") { return "figure.elliptical" }
            if has("box", "bag") { return "figure.boxing" }
            if has("run", "treadmill") { return "figure.run" }
            if has("walk") { return "figure.walk" }
            if has("swim") { return "figure.pool.swim" }
            if has("stair", "step") { return "figure.stair.stepper" }
            if has("skip", "rope") { return "figure.jumprope" }
            return "figure.mixed.cardio"
        case .mobility:
            if has("foam roll") { return "figure.rolling" }
            if has("wall slide", "dislocate", "pass-through", "arm circle") { return "figure.arms.open" }
            if has("cat cow", "90/90") { return "figure.yoga" }
            return "figure.flexibility"
        default: break
        }
        if has("plank", "crunch", "sit-up", "sit up", "knee raise", "leg raise", "dead bug", "hollow", "ab wheel", "rollout") {
            return "figure.core.training"
        }
        if has("pallof", "woodchop", "wood chop", "rotation", "twist") { return "figure.cross.training" }
        if has("kettlebell", "swing", "goblet") { return "figure.strengthtraining.functional" }
        if has("lunge", "split squat", "step-up", "step up") { return "figure.step.training" }
        if has("calf") { return "figure.stairs" }
        // Legs: SF Symbols has no leg machines, so the barbell figure for squats, presses, curls and extensions.
        if region == .lower || has("squat", "deadlift", "hip thrust", "glute bridge") { return "figure.strengthtraining.traditional" }
        if has("curl", "raise", "fly", "flye", "pushdown", "push-down", "kickback", "extension", "shrug", "face pull", "pullover", "pull over") {
            // Isolation work: a dumbbell, unless it's on a machine or a cable.
            if has("machine", "pec deck") { return "figure.strengthtraining.traditional" }
            if has("cable", "pulley", "rope", "pushdown", "push-down", "face pull") { return "figure.strengthtraining.functional" }
            return "dumbbell.fill"
        }
        if has("pulldown", "pull-down", "pull-up", "pull up", "chin", "row", "cable") { return "figure.strengthtraining.functional" }
        if has("push-up", "push up", "dip") { return "figure.highintensity.intervaltraining" }
        switch region {
        case .core: return "figure.core.training"
        case .fullBody: return "figure.cross.training"
        case .lower: return "figure.strengthtraining.traditional"
        default: return pattern == .pull ? "figure.strengthtraining.functional" : "figure.strengthtraining.traditional"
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
        // A category set on it decides; else the name, and "Mobility" as equipment from before categories.
        switch ref.category {
        case .mobility?: self.init(region: .mobility); return
        case .cardio?: self.init(region: .cardio); return
        case .strength?: break
        case nil: if has(Self.mobilityWords) || ref.equipmentNames.contains("Mobility") { self.init(region: .mobility); return }
        }
        let muscles = ref.primaryMuscles.isEmpty ? ref.secondaryMuscles : ref.primaryMuscles
        if ref.category == nil, ref.measurement == .durationDistance || (muscles.isEmpty && has(Self.cardioWords)) {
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

/// The colour groups for exercises (James, 11 Dec): chest, back, lower back, core, arms, upper legs, lower legs,
/// cardio and full body; shoulders and mobility too, so lateral raises and stretches don't borrow another's colour.
public enum MuscleGroup: String, Sendable, CaseIterable {
    case chest, back, lowerBack, shoulders, arms, core, upperLegs, lowerLegs, fullBody, cardio, mobility

    public var label: String {
        switch self {
        case .chest: "Chest"
        case .back: "Back"
        case .lowerBack: "Lower back"
        case .shoulders: "Shoulders"
        case .arms: "Arms"
        case .core: "Core"
        case .upperLegs: "Upper legs"
        case .lowerLegs: "Lower legs"
        case .fullBody: "Full body"
        case .cardio: "Cardio"
        case .mobility: "Mobility"
        }
    }

    public init(_ muscle: Muscle) {
        switch muscle {
        case .chest: self = .chest
        case .frontDelts, .sideDelts, .rearDelts, .rotatorCuff: self = .shoulders
        case .lats, .upperBack, .traps: self = .back
        case .lowerBack: self = .lowerBack
        case .biceps, .triceps, .forearms: self = .arms
        case .abs, .obliques, .hipFlexors: self = .core
        case .glutes, .quads, .hamstrings, .adductors, .abductors: self = .upperLegs
        case .calves: self = .lowerLegs
        }
    }

    /// Cardio and mobility by class; otherwise the group most of the primary muscles fall in (the first listed
    /// wins a tie); upper body with legs is full body.
    public init(class c: ExerciseClass, primary: [Muscle], secondary: [Muscle] = []) {
        if c.region == .cardio { self = .cardio; return }
        if c.region == .mobility { self = .mobility; return }
        if c.region == .fullBody { self = .fullBody; return }
        let muscles = primary.isEmpty ? secondary : primary
        guard let first = muscles.first else { self = c.region == .core ? .core : .fullBody; return }
        var counts: [MuscleGroup: Int] = [:]
        for m in muscles { counts[MuscleGroup(m), default: 0] += 1 }
        let top = counts.values.max()!
        self = muscles.map(MuscleGroup.init).first { counts[$0] == top } ?? MuscleGroup(first)
    }
}
