import Foundation
import Testing
@testable import GymCore

@Suite struct Review {
    func plan() throws -> Plan { try #require(PlanParser.parse(try fixture("chatgpt-test-plan.csv")).plan) }

    @Test func unavailableLoadsOfferBothNeighbours() throws {
        var p = try plan()
        let i = try #require(p.rows.firstIndex { $0.exercise == "Cable Row" && $0.setType == .working })
        p.rows[i].targetWeightKg = 130
        let library = ExerciseLibrary([ExerciseRef(name: "Cable Row", equipment: Equipment.named("Mid pulley"), weightMode: .stack)])
        let problems = PlanReview.loadProblems(p, library: library)
        #expect(problems.count == 1)
        #expect(problems[0].lower == 125 && problems[0].higher == 140 && problems[0].equipment == "Mid pulley")
        let fixed = PlanReview.apply(p, loads: [problems[0].line: 125], mapping: [:])
        #expect(fixed.rows[i].targetWeightKg == 125)
        #expect(PlanReview.loadProblems(fixed, library: library).isEmpty)
    }

    // James, 20 Dec: Chest Fly at 65 kg was checked against the dumbbells, not the machine (its default way).
    @Test func loadsAreCheckedAgainstTheDefaultWay() throws {
        var p = try plan()
        let i = try #require(p.rows.firstIndex { $0.exercise == "Cable Row" && $0.setType == .working })
        p.rows[i].exercise = "Chest Fly"; p.rows[i].weightMode = nil; p.rows[i].targetWeightKg = 65
        var fly = ExerciseRef(name: "Chest Fly", weightMode: .stack)
        fly.equipmentNames = ["Dumbbell pairs", "Adjustable bench", "Chest fly"]
        fly.equipmentOptions = [EquipmentOption(["Chest fly"], weightMode: .stack),
                                EquipmentOption(["Dumbbell pairs", "Adjustable bench"], weightMode: .perSide)]
        fly.equipment = Equipment.named("Dumbbell pairs")
        #expect(PlanReview.loadProblems(p, library: ExerciseLibrary([fly])).filter { $0.exercise == "Chest Fly" }.isEmpty)
        p.rows[i].weightMode = .perSide
        #expect(PlanReview.loadProblems(p, library: ExerciseLibrary([fly])).first { $0.exercise == "Chest Fly" }?.equipment == "Dumbbell pairs")
    }

    @Test func unknownExercisesMapOrCreate() throws {
        let p = try plan()
        let library = ExerciseLibrary(p.rows.map(\.exercise).filter { $0 != "Thoracic Rotation" && $0 != "Upright Bike" }
            .map { ExerciseRef(name: $0) } + [ExerciseRef(name: "Cycling - Stationary", aliases: ["Upright Bike"])])
        #expect(PlanReview.unknownExercises(p, library: library) == ["Thoracic Rotation"])
        let mapped = PlanReview.apply(p, loads: [:], mapping: ["thoracic rotation": "Seated Twist"])
        #expect(mapped.rows.filter { $0.exercise == "Seated Twist" }.count == 1)
        let new = PlanReview.newExercise("Thoracic Rotation", in: p)
        #expect(new.measurement == .repsOnly && new.weightMode == .bodyweight && new.sideMode == .eachSide)
        #expect(PlanReview.newExercise("Upright Bike", in: p).measurement == .duration)
    }
}
