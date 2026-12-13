import Foundation
import Testing
@testable import GymCore

@Suite struct CloudSyncTests {
    private let sydney = TimeZone(identifier: "Australia/Sydney")!

    private func record() -> WorkoutRecord {
        let start = Date(timeIntervalSince1970: 1797019200) // 2026-12-12T07:00+11:00
        var bench = ExerciseEntry(exercise: "Machine Bench Press", weightMode: .stack, sets: [
            SetRecord(id: StableID.make("s1"), roundNo: 1, kind: .ramp, status: .completed, reps: 6, weightKg: 85),
            SetRecord(id: StableID.make("s2"), roundNo: 1, kind: .working, targetReps: RepRange(min: 10, max: 12),
                      status: .completed, reps: 10, weightKg: 155),
        ])
        bench.effortRPE = 8
        var w = WorkoutRecord(id: StableID.make("w1"), name: "Push", status: .completed, source: .app, startedAt: start, blocks: [
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Wall Slide Stretch", sets: [
                SetRecord(id: StableID.make("s0"), roundNo: 1, kind: .mobility, status: .completed, durationS: 60)])]),
            BlockRecord(kind: .single, rounds: 1, linkedTo: 0, exercises: [bench]),
        ])
        w.endedAt = start.addingTimeInterval(3000)
        w.sessionRPE = 7
        return w
    }

    @Test func workoutDocUsesLocalTimesAndOneBasedPositions() throws {
        let doc = SyncWorkout(record(), updatedAt: Date(timeIntervalSince1970: 1_797_110_000), timeZone: sydney)
        #expect(doc.startedAt == "2026-12-12T07:00:00+11:00")
        #expect(doc.blocks.map(\.order) == [1, 2])
        #expect(doc.blocks[1].linkedTo == 1)
        #expect(doc.blocks[1].exercises[0].sets.map(\.order) == [1, 2])
        #expect(doc.blocks[1].exercises[0].sets[1].targetRepsMax == 12)
        let json = String(decoding: try JSONEncoder().encode(doc), as: UTF8.self)
        #expect(json.contains("\"uid\":\"\(StableID.make("s2").uuidString)\""))
        #expect(!json.contains("deleted"))
    }

    @Test func roundTripsBackToTheRecord() {
        let r = record()
        let back = SyncWorkout(r, timeZone: sydney).record
        #expect(back.id == r.id)
        #expect(back.startedAt == r.startedAt && back.endedAt == r.endedAt)
        #expect(back.blocks[1].linkedTo == 0)
        #expect(back.allSets.map(\.id) == r.allSets.map(\.id))
        #expect(back.blocks[1].exercises[0].effortRPE == 8)
        #expect(back.blocks[1].exercises[0].sets[1].targetReps == RepRange(min: 10, max: 12))
    }

    @Test func fingerprintIgnoresUpdatedAtButNotEdits() {
        let a = SyncWorkout(record(), updatedAt: Date(timeIntervalSince1970: 0))
        let b = SyncWorkout(record(), updatedAt: Date())
        #expect(a.fingerprint == b.fingerprint)
        var r = record()
        r.blocks[1].exercises[0].sets[1].reps = 11
        #expect(SyncWorkout(r).fingerprint != a.fingerprint)
    }

    @Test func planUploadsOnlyChangesAndTombstones() {
        let plan = SyncPlan(items: ["a1", "b2", "c3"], uid: { String($0.prefix(1)) }, fingerprint: { $0 },
                            previous: ["a": "a1", "b": "old", "z": "z9"])
        #expect(plan.upload == ["b2", "c3"])
        #expect(plan.deleted == ["z"])
        #expect(plan.fingerprints == ["a": "a1", "b": "b2", "c": "c3"])
    }

    @Test func decodesTheWorkersChanges() throws {
        let json = """
        {"changes":[
          {"seq":4,"workoutUid":"W1","target":"set","targetKey":"S3","op":"update","before":{"reps":9,"note":null},"after":{"reps":10,"note":"miscounted"},"reason":"x","undoes":null,"createdAt":"2026-12-12T06:00:00.000Z","acked":false},
          {"seq":5,"workoutUid":"W1","target":"set","targetKey":"NEW","op":"insert","before":null,"after":{"blockOrder":2,"exerciseOrder":1,"set":{"uid":"NEW","order":3,"roundNo":1,"kind":"working","status":"completed","reps":8,"weightKg":155}}},
          {"seq":6,"workoutUid":"W1","target":"workout","targetKey":"W1","op":"update","before":{"deleted":null},"after":{"deleted":true}}
        ]}
        """
        struct Page: Decodable { var changes: [SyncChange] }
        let changes = try JSONDecoder().decode(Page.self, from: Data(json.utf8)).changes
        #expect(changes[0].after?["reps"]?.int == 10)
        #expect(changes[0].after?["note"]?.string == "miscounted")
        #expect(changes[0].before?["note"] == .null)
        #expect(changes[0].summary == "note blank → \"miscounted\", reps 9 → 10")
        let placed = try #require(changes[1].placedSet)
        #expect(placed.block == 2 && placed.exercise == 1 && placed.set.reps == 8 && placed.set.weightKg == 155)
        #expect(changes[1].inverse.op == .delete)
        #expect(changes[1].inverse.placedSet?.set.uid == "NEW")
        #expect(changes[2].summary == "Deleted the workout")
        #expect(SyncChange.exercisePosition("b12e3")! == (12, 3))
        #expect(SyncChange.exercisePosition("x1") == nil)
    }

    @Test func activityDocAndPlanOffer() throws {
        var a = Activity(date: Date(timeIntervalSince1970: 1797019200), kind: .run, name: "Outdoor Run", minutes: 31.234, km: 5.2345)
        a.healthID = StableID.make("hk")
        let doc = SyncActivity(a, timeZone: sydney)
        #expect(doc.uid == StableID.make("hk").uuidString)
        #expect(doc.minutes == 31.2 && doc.km == 5.23 && doc.date.hasPrefix("2026-12-12"))
        let offer = try JSONDecoder().decode(SyncPlanOffer.self, from: Data(#"{"plan_id":"P1","name":"Push","workout_date":"2026-12-14","note":null,"csv":"x","status":"pending"}"#.utf8))
        #expect(offer.isFor(day: "2026-12-14") && !offer.isFor(day: "2026-12-15"))
    }
}
