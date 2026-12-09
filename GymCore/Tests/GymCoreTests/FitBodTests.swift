import Foundation
import Testing
@testable import GymCore

let sample = """
Date,Exercise,Reps,Weight(kg),Duration(s),Distance(m),Incline,Resistance,isWarmup,Note,multiplier
2026-12-06 07:57:07 +0000,Cable Row, 6,85.0,0.0,0.0,0.0,0.0,true,, 1.0
2026-12-06 07:57:07 +0000,Cable Row, 11,125.0,0.0,0.0,0.0,0.0,false,, 1.0
2026-12-06 07:57:07 +0000,Dumbbell Lateral Raise, 10,10.0,0.0,0.0,0.0,0.0,false,, 2.0
2026-12-06 07:57:07 +0000,Dumbbell Lateral Raise, 10,10.0,0.0,0.0,0.0,0.0,false,"Left 9, right 10", 2.0
2026-12-06 07:57:07 +0000,Dumbbell Lateral Raise, 10,10.0,0.0,0.0,0.0,0.0,false,, 2.0
2026-12-06 07:57:07 +0000,Isometric Leg Extension, 0,35.0,60.0,0.0,0.0,0.0,false,, 0.0
2026-12-05 08:29:15 +0000,Running, 0,0.0,3732.5081663131714,9252.552809666342,0.0,0.0,false,, 0.0
"""

@Suite struct FitBodImport {
    @Test func parsesAndGroupsSessions() throws {
        let rows = try FitBod.parse(sample)
        #expect(rows.count == 7)
        #expect(FitBod.sessions(rows).map(\.rows.count) == [6, 1])
        #expect(rows[0].reps == 6 && rows[0].isWarmup && rows[0].multiplier == 1)
        #expect(rows[3].note == "Left 9, right 10")
        #expect(rows[6].durationS == 3732.5081663131714)
    }

    @Test func identicalSetsStayDistinct() throws {
        let ids = FitBod.identities(try FitBod.parse(sample))
        #expect(Set(ids).count == 7)
        #expect(ids[2...4].map(\.occurrence) == [0, 1, 2])
    }

    @Test func legacyExportIsByteForByte() throws {
        #expect(FitBod.write(try FitBod.parse(sample)) == sample)
    }

    @Test func reimportAddsNothingAndChangesBecomeCorrections() throws {
        let rows = try FitBod.parse(sample)
        let existing = Dictionary(uniqueKeysWithValues: zip(FitBod.identities(rows), rows))
        let same = FitBod.diff(existing: existing, incoming: rows)
        #expect(same.added.isEmpty && same.corrections.isEmpty && same.unchanged == 7)

        var edited = rows
        edited[1].reps = 12
        edited.insert(FitBodRow(date: "2026-12-08 07:00:00 +0000", exercise: "Machine Fly", reps: 12, weightKg: 95), at: 0)
        let diff = FitBod.diff(existing: existing, incoming: edited)
        #expect(diff.added.count == 1)
        #expect(diff.corrections.count == 1 && diff.corrections[0].new.reps == 12)
        #expect(diff.unchanged == 6)
    }

    @Test func reportSuggestsWeightModes() throws {
        let report = ReconciliationReport(rows: try FitBod.parse(sample), library: library)
        #expect(report.workouts == 2 && report.sets == 7 && report.warmupSets == 1 && report.timedOrDistanceSets == 2)
        let modes = Dictionary(uniqueKeysWithValues: report.exercises.map { ($0.name, $0.suggestion) })
        #expect(modes["Dumbbell Lateral Raise"] == .perSide)
        #expect(modes["Cable Row"] == .totalOrStack)
        #expect(modes["Running"] == .bodyweightOrTimed)
        #expect(report.exercises.first { $0.name == "Running" }?.inLibrary == false)
        #expect(report.markdown.contains("| Dumbbell Lateral Raise | 3 | 0 | 1 | 2026-12-06 | per side | yes |"))
    }

    @Test func rejectsOtherFiles() {
        #expect(throws: FitBod.ParseError.self) { try FitBod.parse("a,b\n1,2") }
    }

    /// The real export stays out of the repo. Run with GYM_FITBOD_EXPORT=/path/to/WorkoutExport.csv.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GYM_FITBOD_EXPORT"] != nil))
    func realExportRoundTrips() throws {
        let path = try #require(ProcessInfo.processInfo.environment["GYM_FITBOD_EXPORT"])
        let text = try String(contentsOfFile: path, encoding: .utf8)
        let rows = try FitBod.parse(text)
        // FitBod's file has a few stray blank lines; every data line must otherwise match exactly.
        let original = text.split(separator: "\n").filter { !$0.isEmpty }
        #expect(FitBod.write(rows).split(separator: "\n") == original)
        #expect(try FitBod.parse(FitBod.write(rows)) == rows)
        let ids = FitBod.identities(rows)
        #expect(Set(ids).count == rows.count)
        let report = ReconciliationReport(rows: rows)
        if let out = ProcessInfo.processInfo.environment["GYM_REPORT_OUT"] {
            try report.markdown.write(toFile: out, atomically: true, encoding: .utf8)
        }
        print("Mixed multipliers:", report.exercises.filter { if case .mixed = $0.suggestion { return true } else { return false } }.map(\.name))
    }
}
