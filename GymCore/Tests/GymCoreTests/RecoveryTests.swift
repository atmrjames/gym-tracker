import Foundation
import Testing
@testable import GymCore

@Suite struct RecoveryModel {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var library: ExerciseLibrary {
        var press = ExerciseRef(name: "Chest Press", weightMode: .stack)
        press.primaryMuscles = [.chest]; press.secondaryMuscles = [.triceps, .frontDelts]
        var curl = ExerciseRef(name: "Bicep Curl")
        curl.primaryMuscles = [.biceps]; curl.secondaryMuscles = [.forearms, .biceps]
        var bike = ExerciseRef(name: "Upright Bike", measurement: .duration)
        bike.primaryMuscles = [.quads]
        return ExerciseLibrary([press, curl, bike])
    }

    func workout(hoursAgo: Double, _ entries: [(String, Int, Double?)]) -> WorkoutRecord {
        let exercises = entries.map { name, sets, rpe in
            var e = ExerciseEntry(exercise: name, sets: (0..<sets).map { SetRecord(id: UUID(), roundNo: $0 + 1, kind: .working, status: .completed, reps: 10) }
                                  + [SetRecord(id: UUID(), roundNo: 1, kind: .ramp, status: .completed, reps: 5)])
            e.effortRPE = rpe
            return e
        }
        return WorkoutRecord(id: UUID(), name: "W", status: .completed, source: .app, startedAt: now.addingTimeInterval(-hoursAgo * 3600),
                             blocks: [BlockRecord(kind: .single, rounds: 1, exercises: exercises)])
    }

    func recovery(_ w: [WorkoutRecord]) -> [Muscle: MuscleRecovery] {
        Dictionary(uniqueKeysWithValues: Recovery.compute(w, library: library, now: now).map { ($0.muscle, $0) })
    }

    @Test func historyDipsAtEachWorkoutAndRecovers() {
        let w = [workout(hoursAgo: 24 * 9, [("Chest Press", 6, 8)]), workout(hoursAgo: 48, [("Chest Press", 6, 8)])]
        let h = Recovery.history(w, library: library, muscle: .chest, from: now.addingTimeInterval(-7 * 86_400), to: now)
        // The workout 9 days back is before the chart but still weighs on its first hours.
        #expect(h.workouts.count == 1 && h.workouts[0].sets == 6)
        #expect(h.points.first!.freshness > 0.8 && h.points.first!.freshness < 0.95)
        let dip = h.points.first { $0.date == now.addingTimeInterval(-48 * 3600) }!
        #expect(abs(dip.freshness - 0.4) < 0.01)
        #expect(h.points.last!.date == now)
        #expect(abs(h.points.last!.freshness - recovery(w)[.chest]!.freshness) < 0.001)
        #expect(zip(h.points, h.points.dropFirst()).allSatisfy { $0.date <= $1.date })
    }

    @Test func historyListsWhatLoadedTheMuscleNewestFirst() {
        let w = [workout(hoursAgo: 72, [("Chest Press", 4, 8)]), workout(hoursAgo: 24, [("Upright Bike", 2, nil)])]
        let ride = Activity(date: now.addingTimeInterval(-2 * 3600), kind: .other, name: "Cycling", minutes: 30)
        let quads = Recovery.history(w, library: library, muscle: .quads, from: now.addingTimeInterval(-7 * 86_400), to: now, cardio: [ride])
        #expect(quads.entries.map(\.name) == ["Cycling", "Upright Bike"])
        #expect(quads.entries[0].fromHealth && !quads.entries[1].fromHealth)
        let triceps = Recovery.history(w, library: library, muscle: .triceps, from: now.addingTimeInterval(-7 * 86_400), to: now)
        #expect(triceps.entries.count == 1 && triceps.entries[0].sets == 2)   // secondary counts half
    }

    @Test func hardSetsFadeOverTwoDays() {
        let fresh = recovery([workout(hoursAgo: 0, [("Chest Press", 6, 8)])])
        #expect(fresh[.chest]!.percent == 40)                 // ramps don't count
        #expect(fresh[.chest]!.status == .fatigued)
        #expect(fresh[.triceps]!.load == 3)                    // secondary counts half
        #expect(fresh[.chest]!.lastExercises == ["Chest Press"])
        #expect(fresh[.quads]!.status == .ready && fresh[.quads]!.lastTrained == nil)
        let ready = fresh[.chest]!.readyAt!.timeIntervalSince(now) / 3600
        #expect(ready > 50 && ready < 56)                      // ~2 days to 90%

        #expect((70...76).contains(recovery([workout(hoursAgo: 24, [("Chest Press", 6, 8)])])[.chest]!.percent))
        #expect(recovery([workout(hoursAgo: 60, [("Chest Press", 6, 8)])])[.chest]!.status == .ready)
        #expect(recovery([workout(hoursAgo: 24 * 8, [("Chest Press", 20, 9)])])[.chest]!.load == 0)   // outside the week
    }

    @Test func easySetsCardioAndDuplicatesWeighLess() {
        let r = recovery([workout(hoursAgo: 0, [("Chest Press", 5, 5), ("Bicep Curl", 4, nil), ("Upright Bike", 1, nil)])])
        #expect(abs(r[.chest]!.load - 3) < 0.001)              // RPE 5 = more than 3 RIR: 60%
        #expect(r[.biceps]!.load == 4)                         // listed as primary and secondary: counted once
        #expect(abs(r[.quads]!.load - 0.3) < 0.001)            // cardio machine
    }

    @Test func loadAddsUpAcrossWorkouts() {
        let r = recovery([workout(hoursAgo: 0, [("Chest Press", 3, 8)]), workout(hoursAgo: 48, [("Chest Press", 3, 8)])])
        #expect(r[.chest]!.load > 3.5 && r[.chest]!.load < 3.7)
        #expect(r[.chest]!.lastSets == 3 && r[.chest]!.lastTrained == now)
        let groups = Recovery.groups(Array(r.values))
        #expect(groups.first { $0.group == .arms }!.freshness < 1)   // triceps from the press
        let lines = Recovery.lines(Array(r.values), now: now, calendar: Calendar(identifier: .gregorian))
        #expect(lines.first!.hasPrefix("- Chest: 64% (recovering; ready around "))
        #expect(lines.last!.hasPrefix("- Ready (90%+): ") && lines.last!.contains("Quads"))
    }
}
