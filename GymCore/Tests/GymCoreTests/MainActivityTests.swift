import Foundation
import Testing
@testable import GymCore

@Suite struct MainActivityTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }
    var day: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 26))! }
    func at(_ h: Int, _ m: Int, _ kind: Activity.Kind, _ name: String, _ minutes: Double, _ kcal: Double?, s: Int = 0) -> Activity {
        var a = Activity(date: day.addingTimeInterval(Double(h * 3600 + m * 60 + s)), kind: kind, name: name, minutes: minutes)
        a.calories = kcal
        if name == "Cycling" { a.indoor = true }
        return a
    }
    /// James's Saturday: a walk, a warm-up ride, wall sits in the gym app, then an hour on the bike.
    var saturday: [Activity] {
        [at(13, 27, .walk, "Walking", 52.3, 202, s: 22), at(17, 59, .other, "Cycling", 2.8, 20, s: 44),
         at(18, 2, .gym, "Knee Rehab: Wall Sits", 7, nil, s: 33), at(18, 10, .other, "Cycling", 60, 587, s: 46)]
    }
    func main(_ log: [Activity], _ pick: DayPlan? = nil) -> Activity? {
        MainActivity.byDay(log, picks: pick.map { [DayPlan.key(day, calendar: cal): $0] } ?? [:], calendar: cal)[day]
    }

    @Test func theMostCaloriesWins() {
        #expect(main(saturday)?.minutes == 60)
        #expect(main(saturday.reversed())?.minutes == 60)
        #expect(ActivityCalendar.marks(saturday, calendar: cal)[day] == .other)
        #expect(main([at(8, 0, .gym, "Push", 60, 350), at(18, 0, .run, "Running", 30, 300)])?.kind == .gym)
    }

    @Test func aLightWorkoutOnlyWinsWhenNothingCounts() {
        #expect(main([at(8, 0, .walk, "Walking", 120, 500), at(18, 0, .gym, "Push", 30, 150)])?.kind == .gym)
        #expect(main([at(8, 0, .walk, "Walking", 120, 500), at(9, 0, .golf, "Golf", 200, 700)])?.kind == .golf)
    }

    @Test func gymWithoutCaloriesOrTimesIsAUsualSession() {
        #expect(main([at(8, 0, .gym, "FitBod", 0, nil), at(18, 0, .run, "Running", 20, 200)])?.kind == .gym)
    }

    @Test func aPickWinsWhenItWasDone() {
        #expect(main(saturday, .gym)?.kind == .gym)
        #expect(main(saturday, .walk)?.kind == .walk)
        // A light one can stand for the day, which still counts as active.
        #expect(ActivityCalendar.marks(saturday, picks: [DayPlan.key(day, calendar: cal): .walk], calendar: cal)[day] == .other)
        // The longer of two rides stands for the ride, whichever kind of ride was picked.
        #expect(main(saturday, .cycleOutdoor)?.minutes == 60)
        #expect(main(saturday, .swim)?.minutes == 60)
    }

    @Test func typesToPickFrom() {
        #expect(MainActivity.types(on: day, in: saturday, calendar: cal) == [.cycleIndoor, .walk, .gym])
    }

    @Test func ridesOneAfterTheOtherAreTwo() {
        func same(_ a: Activity, _ b: Activity) -> Bool { Activity.sameSession(a.date, a.end, b.date, b.end) }
        #expect(!same(saturday[1], saturday[3]))
        #expect(same(at(8, 0, .run, "Running", 40, 1), at(8, 5, .run, "Running", 40, 1)))   // overlapping copies
        #expect(same(at(8, 0, .run, "Running", 0, 1), at(8, 10, .run, "Running", 40, 1)))   // one has no length
        #expect(!same(at(8, 0, .run, "Running", 0, 1), at(8, 20, .run, "Running", 40, 1)))
    }
}
