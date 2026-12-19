import Foundation
import Testing
@testable import GymCore

let header = "FormatVersion,PlanID,WorkoutName,WorkoutDate,EstMinutes,Block,BlockType,RoundNo,Order,Exercise,WeightMode,SideMode,SetType,SetNo,TargetReps,TargetWeightKg,TargetDurationS,TargetRIR,RestS,Cue,Progression,PlanNote"

/// Builds a plan CSV from the varying columns: Block,BlockType,RoundNo,Order,Exercise,WeightMode,SideMode,SetType,SetNo,TargetReps,TargetWeightKg,TargetDurationS,TargetRIR,RestS,Cue,Progression,PlanNote
func plan(_ rows: [String], version: String = "1") -> String {
    ([header] + rows.map { "\(version),p1,Test,2026-12-10,30,\($0)" }).joined(separator: "\n")
}

let library = ExerciseLibrary([
    ExerciseRef(name: "Cycling - Stationary", aliases: ["Upright Bike"]),
    ExerciseRef(name: "Cable Row"), ExerciseRef(name: "Machine Fly"), ExerciseRef(name: "Dumbbell Lateral Raise"),
    ExerciseRef(name: "Hammer Curls"), ExerciseRef(name: "Dead Bug"),
])

func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    return try String(contentsOf: url, encoding: .utf8)
}

@Suite struct ChatGPTTestPlan {
    @Test func parsesCleanlyWithOnlyTheNewExerciseFlagged() throws {
        let result = PlanParser.parse(try fixture("chatgpt-test-plan.csv"), library: library)
        let plan = try #require(result.plan)
        #expect(result.canSave)
        #expect(plan.rows.count == 19)
        #expect(plan.planID == "2026-12-10-upper-pull-v1")
        #expect(plan.estMinutes == 43)
        #expect(result.issues.map(\.message) == ["Thoracic Rotation isn't in your library: map it to an existing exercise or create it."])
    }

    @Test func countsMatchSpec() throws {
        let plan = try #require(PlanParser.parse(try fixture("chatgpt-test-plan.csv")).plan)
        let working = plan.rows.filter { $0.setType == .working }
        #expect(working.filter { $0.exercise != "Dead Bug" }.count == 10)
        #expect(Set(working.map(\.exercise)).count == 5)
        #expect(plan.rows.compactMap(\.targetWeightKg).count == 15)
    }

    @Test func hammerCurlRampsLinkToTheSuperset() throws {
        let plan = try #require(PlanParser.parse(try fixture("chatgpt-test-plan.csv")).plan)
        #expect(plan.linkedBlocks == [6: 7])
    }

    @Test func restTraceMatchesSpec() throws {
        let plan = try #require(PlanParser.parse(try fixture("chatgpt-test-plan.csv")).plan)
        let trace = plan.rows.map { row -> Int in
            if case .countdown(let s) = row.restBehaviour { return s } else { return 0 }
        }
        #expect(trace == [0, 0, 60, 90, 150, 120, 0, 60, 90, 0, 45, 75, 75, 0, 45, 0, 90, 0, 0])
        #expect(plan.rows[0].targetDurationS == 300)
    }

    @Test func deadBugIsBodyweightRepsPerSideWithBlankRIR() throws {
        let plan = try #require(PlanParser.parse(try fixture("chatgpt-test-plan.csv")).plan)
        let deadBug = plan.rows.filter { $0.exercise == "Dead Bug" }
        #expect(deadBug.allSatisfy { $0.weightMode == .bodyweight && $0.sideMode == .eachSide && $0.targetRIR == nil })
        #expect(deadBug.first?.targetReps == RepRange(min: 10, max: 12))
    }

    @Test func writerRoundTrips() throws {
        let plan = try #require(PlanParser.parse(try fixture("chatgpt-test-plan.csv")).plan)
        let again = try #require(PlanParser.parse(PlanWriter.csv(plan)).plan)
        #expect(again == plan)
    }

    /// SideRestS: a rest between sides, read, written back and carried into the workout (James, 18 Dec).
    @Test func readsTheRestBetweenSides() throws {
        let csv = PlanFormat.example.replacingOccurrences(of: "PlanNote\n", with: "PlanNote,SideRestS\n")
            .replacingOccurrences(of: "Hips still,,", with: "Hips still,,,60")
        var plan = try #require(PlanParser.parse(csv).plan)
        #expect(plan.rows.first { $0.exercise == "Standing Leg Curl" }?.sideRestS == 60)
        #expect(try #require(PlanParser.parse(PlanWriter.csv(plan)).plan) == plan)
        let entry = WorkoutRecord(plan: plan).blocks.flatMap(\.exercises).first { $0.exercise == "Standing Leg Curl" }
        #expect(entry?.sideRestS == 60)
        plan.rows = plan.rows.map { var r = $0; r.sideRestS = nil; return r }
        #expect(WorkoutRecord(plan: plan).blocks.flatMap(\.exercises).allSatisfy { $0.sideRestS == nil })
    }
}

@Suite struct PlanValidation {
    @Test func codeFencesAndSurroundingTextAreTolerated() {
        let pasted = "Here's your plan:\n```csv\n" + plan(["1,single,1,1,Cable Row,stack,,working,1,10-12,125,,2,90,,,"]) + "\n```\nEnjoy."
        #expect(PlanParser.parse(pasted).canSave)
    }

    @Test func unsupportedVersionIsRejected() {
        let r = PlanParser.parse(plan(["1,single,1,1,Cable Row,stack,,working,1,10,125,,2,90,,,"], version: "2"))
        #expect(r.plan == nil)
        #expect(r.errors.first?.message.contains("Unsupported FormatVersion 2") == true)
    }

    @Test func missingRequiredColumn() {
        let r = PlanParser.parse("FormatVersion,PlanID,WorkoutName\n1,p,x")
        #expect(r.errors.first?.message.hasPrefix("Missing required columns: Block") == true)
    }

    @Test func badValuesAreReportedPerRow() {
        let r = PlanParser.parse(plan(["1,single,1,1,Cable Row,stack,,working,1,12-10,125,,5,-30,,,"]))
        let messages = r.errors.map(\.message)
        #expect(messages.contains { $0.hasPrefix("TargetReps \"12-10\"") })
        #expect(messages.contains { $0.hasPrefix("TargetRIR is 0 to 4") })
        #expect(messages.contains { $0.hasPrefix("RestS must be a whole number") })
        #expect(!r.canSave)
    }

    @Test func workoutFieldsMustMatch() {
        let csv = [header, "1,p1,A,,,1,single,1,1,Cable Row,,,working,1,10,,,,,,,", "1,p1,B,,,1,single,1,1,Cable Row,,,working,2,10,,,,,,,"].joined(separator: "\n")
        #expect(PlanParser.parse(csv).errors.map(\.message) == ["WorkoutName differs between rows (A / B)."])
    }

    @Test func singleBlockWithTwoExercisesIsAnError() {
        let r = PlanParser.parse(plan(["1,single,1,1,Cable Row,,,working,1,10,,,,,,,", "1,single,1,1,Machine Fly,,,working,1,10,,,,,,,"]))
        #expect(r.errors.contains { $0.message.hasPrefix("Single block 1 holds more than one exercise") })
    }

    @Test func blocksMustRunInOrderAndStayTogether() {
        let r = PlanParser.parse(plan(["2,single,1,1,Cable Row,,,working,1,10,,,,,,,", "1,single,1,1,Machine Fly,,,working,1,10,,,,,,,"]))
        #expect(r.errors.contains { $0.message == "Block 1 comes after block 2; blocks must run in order." })
        let again = PlanParser.parse(plan(["1,single,1,1,Cable Row,,,working,1,10,,,,,,,", "2,single,1,1,Machine Fly,,,working,1,10,,,,,,,", "1,single,1,1,Cable Row,,,working,2,10,,,,,,,"]))
        #expect(again.errors.contains { $0.message.hasPrefix("Block 1 appears again") })
    }

    @Test func threeRoundSupersetIsValid() {
        let rows = (1...3).flatMap { round in
            ["1,superset,\(round),1,Hammer Curls,perSide,,working,\(round),12-14,15,,2,0,,,",
             "1,superset,\(round),2,Dead Bug,bodyweight,eachSide,working,\(round),10-12,,,,90,,,"]
        }
        let r = PlanParser.parse(plan(rows), library: library)
        #expect(r.issues.isEmpty)
    }

    @Test func warmUpInASupersetIsFlaggedButStillSaves() {
        let r = PlanParser.parse(plan([
            "1,superset,1,1,Hammer Curls,,,warmup,1,12,,,,0,,,",
            "1,superset,1,2,Dead Bug,,,working,1,10,,,,90,,,",
        ]))
        #expect(r.canSave)
        #expect(r.warnings.filter { $0.message.contains("warm-up in superset block 1") }.count == 1)
    }

    @Test func supersetRoundOrderMustMatchRowOrder() {
        let r = PlanParser.parse(plan([
            "1,superset,1,1,Hammer Curls,,,working,1,12,,,,0,,,",
            "1,superset,1,2,Dead Bug,,,working,1,10,,,,90,,,",
            "1,superset,2,2,Dead Bug,,,working,2,10,,,,0,,,",
        ]))
        #expect(r.errors.contains { $0.message == "Block 1 expected round 2 order 1 here, found round 2 order 2." })
    }

    @Test func supersetRoundMustListEveryExercise() {
        let r = PlanParser.parse(plan([
            "1,superset,1,1,Hammer Curls,,,working,1,12,,,,0,,,",
            "1,superset,1,2,Dead Bug,,,working,1,10,,,,90,,,",
            "1,superset,2,1,Hammer Curls,,,working,2,12,,,,0,,,",
        ]))
        #expect(r.errors.contains { $0.message == "Last round of block 1 lists 1 of 2 exercises." })
        let swapped = PlanParser.parse(plan([
            "1,superset,1,1,Hammer Curls,,,working,1,12,,,,0,,,",
            "1,superset,1,2,Dead Bug,,,working,1,10,,,,90,,,",
            "1,superset,2,1,Dead Bug,,,working,2,10,,,,0,,,",
            "1,superset,2,2,Hammer Curls,,,working,2,12,,,,0,,,",
        ]))
        #expect(swapped.errors.contains { $0.message.hasPrefix("Round 2 of block 1 has Dead Bug at Order 1") })
    }

    @Test func supersetNeedsTwoExercises() {
        let r = PlanParser.parse(plan(["1,superset,1,1,Hammer Curls,,,working,1,12,,,,0,,,"]))
        #expect(r.errors.contains { $0.message == "Superset block 1 needs two or more exercises." })
    }

    @Test func setNumberingWarns() {
        let r = PlanParser.parse(plan(["1,single,1,1,Cable Row,,,ramp,1,6,,,,60,,,", "1,single,1,1,Cable Row,,,working,2,10,,,,,,,"]))
        #expect(r.warnings.map(\.message) == ["SetNo 2 for Cable Row working should be 1."])
        #expect(r.canSave)
    }

    @Test func unavailableLoadOffersNearestNeverSnaps() {
        let r = PlanParser.parse(plan([
            "1,single,1,1,Cable Row,stack,,working,1,10,130,,2,90,,,",
            "2,single,1,1,Dumbbell Lateral Raise,perSide,,working,1,10,11,,2,90,,,",
        ]), library: library)
        #expect(r.warnings.map(\.message) == [
            "130 kg isn't available on Selectorised stack for Cable Row; choose 125 or 140.",
            "11 kg isn't available on Dumbbell pairs for Dumbbell Lateral Raise; choose 10 or 12.5.",
        ])
        #expect(r.plan?.rows[0].targetWeightKg == 130)
    }

    @Test func laterDifferentCueWarnsAndFirstWins() {
        let r = PlanParser.parse(plan([
            "1,single,1,1,Cable Row,,,working,1,10,,,,,Brace,,",
            "1,single,1,1,Cable Row,,,working,2,10,,,,,Pull fast,,",
        ]))
        #expect(r.warnings.map(\.message) == ["Cue for Cable Row differs from its first row; the first (\"Brace\") is used."])
    }

    @Test func quotedNotesSurvive() throws {
        let r = PlanParser.parse(plan(["1,single,1,1,Cable Row,,,working,1,10,,,,,\"Slow, controlled \"\"negative\"\"\",,"]))
        #expect(try #require(r.plan).rows[0].cue == "Slow, controlled \"negative\"")
    }

    @Test func weightedHoldIsValid() {
        let r = PlanParser.parse(plan(["1,single,1,1,Isometric Leg Extension,stack,,working,1,,35,60,,90,,,"]))
        #expect(r.issues.isEmpty)
    }
}

@Suite struct PlanGym {
    @Test func anOptionalGymColumnLinksThePlan() throws {
        let csv = "Gym," + header + "\n" + "My home gym,1,p1,Test,2026-12-10,30,1,single,1,1,Hammer Curls,perSide,,working,1,10,10,,,90,,,"
        let p = try #require(PlanParser.parse(csv, library: library).plan)
        #expect(p.gym == "My home gym")
        #expect(WorkoutRecord(plan: p).gym == "My home gym")
        #expect(try #require(PlanParser.parse(plan(["1,single,1,1,Hammer Curls,perSide,,working,1,10,10,,,90,,,"]), library: library).plan).gym == nil)
    }
}
