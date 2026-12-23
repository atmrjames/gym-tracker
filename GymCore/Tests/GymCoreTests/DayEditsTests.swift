import Foundation
import Testing
@testable import GymCore

@Suite struct DayEditsTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }
    var today: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15))! }
    func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: cal.startOfDay(for: today))! }
    func k(_ n: Int) -> String { DayPlan.key(day(n), calendar: cal) }
    func at(_ n: Int, _ kind: Activity.Kind, _ name: String = "x", minutes: Double = 40, km: Double = 0) -> Activity {
        Activity(date: day(n).addingTimeInterval(8 * 3600), kind: kind, name: name, minutes: minutes, km: km)
    }
    func marks(_ edits: [String: DayPlan], _ log: [Activity]) -> [Date: ActivityCalendar.Mark] {
        ActivityCalendar.marks(DayEdits.apply(edits, to: log, calendar: cal), calendar: cal)
    }

    @Test func aMissedDayKeepsTheStreak() {
        let log = [at(-5, .gym), at(-4, .gym), at(-3, .gym), at(-1, .gym)]
        #expect(CycleStatus.compute(log, today: today, calendar: cal).recent == [true, false, true])
        let fixed = DayEdits.apply([k(-2): .swim], to: log, calendar: cal)
        let s = CycleStatus.compute(fixed, today: today, calendar: cal)
        #expect(s.recent == [true, true, true] && s.restDue && s.streak == 3)
    }

    @Test func restReplacesWhatWasLogged() {
        let log = [at(-1, .gym), at(-1, .walk, km: 2), at(-2, .gym)]
        let m = marks([k(-1): .injured], log)
        #expect(m[day(-1)] == nil && m[day(-2)] == .gym)
    }

    @Test func anotherTypeReplacesTheDayButKeepsLightWorkouts() {
        let out = DayEdits.apply([k(-1): .swim], to: [at(-1, .gym), at(-1, .walk, km: 2)], calendar: cal)
        #expect(Set(out.map(\.kind)) == [.swim, .walk])
        #expect(marks([k(-1): .walk], [at(-1, .gym)])[day(-1)] == .notCounted)
    }

    @Test func theLoggedSessionOfThatTypeStays() {
        let run = at(-1, .run, km: 9)
        #expect(DayEdits.apply([k(-1): .runZ3], to: [run, at(-1, .gym)], calendar: cal) == [run])
        // Yoga is "other" already; a ride isn't.
        let yoga = at(-1, .other, "Yoga"), ride = at(-1, .other, "Cycling")
        #expect(DayEdits.apply([k(-1): .other], to: [yoga, ride], calendar: cal) == [yoga])
        #expect(DayEdits.apply([k(-1): .cycleIndoor], to: [yoga, ride], calendar: cal) == [ride])
        // Ten minutes of yoga doesn't count by itself; set as the day's activity, the day does.
        #expect(marks([k(-1): .other], [at(-1, .other, "Yoga", minutes: 10)])[day(-1)] == .other)
    }

    @Test func everyChoiceCountsAsItSays() {
        for p in DayPlan.allCases { #expect((marks([k(-1): p], [])[day(-1)].map { $0 != .notCounted } ?? false) == p.active, "\(p)") }
    }

    @Test func contextPackAndBackupCarryThem() throws {
        let md = ContextPack.markdown(.init(exportedAt: today, equipment: [], library: ExerciseLibrary([]), workouts: [],
                                            dayEdits: [k(-1): .swim, k(-60): .run]))
        #expect(md.contains("1 of the last 3 days active") && md.contains(": Swim") && !md.contains(": Run"))
        var b = Backup(exportedAt: today, library: [], workouts: [])
        b.dayEdits = [k(-1): "swim"]
        #expect(try Backup.read(b.json()).dayEdits == [k(-1): "swim"])
        b.dayEdits = nil
        #expect(try Backup.read(b.json()).dayEdits == nil)
    }

    @Test func aPlanIsDoneOnceItsTypeIsLogged() {
        func done(_ p: DayPlan, _ log: [Activity]) -> Bool { p.isDone(on: day(0), in: log, calendar: cal) }
        #expect(done(.swim, [at(0, .swim)]))
        #expect(!done(.swim, [at(-1, .swim), at(0, .gym)]))
        #expect(done(.runZ2, [at(0, .run)]))
        #expect(done(.cycleIndoor, [at(0, .other, "Cycling")]) && done(.cycleOutdoor, [at(0, .other, "Hand Cycling")]))
        #expect(!done(.cycleIndoor, [at(0, .other, "Yoga")]) && !done(.other, [at(0, .other, "Cycling")]))
        #expect(done(.other, [at(0, .other, "Yoga")]))
        #expect(!done(.rest, [at(0, .gym)]) && !done(.sick, []))
    }
}
