import Testing
import Foundation
@testable import GymCore

// Claude's 20 Dec requests: weekly sets against targets, stall detection, progression state.
@Suite struct CoachingTests {
    func set(_ kg: Double, _ reps: Int) -> SetRecord { SetRecord(id: UUID(), roundNo: 1, kind: .working, status: .completed, reps: reps, weightKg: kg) }

    @Test func weeklySetsCountPrimaryAndHalfSecondaryAgainstTargets() {
        var lib = ExerciseLibrary()
        var raise = ExerciseRef(name: "Lateral Raise"); raise.primaryMuscles = [.sideDelts]; lib.add(raise)
        var press = ExerciseRef(name: "Shoulder Press"); press.primaryMuscles = [.frontDelts]; press.secondaryMuscles = [.sideDelts]; lib.add(press)
        let now = Date(timeIntervalSince1970: 100 * 86400)
        let w = WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app, startedAt: now.addingTimeInterval(-86400), blocks: [
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Lateral Raise", sets: [set(8, 12), set(8, 12), set(8, 12)])]),
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Shoulder Press", sets: [set(40, 10), set(40, 10)])]),
        ])
        let old = WorkoutRecord(id: UUID(), name: "B", status: .completed, source: .app, startedAt: now.addingTimeInterval(-9 * 86400),
                                blocks: w.blocks)
        let targets = WeeklySets.targets(json: #"{"sideDelts": [8, 10], "bogus": [1, 2]}"#)
        #expect(targets == [.sideDelts: .init(min: 8, max: 10)])
        let e = WeeklySets.compute([w, old], library: lib, targets: targets, now: now)
        let side = e.first { $0.muscle == .sideDelts }
        #expect(side?.sets == 4 && side?.state == "below")
        #expect(WeeklySets.lines(e).first == "- Side delts: 4 of 8-10 (below)")
    }

    @Test func stallsAtTheSameTopSetOrTheGymsHeaviestLoad() {
        var curl = ExerciseRef(name: "Bicep Curl", weightMode: .perSide)
        curl.equipmentOptions = [EquipmentOption(["Dumbbell pairs"], weightMode: .perSide), EquipmentOption(["Low pulley"], weightMode: .stack)]
        let entry = { (kg: Double, reps: Int) in ExerciseEntry(exercise: "Bicep Curl", sets: [set(kg, reps), set(kg, reps - 1)]) }
        let same = Stalls.check(curl, sessions: [entry(12, 10), entry(12, 10), entry(12, 10)])
        #expect(same?.reason == "12 kg x 10 for 3 sessions in a row")
        #expect(same?.suggestions.contains { $0.hasPrefix("switch to Low pulley") } == true)
        #expect(Stalls.check(curl, sessions: [entry(12, 11), entry(12, 10), entry(12, 10)]) == nil)
        let top = Stalls.check(curl, sessions: [entry(15, 12)])
        #expect(top?.reason.hasPrefix("at 15 kg, the heaviest Dumbbell pairs") == true)
    }

    @Test func progressionReadsAsOneLine() {
        let p = Progression(weightKg: 8, reps: "12-15", next: "9 kg at 15", changedOn: "2026-12-18", why: "all sets RIR 2")
        #expect(p.line == "8 kg x 12-15 reps; next: 9 kg at 15; changed 2026-12-18 (all sets RIR 2)")
    }
}
