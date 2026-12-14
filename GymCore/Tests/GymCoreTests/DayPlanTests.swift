import Foundation
import Testing
@testable import GymCore

@Suite struct DayPlans {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }
    var today: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 15))! }
    func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: cal.startOfDay(for: today))! }
    func k(_ n: Int) -> String { DayPlan.key(day(n), calendar: cal) }

    @Test func keysRoundTrip() {
        #expect(k(0) == "2026-12-12")
        #expect(DayPlan.date(fromKey: "2026-12-14", calendar: cal) == day(2))
    }

    @Test func warnsWhenThePlanBreaksTheCycle() {
        // Gym, gym, run done; plan gym today: a 4th active day.
        let done = [day(-3): true, day(-2): true, day(-1): true]
        let w = DayPlan.warnings(plans: [k(0): .gym], done: done, from: today, calendar: cal)
        #expect(w.count == 1 && w[0].contains("4th active day"))
        // Rest today, then gym, gym, gym, rest: fine.
        let good = DayPlan.warnings(plans: [k(0): .rest, k(1): .gym, k(2): .gym, k(3): .run, k(4): .rest], done: done, from: today, calendar: cal)
        #expect(good.isEmpty)
        // Two rest days close together.
        let lazy = DayPlan.warnings(plans: [k(0): .rest, k(1): .gym, k(2): .rest], done: done, from: today, calendar: cal)
        #expect(lazy.count == 1 && lazy[0].contains("only 2 active days"))
        // Nothing planned: nothing to say.
        #expect(DayPlan.warnings(plans: [:], done: done, from: today, calendar: cal).isEmpty)
    }

    @Test func contextPackListsPlannedDays() {
        let md = ContextPack.markdown(.init(exportedAt: today, equipment: [], library: ExerciseLibrary([]), workouts: [],
                                            planned: [DayPlan.key(today): .rest, DayPlan.key(today.addingTimeInterval(86_400)): .run]))
        #expect(md.contains("## Planned days"))
        #expect(md.contains(": Rest") && md.contains(": Run"))
    }

    @Test func runIntensityFromHeartRate() {
        #expect(DayPlan.run(avgHR: nil) == .run)
        #expect(DayPlan.run(avgHR: 125) == .runZ2)
        #expect(DayPlan.run(avgHR: 143) == .runZ2)
        #expect(DayPlan.run(avgHR: 150) == .runZ3)
        #expect(DayPlan.run(avgHR: 165) == .runAllOut)
        #expect(DayPlan.runAllOut.active)
        #expect(!DayPlan.offered.contains(.run))
    }
}
