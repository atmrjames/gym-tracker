import Testing
@testable import GymCore

@Suite struct Classes {
    func ref(_ name: String, _ muscles: [Muscle], _ m: Measurement = .repsWeight) -> ExerciseRef {
        var r = ExerciseRef(name: name, measurement: m)
        r.primaryMuscles = muscles
        return r
    }

    @Test func musclesDecideRegionAndPattern() {
        #expect(ExerciseClass(ref("Bench Press", [.chest, .triceps])) == .init(region: .upper, pattern: .push))
        #expect(ExerciseClass(ref("Lat Pulldown", [.lats, .biceps])) == .init(region: .upper, pattern: .pull))
        #expect(ExerciseClass(ref("Leg Press", [.quads, .glutes])) == .init(region: .lower, pattern: .push))
        #expect(ExerciseClass(ref("Standing Leg Curl", [.hamstrings])) == .init(region: .lower, pattern: .pull))
        #expect(ExerciseClass(ref("Cable Crunch", [.abs])) == .init(region: .core))
        #expect(ExerciseClass(ref("Kettlebell Swing", [.glutes, .hamstrings, .lowerBack, .upperBack])).region == .fullBody)
    }

    @Test func cardioAndMobilityByNameOrMeasurement() {
        #expect(ExerciseClass(ref("Upright Bike", [], .durationDistance)).symbol(name: "Upright Bike") == "figure.indoor.cycle")
        #expect(ExerciseClass(ref("Rowing Machine", [])).region == .cardio)
        #expect(ExerciseClass(ref("Wall Slide Stretch", [.rotatorCuff], .duration)).region == .mobility)
        #expect(ExerciseClass(ref("Cable Row", [.upperBack, .lats])) == .init(region: .upper, pattern: .pull))
        #expect(ExerciseClass(ref("Bench Press", [.chest])).label == "Upper · Push")
    }
}
