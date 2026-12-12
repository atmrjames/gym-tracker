import Testing
@testable import GymCore

@Suite struct AlternativesTests {
    private func ex(_ name: String, _ primary: [Muscle], _ secondary: [Muscle] = [], _ pref: ExercisePreference? = nil,
                    _ m: Measurement = .repsWeight) -> ExerciseRef {
        var e = ExerciseRef(name: name, measurement: m)
        e.primaryMuscles = primary
        e.secondaryMuscles = secondary
        e.preference = pref
        return e
    }

    @Test func ranksBySharedMusclesThenPreference() {
        let lib = ExerciseLibrary([
            ex("Bench Press", [.chest], [.triceps, .frontDelts]),
            ex("Dumbbell Bench Press", [.chest], [.triceps, .frontDelts], .preferred),
            ex("Chest Fly", [.chest], [.frontDelts]),
            ex("Push Up", [.chest], [.triceps, .frontDelts], .low, .repsOnly),
            ex("Dip", [.chest], [.triceps], .avoid),
            ex("Squat", [.quads], [.glutes]),
        ])
        let names = lib.alternatives(to: "bench press").map(\.name)
        #expect(names == ["Dumbbell Bench Press", "Chest Fly", "Push Up"])
    }

    @Test func noMusclesNoSuggestions() {
        let lib = ExerciseLibrary([ex("Mystery", []), ex("Squat", [.quads])])
        #expect(lib.alternatives(to: "Mystery").isEmpty)
        #expect(lib.alternatives(to: "Unknown").isEmpty)
    }
}
