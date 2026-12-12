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

    @Test func symbolsFollowTheMovement() {
        func sym(_ name: String, _ muscles: [Muscle], _ m: Measurement = .repsWeight) -> String { ExerciseClass(ref(name, muscles, m)).symbol(name: name) }
        #expect(sym("Hammer Curls", [.biceps]) == "dumbbell.fill")
        #expect(sym("Machine Fly", [.chest]) == "figure.strengthtraining.traditional")
        #expect(sym("Cable Tricep Pushdown", [.triceps]) == "figure.strengthtraining.functional")
        #expect(sym("Dumbbell Lateral Raise", [.sideDelts]) == "dumbbell.fill")
        #expect(sym("Lat Pulldown", [.lats, .biceps]) == "figure.strengthtraining.functional")
        #expect(sym("Standing Leg Curl", [.hamstrings]) == "figure.strengthtraining.traditional")
        #expect(sym("Vertical Knee Raise", [.abs, .hipFlexors]) == "figure.core.training")
        #expect(sym("Pallof Press", [.obliques, .abs]) == "figure.cross.training")
        #expect(sym("Machine Bench Press", [.chest, .triceps]) == "figure.strengthtraining.traditional")
        #expect(sym("Wall Slide Stretch", [.rotatorCuff], .duration) == "figure.arms.open")
    }

    @Test func colourGroups() {
        func group(_ name: String, _ muscles: [Muscle], _ m: Measurement = .repsWeight) -> MuscleGroup {
            let r = ref(name, muscles, m)
            return MuscleGroup(class: ExerciseClass(r), primary: muscles)
        }
        #expect(group("Machine Bench Press", [.chest, .triceps]) == .chest)
        #expect(group("Lat Pulldown", [.lats, .biceps]) == .back)
        #expect(group("Back Extension", [.lowerBack]) == .lowerBack)
        #expect(group("Dumbbell Lateral Raise", [.sideDelts]) == .shoulders)
        #expect(group("Cable Tricep Pushdown", [.triceps]) == .arms)
        #expect(group("Leg Press", [.quads, .glutes]) == .upperLegs)
        #expect(group("Calf Raise", [.calves]) == .lowerLegs)
        #expect(group("Kettlebell Swing", [.glutes, .hamstrings, .lowerBack, .upperBack]) == .fullBody)
        #expect(group("Upright Bike", [], .durationDistance) == .cardio)
        #expect(group("Wall Slide Stretch", [.rotatorCuff], .duration) == .mobility)
    }
}
