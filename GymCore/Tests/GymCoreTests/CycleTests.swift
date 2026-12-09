import Foundation
import Testing
@testable import GymCore

@Suite struct Cycle {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }
    func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 18))!)! }
    func gym(_ n: Int) -> Activity { Activity(date: day(n), kind: .gym, name: "Gym") }

    /// "x" active, "." rest; today is the last character.
    func status(_ pattern: String, extra: [Activity] = []) -> CycleStatus {
        let acts = pattern.enumerated().filter { $0.element == "x" }.map { gym($0.offset) }
        return CycleStatus.compute(acts + extra, today: day(pattern.count - 1), calendar: cal)
    }

    @Test func threeOnOneOffBuildsAStreak() {
        #expect(status("xxx.xxx.x") == CycleStatus(active: 1, restUsed: 0, streak: 2, longest: 2))
        #expect(status("xxx").restDue)
        #expect(status("xx.x.x.x") == CycleStatus(active: 2, restUsed: 1, streak: 1, longest: 1))   // flexible spacing
    }

    @Test func aThirdSpareRestDayBreaksTheStreak() {
        #expect(status("xxx.x..x.").streak == 1)          // two spare rests: still going
        #expect(status("xxx.x...x") == CycleStatus(active: 1, restUsed: 0, streak: 0, longest: 1))
        #expect(status("xxx.....x").streak == 0)          // a long break after a rest day breaks it too
    }

    @Test func todayIsNotARestDayYetAndSkippingTheRestDayStillCounts() {
        #expect(status("xx.").active == 2 && status("xx.").restUsed == 0)
        #expect(status("xxxx") == CycleStatus(active: 1, restUsed: 0, streak: 1, longest: 1))
    }

    @Test func whatCountsAsActive() {
        #expect(Activity(date: .now, kind: .walk, name: "Walk", minutes: 120, km: 9).counts == false)
        #expect(Activity(date: .now, kind: .walk, name: "Walk", km: 10.5).counts)
        #expect(Activity(date: .now, kind: .other, name: "Yoga", minutes: 19).counts == false)
        #expect(Activity(date: .now, kind: .other, name: "Yoga", minutes: 25).counts)
        #expect(Activity(date: .now, kind: .run, name: "Run", minutes: 5).counts)
        // A FitBod "Walking" session reads as a walk; a gym day with a walk in it is still gym.
        let walk = try! FitBod.parse(FitBod.columns.joined(separator: ",") + "\n2026-11-01 07:00:00 +0000,Walking, 0,0.0,3600.0,4000.0,0.0,0.0,false,, 0.0")
        #expect(Activity(workout: WorkoutRecord.fromFitBod(walk)[0])?.kind == .walk)
        #expect(status(".x.", extra: [Activity(date: day(0), kind: .walk, name: "Walk", km: 3)]).active == 1)
        let marks = ActivityCalendar.marks([gym(0), Activity(date: day(0), kind: .run, name: "Run"), Activity(date: day(1), kind: .walk, name: "W", km: 2)], calendar: cal)
        #expect(marks[cal.startOfDay(for: day(0))] == .gym && marks[cal.startOfDay(for: day(1))] == .notCounted)
    }
}
