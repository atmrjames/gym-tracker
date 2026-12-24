import Foundation

/// General warm-up stretches and mobility drills (James, 15 Dec: warm-up stretches for parts of the body, kept
/// fairly general; picked automatically for the day's muscles, and added by hand too).
public struct Stretch: Sendable, Equatable, Identifiable {
    public var name: String
    public var muscles: [Muscle]
    public var seconds: Int
    public var eachSide: Bool
    public var cue: String
    /// Held stretches are there to add by hand; only the moving drills and gentle ones go in front of a plan.
    public var automatic = true
    /// Other names it's searched by.
    public var aliases: [String] = []
    /// A loading exercise kept with the stretches for convenience (the physio's wall sit), not a stretch.
    public var strength = false
    public var id: String { name }

    public func matches(_ query: String) -> Bool { Stretches.matches(query, name: name) }
}

public enum Stretches {
    public static let all: [Stretch] = [
        .init(name: "Arm circles", muscles: [.frontDelts, .sideDelts, .rotatorCuff], seconds: 30, eachSide: false,
              cue: "Small to big circles, forwards then backwards."),
        .init(name: "Wall Slide", muscles: [.upperBack, .rearDelts, .rotatorCuff, .traps], seconds: 30, eachSide: false,
              cue: "Back and arms against the wall, slide up and down slowly."),
        .init(name: "Doorway chest stretch", muscles: [.chest, .frontDelts, .biceps], seconds: 30, eachSide: true,
              cue: "Forearm on the frame at shoulder height, step through gently."),
        .init(name: "Cross-body shoulder stretch", muscles: [.rearDelts, .upperBack], seconds: 30, eachSide: true,
              cue: "Pull the arm across the chest, shoulder down."),
        .init(name: "Overhead triceps stretch", muscles: [.triceps, .lats], seconds: 30, eachSide: true,
              cue: "Hand down the back, ease the elbow back with the other hand."),
        .init(name: "Kneeling lat stretch", muscles: [.lats, .upperBack], seconds: 30, eachSide: false,
              cue: "Hands on a bench, sit the hips back, chest down."),
        .init(name: "Cat Cow", muscles: [.lowerBack, .upperBack, .abs], seconds: 30, eachSide: false,
              cue: "On all fours, round then arch the back with the breath."),
        .init(name: "Thoracic Rotation", muscles: [.upperBack, .obliques, .chest], seconds: 30, eachSide: true,
              cue: "On your side, knees bent, open the top arm across to the floor."),
        .init(name: "Wrist circles", muscles: [.forearms], seconds: 20, eachSide: false,
              cue: "Fingers laced, circle both ways."),
        .init(name: "Leg swings, front to back", muscles: [.hamstrings, .hipFlexors, .glutes], seconds: 30, eachSide: true,
              cue: "Hold something, swing relaxed and a little higher each time."),
        .init(name: "Leg swings, side to side", muscles: [.adductors, .abductors], seconds: 30, eachSide: true,
              cue: "Face a wall, swing across the body and out."),
        .init(name: "World's greatest stretch", muscles: [.hipFlexors, .hamstrings, .glutes, .upperBack], seconds: 30, eachSide: true,
              cue: "Lunge, elbow to the instep, rotate the arm up."),
        .init(name: "Half-kneeling hip flexor stretch", muscles: [.hipFlexors, .quads], seconds: 30, eachSide: true,
              cue: "Squeeze the back glute, shift forward a little."),
        .init(name: "Warm-up Squat", muscles: [.quads, .glutes, .adductors], seconds: 30, eachSide: false,
              cue: "Slow and deep, knees out over the toes."),
        .init(name: "Glute Bridge", muscles: [.glutes, .hamstrings, .lowerBack], seconds: 30, eachSide: false,
              cue: "Drive through the heels, pause at the top."),
        .init(name: "Inchworms", muscles: [.hamstrings, .abs, .frontDelts, .chest], seconds: 30, eachSide: false,
              cue: "Walk the hands out to a plank and back."),
        .init(name: "Ankle rocks", muscles: [.calves], seconds: 30, eachSide: true,
              cue: "Knee forward over the toes, heel down."),
        .init(name: "Dead Bug", muscles: [.abs, .obliques, .hipFlexors], seconds: 30, eachSide: false,
              cue: "Low back flat, opposite arm and leg out slowly."),
        .init(name: "Biceps wall stretch", muscles: [.biceps, .chest, .forearms], seconds: 30, eachSide: true,
              cue: "Palm on the wall behind you, turn away gently."),
        .init(name: "Shoulder shrugs and neck rolls", muscles: [.traps], seconds: 20, eachSide: false,
              cue: "Shrug and roll back, then slow half circles with the head."),
    ] + basic + held

    /// One plain stretch for each part of the body, named as anyone would look for it (James, 18 Dec: "Shoulder
    /// stretch", "Hamstring stretch").
    private static let basic: [Stretch] = [
        hold("Ab stretch", [.abs], "On your front, press the chest up gently, hips down.", eachSide: false),
        hold("Ankle stretch", [.calves], "Kneel on one foot, ease the knee forward over the toes, heel down."),
        hold("Back stretch", [.upperBack, .lats, .lowerBack], "Sit back on the heels, arms long in front, and breathe into the back.", eachSide: false),
        hold("Biceps stretch", [.biceps], "Arm straight behind you, palm on a wall, turn away gently.", ["bicep stretch"]),
        hold("Calf stretch", [.calves], "Hands on a wall, one leg back and straight, press the heel down."),
        hold("Chest stretch", [.chest, .frontDelts], "Forearm on a door frame at shoulder height, step through gently.", ["pec stretch"]),
        hold("Forearm stretch", [.forearms], "Arm straight, ease the fingers back with the other hand, then down."),
        hold("Glute stretch", [.glutes], "On your back, ankle over the other knee, pull the thigh in."),
        hold("Groin stretch", [.adductors], "Sit tall, soles together, let the knees drop out.", ["adductor stretch", "inner thigh stretch"], eachSide: false),
        hold("Hamstring stretch", [.hamstrings], "One leg straight in front, back long, hinge forward from the hips."),
        hold("Hip flexor stretch", [.hipFlexors], "Kneel on one knee, squeeze that glute, shift forward a little."),
        hold("Hip stretch", [.glutes, .hipFlexors, .abductors], "Sit with one leg crossed over, hug the knee towards the chest."),
        hold("Lat stretch", [.lats], "Hold something at waist height, sit the hips back and let the arm go long."),
        hold("Lower back stretch", [.lowerBack], "On your back, pull both knees in to the chest.", eachSide: false),
        hold("Neck stretch", [.traps], "Ear towards the shoulder, the other shoulder down."),
        hold("Quad stretch", [.quads], "Standing, heel to the glute, knees together, stand tall.", ["quadriceps stretch", "thigh stretch"]),
        hold("Shoulder stretch", [.rearDelts, .sideDelts], "Pull the arm across the chest with the other, shoulder down."),
        hold("Side stretch", [.obliques, .lats], "Arm overhead, lean away, hips still.", ["oblique stretch"]),
        hold("Triceps stretch", [.triceps], "Hand down the back, ease the elbow back with the other hand.", ["tricep stretch"]),
        hold("Upper back stretch", [.upperBack], "Hands clasped in front, round the upper back and reach forward.", eachSide: false),
    ]

    /// The usual held stretches, as exercises to add like any other (James, 17 Dec).
    private static let held: [Stretch] = [
        hold("Standing hamstring stretch", [.hamstrings], "Heel on a low step, leg straight, hinge forward from the hips."),
        hold("Seated hamstring stretch", [.hamstrings, .lowerBack], "One leg out, reach towards the foot with a long back."),
        hold("Standing quad stretch", [.quads, .hipFlexors], "Heel to the glute, knees together, stand tall.", ["quadriceps stretch"]),
        hold("Couch stretch", [.quads, .hipFlexors], "Back shin up a wall or bench, squeeze the glute, chest tall.", ["hip flexor stretch"]),
        hold("Wall calf stretch", [.calves], "Hands on a wall, back leg straight, heel down."),
        hold("Bent-knee calf stretch", [.calves], "As the wall calf stretch with the back knee bent.", ["soleus stretch", "achilles stretch"]),
        hold("Figure-four glute stretch", [.glutes], "On your back, ankle over the other knee, pull the thigh in.", ["piriformis stretch", "hip stretch"]),
        hold("Pigeon stretch", [.glutes, .hipFlexors], "Front shin across, back leg long, fold forward.", ["piriformis stretch", "hip stretch"]),
        hold("Seated groin stretch", [.adductors], "Soles together, knees out, sit tall.", ["butterfly stretch", "adductor stretch"], eachSide: false),
        hold("Lying spinal twist", [.lowerBack, .obliques, .glutes], "On your back, knee across the body, shoulders down.", ["lower back stretch"]),
        hold("Knees to chest stretch", [.lowerBack, .glutes], "On your back, pull both knees in.", ["lower back stretch"], eachSide: false),
        hold("Child's pose", [.lats, .lowerBack], "Sit back on the heels, arms long in front.", ["back stretch", "lat stretch"], eachSide: false),
        hold("Cobra stretch", [.abs, .hipFlexors], "On your front, press the chest up, hips down.", ["ab stretch"], eachSide: false),
        hold("Standing side stretch", [.obliques, .lats], "Arm overhead, lean away, hips still.", ["lat stretch"]),
        hold("Open book thoracic stretch", [.upperBack, .chest], "On your side, knees bent, open the top arm and hold.", ["thoracic rotation", "upper back stretch"]),
        hold("Sleeper stretch", [.rotatorCuff, .rearDelts], "On your side, elbow at shoulder height, ease the forearm down.", ["shoulder stretch"]),
        hold("Behind-the-back shoulder stretch", [.frontDelts, .chest], "Hands clasped behind you, lift gently.", eachSide: false),
        hold("Neck side stretch", [.traps], "Ear towards the shoulder, the other shoulder down.", ["upper trap stretch"]),
        hold("Wrist flexor stretch", [.forearms], "Arm straight, palm up, ease the fingers back.", ["forearm stretch"]),
        // Physio rehab (James, 18 Dec): an isometric hold, one leg at a time, often in the warm-up.
        hold("Single Leg Wall Sit", [.quads, .glutes], "Back flat on the wall, knees bent, lift one foot and hold; the knee stays over the toes.",
             ["single-leg wall sit", "wall sit", "isometric squat", "one leg wall sit"], strength: true),
        hold("Wrist extensor stretch", [.forearms], "Arm straight, palm down, ease the hand towards you.", ["forearm stretch"]),
    ]

    private static func hold(_ name: String, _ muscles: [Muscle], _ cue: String, _ aliases: [String] = [], eachSide: Bool = true,
                             strength: Bool = false) -> Stretch {
        Stretch(name: name, muscles: muscles, seconds: 30, eachSide: eachSide, cue: cue, automatic: false, aliases: aliases, strength: strength)
    }

    /// Whether the query finds a stretch, by name or by what it is: "stretch", "mobility" and "warm up" find every
    /// one, whatever it's called (James, 17 Dec).
    public static func matches(_ query: String, name: String, aliases: [String] = []) -> Bool {
        ExerciseSearch.matches(query, name: name, aliases: aliases + (named(name)?.aliases ?? [])
            + ["warm up stretch", "warmup stretches", "stretching", "mobility drill"])
    }

    /// Names the stretches had before they were merged with the library's own entries (Claude's review, 19 Dec),
    /// so old plans and logs still find them.
    public static let renamed = ["wall slides": "Wall Slide", "wall slide stretch": "Wall Slide", "cat-cow": "Cat Cow",
                                 "thoracic rotations": "Thoracic Rotation", "glute bridges": "Glute Bridge", "dead bugs": "Dead Bug",
                                 "bodyweight squats": "Warm-up Squat", "squats": "Warm-up Squat"]

    public static func named(_ name: String) -> Stretch? {
        let n = renamed[name.lowercased()] ?? name
        return all.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }
    }

    /// Picks stretches that cover the day's muscles (weight: how much each is worked), the most-worked first and
    /// each muscle counted once; a general back drill starts every list.
    public static func pick(for muscles: [Muscle: Double], count: Int = 5) -> [Stretch] {
        var left = muscles
        var chosen: [Stretch] = []
        while chosen.count < count {
            let best = all.filter { s in s.automatic && !chosen.contains(s) }
                .map { s in (s, s.muscles.reduce(0) { $0 + (left[$1] ?? 0) }) }
                .max { $0.1 < $1.1 }
            guard let (s, score) = best, score > 0 else { break }
            chosen.append(s)
            for m in s.muscles { left[m] = (left[m] ?? 0) * 0.2 }
        }
        if let general = named("Cat Cow"), !chosen.contains(general) { chosen.insert(general, at: 0); if chosen.count > count { chosen.removeLast() } }
        return chosen
    }

    /// The muscles a workout works, from its working sets: primary 1, secondary 0.5.
    public static func muscles(of w: WorkoutRecord, library: ExerciseLibrary) -> [Muscle: Double] {
        var out: [Muscle: Double] = [:]
        for e in w.blocks.flatMap(\.exercises) {
            guard let ref = library.match(e.exercise) else { continue }
            let n = Double(e.sets.filter { $0.kind == .working }.count)
            for m in ref.primaryMuscles { out[m, default: 0] += n }
            for m in ref.secondaryMuscles { out[m, default: 0] += n * 0.5 }
        }
        return out
    }

    /// The plan with warm-up stretches in front, one timed mobility set each, unless it already has a warm-up.
    public static func withWarmUp(_ w: WorkoutRecord, library: ExerciseLibrary) -> WorkoutRecord {
        let sets = w.allSets
        guard !sets.contains(where: { $0.kind == .warmup || $0.kind == .mobility }) else { return w }
        let picked = pick(for: muscles(of: w, library: library))
        guard !picked.isEmpty else { return w }
        var out = w
        let blocks = picked.map { s in
            let set = SetRecord(id: StableID.make((w.planID ?? w.id.uuidString) + "|stretch|" + s.name), roundNo: 1, kind: .mobility,
                                targetDurationS: Double(s.eachSide ? s.seconds * 2 : s.seconds), restS: 0, status: .planned)
            return BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: s.name, cue: s.cue + (s.eachSide ? " Each side." : ""), sets: [set])])
        }
        out.blocks = blocks + w.blocks.map { b in
            var b = b
            b.linkedTo = b.linkedTo.map { $0 + blocks.count }
            return b
        }
        return out
    }
}
