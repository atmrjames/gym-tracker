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
        let now = Date(timeIntervalSince1970: 100 * 86400)
        var curl = ExerciseRef(name: "Bicep Curl", weightMode: .perSide)
        curl.equipmentOptions = [EquipmentOption(["Dumbbell pairs"], weightMode: .perSide), EquipmentOption(["Low pulley"], weightMode: .stack)]
        let s = { (daysAgo: Double, kg: Double, reps: Int) in
            (date: now.addingTimeInterval(-daysAgo * 86400), entry: ExerciseEntry(exercise: "Bicep Curl", sets: [set(kg, reps), set(kg, reps - 1)])) }
        let same = Stalls.check(curl, sessions: [s(2, 12, 10), s(5, 12, 10), s(9, 12, 10)], now: now)
        #expect(same?.reason == "12 kg x 10 for 3 sessions in a row")
        #expect(same?.suggestions.first == "the next weight up, 12.5 kg, for fewer reps")
        #expect(same?.suggestions.contains("one arm or leg at a time") == true)
        #expect(same?.suggestions.contains { $0.hasPrefix("switch to") } == false)
        #expect(Stalls.check(curl, sessions: [s(2, 12, 11), s(5, 12, 10), s(9, 12, 10)], now: now) == nil)
        // Long ago: not stalled, just not done lately.
        #expect(Stalls.check(curl, sessions: [s(60, 12, 10), s(65, 12, 10), s(70, 12, 10)], now: now) == nil)
        // At the heaviest dumbbells: only once reps stop rising, over two sessions.
        #expect(Stalls.check(curl, sessions: [s(2, 15, 12)], now: now) == nil)
        #expect(Stalls.check(curl, sessions: [s(2, 15, 12), s(5, 15, 10)], now: now) == nil)
        let top = Stalls.check(curl, sessions: [s(2, 15, 10), s(5, 15, 10)], now: now)
        #expect(top?.reason.hasPrefix("at 15 kg, the heaviest Dumbbell pairs") == true)
        #expect(top?.suggestions.contains { $0.hasPrefix("switch to Low pulley") } == true)
        let ranked = Stalls.ranked([same!, top!, same!], limit: 2)
        #expect(ranked.shown.first == top && ranked.rest.count == 1)
        var single = curl; single.name = "Single Arm Curl"
        #expect(Stalls.check(single, sessions: [s(2, 12, 10), s(5, 12, 10), s(9, 12, 10)], now: now)?.suggestions.contains("one arm or leg at a time") == false)
    }

    @Test func progressionReadsAsOneLine() {
        let p = Progression(weightKg: 8, reps: "12-15", next: "9 kg at 15", changedOn: "2026-12-18", why: "all sets RIR 2")
        #expect(p.line == "8 kg x 12-15 reps; next: 9 kg at 15; changed 2026-12-18 (all sets RIR 2)")
    }

    @Test func painOverTheLimitIsFlagged() {
        let now = Date(timeIntervalSince1970: 100 * 86400)
        var e = ExerciseEntry(exercise: "Leg Extension", sets: [set(20, 12)]); e.feedbackTags = ["Pain"]; e.painScore = 4; e.painNextDay = 2
        let w = WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app, startedAt: now.addingTimeInterval(-86400),
                              blocks: [BlockRecord(kind: .single, rounds: 1, exercises: [e, ExerciseEntry(exercise: "Curl", sets: [set(10, 10)])])])
        let p = PainLog.entries([w], since: now.addingTimeInterval(-7 * 86400))
        #expect(p.count == 1 && p[0].over)
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        #expect(PainLog.lines(p, calendar: c)[0].hasSuffix("4/10 during, 2/10 next morning (over the physio's 2-3/10 limit)"))
    }

    @Test func supersetsSharingDumbbellsOrAStackAreFlagged() throws {
        var lib = ExerciseLibrary()
        lib.add(ExerciseRef(name: "Lateral Raise", equipment: Equipment.named("Dumbbell pairs"), weightMode: .perSide))
        lib.add(ExerciseRef(name: "Curl", equipment: Equipment.named("Dumbbell pairs"), weightMode: .perSide))
        lib.add(ExerciseRef(name: "Tricep Pushdown", equipment: Equipment.named("High pulley"), weightMode: .stack))
        lib.add(ExerciseRef(name: "Cable Curl", equipment: Equipment.named("Low pulley"), weightMode: .stack))
        let csv = """
        FormatVersion,PlanID,WorkoutName,Block,BlockType,RoundNo,Order,Exercise,SetType,SetNo,TargetReps,TargetWeightKg
        1,P,A,1,superset,1,1,Lateral Raise,working,1,12,8
        1,P,A,1,superset,1,2,Curl,working,1,10,12
        1,P,A,2,superset,1,1,Tricep Pushdown,working,1,12,65
        1,P,A,2,superset,1,2,Cable Curl,working,1,12,35
        """
        let plan = try #require(PlanParser.parse(csv, library: lib).plan)
        let w = PlanReview.supersetWarnings(plan, library: lib)
        #expect(w.count == 2)
        #expect(w[0].contains("dumbbells") && w[1].contains("Pulley station"))
    }

    @Test func supersetHistoryCountsFullRounds() {
        let now = Date(timeIntervalSince1970: 100 * 86400)
        var skipped = set(8, 12); skipped.status = .skipped
        let block = { (s: SetRecord) in BlockRecord(kind: .superset, rounds: 1, exercises: [
            ExerciseEntry(exercise: "Lateral Raise", sets: [set(8, 12)]), ExerciseEntry(exercise: "Knee Raise", sets: [s])]) }
        let ws = [block(set(0, 12)), block(skipped)].map {
            WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app, startedAt: now.addingTimeInterval(-86400), blocks: [$0])
        }
        #expect(SupersetHistory.lines(ws, now: now) == ["- Lateral Raise + Knee Raise: 2 times, every set done 1 of 2"])
    }
}

@Suite struct ForceRatioTests {
    @Test func feltWeightUsesTheRatio() {
        var fly = Equipment(name: "Chest fly", kind: .weightStack, availableKg: [10, 65])
        #expect(fly.felt(65) == nil)
        fly.forceRatio = 0.4
        #expect(fly.felt(65) == 26)
        fly.forceRatio = 2
        #expect(fly.felt(65) == 130)
    }
}
