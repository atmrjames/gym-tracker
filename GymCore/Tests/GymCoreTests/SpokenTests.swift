import Foundation
import Testing
@testable import GymCore

struct SpokenTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Melbourne")!; return c }
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private func set(_ reps: Int? = nil, _ kg: Double? = nil, seconds: Double? = nil, metres: Double? = nil) -> SetRecord {
        SetRecord(id: UUID(), roundNo: 1, kind: .working, status: .completed, reps: reps, weightKg: kg, durationS: seconds, distanceM: metres)
    }

    @Test func completedSets() {
        #expect(Spoken.done([set(10, 65), set(10, 65), set(10, 65)]) == "3 sets of 10 reps at 65 kilos")
        #expect(Spoken.done([set(10, 65), set(10, 65), set(8, 65)]) == "3 sets at 65 kilos: 10, 10 and 8 reps")
        #expect(Spoken.done([set(10, 60), set(8, 62.5)]) == "2 sets: 10 reps at 60 kilos and 8 reps at 62.5 kilos")
        #expect(Spoken.done([set(12, 15)], perHand: true) == "12 reps at 15 kilos per hand")
        #expect(Spoken.done([set(12), set(10)]) == "2 sets: 12 and 10 reps")
        #expect(Spoken.done([set(12, 0)]) == "12 reps")
        #expect(Spoken.done([set(seconds: 45), set(seconds: 45)]) == "2 sets of 45 seconds")
        #expect(Spoken.done([set(seconds: 1500, metres: 3200)]) == "3.2 kilometres in 25 minutes")
        #expect(Spoken.done([]) == "")
    }

    @Test func sides() {
        var s = set(10, 12)
        s.repsRight = 8
        #expect(Spoken.done([s]) == "left 10, right 8 reps at 12 kilos")
        s.repsRight = 10
        #expect(Spoken.done([s]) == "10 reps each side at 12 kilos")
        s.weightKgRight = 10
        #expect(Spoken.done([s]) == "left 10 reps at 12 kilos, right 10 reps at 10 kilos")
    }

    @Test func nextSet() {
        var s = SetRecord(id: UUID(), roundNo: 1, kind: .working, targetReps: RepRange(min: 10, max: 12), targetWeightKg: 65, status: .planned)
        #expect(Spoken.next("Lat Pulldown", set: s, number: 2, of: 3) == "Lat Pulldown, set 2 of 3: 10 to 12 reps at 65 kilos.")
        s.reps = 11; s.weightKg = 60   // typed in already: that's what Log would log
        #expect(Spoken.next("Lat Pulldown", set: s, number: 2, of: 3) == "Lat Pulldown, set 2 of 3: 11 reps at 60 kilos.")
        let ramp = SetRecord(id: UUID(), roundNo: 1, kind: .ramp, targetReps: RepRange(min: 8, max: 8), targetWeightKg: 40, status: .planned)
        #expect(Spoken.next("Row", set: ramp, number: 1, of: 1, eachSide: true) == "Row, one warm-up set: 8 reps each side at 40 kilos.")
        let hold = SetRecord(id: UUID(), roundNo: 1, kind: .working, targetDurationS: 90, status: .planned)
        #expect(Spoken.next("Plank", set: hold, number: 1, of: 2) == "Plank, set 1 of 2: 1 minute 30 seconds.")
        let bare = SetRecord(id: UUID(), roundNo: 1, kind: .mobility, status: .planned)
        #expect(Spoken.next("Hip Circles", set: bare, number: 1, of: 1) == "Hip Circles.")
    }

    @Test func days() {
        let now = date(2026, 12, 23)
        #expect(Spoken.day(date(2026, 12, 23, 1), now: now, calendar: calendar) == "today")
        #expect(Spoken.day(date(2026, 12, 22, 23), now: now, calendar: calendar) == "yesterday")
        #expect(Spoken.day(date(2026, 12, 21), now: now, calendar: calendar) == "on Monday")
        #expect(Spoken.day(date(2026, 12, 16), now: now, calendar: calendar) == "on 16 December")
        #expect(Spoken.day(date(2025, 3, 2), now: now, calendar: calendar) == "on 2 March 2025")
    }

    @Test func durations() {
        #expect(Spoken.duration(1) == "1 second")
        #expect(Spoken.duration(60) == "1 minute")
        #expect(Spoken.duration(3900) == "1 hour 5 minutes")
    }
}

struct WorkoutSearchTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Melbourne")!; return c }
    private func hit(_ query: String) -> Bool {
        // Monday 14 December 2026
        WorkoutSearch.matches(.init(query), title: "Push day", exercises: ["Machine Bench Press", "Lat Pulldown"],
                              date: calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 18)), calendar: calendar)
    }

    @Test(arguments: ["push", "chest press", "lat pull", "december", "14 dec", "Dec 14th 2026", "monday", "lat pulldown december",
                      "my workouts with lat pulldown", "workouts", "", "push day on Monday"])
    func finds(_ query: String) { #expect(hit(query)) }

    @Test(arguments: ["leg press", "november", "15 december", "2025", "tuesday", "leg press december"])
    func leavesOut(_ query: String) { #expect(!hit(query)) }

    @Test func noDate() {
        #expect(!WorkoutSearch.matches(.init("december"), title: "Push", exercises: [], date: nil, calendar: calendar))
        #expect(WorkoutSearch.matches(.init("push"), title: "Push", exercises: [], date: nil, calendar: calendar))
    }

    @Test func closestExerciseFirst() {
        let items: [(name: String, aliases: [String])] = [("Seated Leg Curl", []), ("Bicep Curl", []), ("Curl", []), ("Preacher", ["Curl"]), ("Curl Bar Row", []), ("Row", [])]
        #expect(ExerciseSearch.ranked("curl", items, name: \.name, aliases: \.aliases).map(\.name)
                == ["Curl", "Preacher", "Curl Bar Row", "Seated Leg Curl", "Bicep Curl"])
    }
}
