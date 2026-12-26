import Foundation
import Testing
@testable import GymCore

@Suite struct RideTests {
    @Test func namesABikeButNotABicycleCrunch() {
        #expect(Ride.named("Cycling", cardio: true) && Ride.named("Upright Bike", cardio: true))
        #expect(!Ride.named("Bicycle Crunch", cardio: false) && !Ride.named("Rowing", cardio: true))
    }

    @Test func onlyARideWithItsWarmUpsIsACycleForHealth() {
        #expect(Ride.isWhole([(false, [.mobility]), (true, [.warmup, .working])]))
        #expect(!Ride.isWhole([(true, [.warmup]), (false, [.working])]))
        #expect(!Ride.isWhole([(false, [.mobility])]))
    }

    @Test func aBikeSessionIsARideInTheCalendar() {
        func a(_ names: [String]) -> Activity { Activity.workout(date: .now, name: "Zone 2", exercises: names, minutes: 40, km: 0) }
        #expect(a(["Cycling", "Cat Cow"]).dayType == .cycleIndoor && a(["Cycling", "Cat Cow"]).name == "Cycling")
        #expect(a(["Cycling", "Bench Press"]).kind == .gym && a(["Bicycle Crunch"]).kind == .gym && a(["Cat Cow"]).kind == .gym)
    }

    @Test func levelChangesAreKeptWithTheirTimes() throws {
        var log = RideLog()
        log.change(at: 0, level: 5, rpm: nil)
        log.change(at: 60, level: 6, rpm: nil)
        log.change(at: 61, level: 7, rpm: nil)     // tapped on to 7: one change
        log.change(at: 90, level: 7, rpm: 90)
        #expect(log.text == "0:5:,60:7:,90:7:90")
        #expect(RideLog(log.text) == log)
        #expect(log.averageLevel(duration: 120) == 6)
        #expect(log.averageRpm(duration: 120) == 90)
        #expect(log.levelText(duration: 120) == "level 5-7")
        // Stopped before the change: only what was ridden counts.
        #expect(log.levelText(duration: 50) == "level 5")
        #expect(RideLog("rubbish") == nil && RideLog(nil) == nil)
    }

    @Test func tappingBackLeavesNoChange() {
        var log = RideLog()
        log.change(at: 0, level: 5, rpm: nil)
        log.change(at: 60, level: 6, rpm: nil)
        log.change(at: 62, level: 5, rpm: nil)
        #expect(log.text == "0:5:")
    }

    @Test func cadenceStartsAtTheTargetsMiddle() {
        #expect(Ride.stepRpm(nil, by: 1, low: 85, high: 95) == 90)
        #expect(Ride.stepRpm(90, by: -1, low: 85, high: 95) == 85)
        #expect(Ride.rpm(85, 95) == "85-95 rpm" && Ride.rpm(90, nil) == "90 rpm" && Ride.rpm(nil, nil) == nil)
        #expect(Ride.stepLevel(1, by: -1) == 1)
    }

    @Test func timesSkipPauses() {
        let end = Date(timeIntervalSince1970: 1000)
        // 120 s ridden, with a 30 s pause from 940 to 970: 30 s after it, 90 s before.
        let pause = DateInterval(start: Date(timeIntervalSince1970: 940), end: Date(timeIntervalSince1970: 970))
        func at(_ o: Double) -> Double { RideLog.date(o, duration: 120, end: end, pauses: [pause]).timeIntervalSince1970 }
        #expect(at(120) == 1000 && at(100) == 980 && at(60) == 910 && at(0) == 850)
    }

    private static let plan = """
        FormatVersion,PlanID,WorkoutName,Block,BlockType,RoundNo,Order,Exercise,SetType,SetNo,TargetDurationS,RestS,TargetLevel,TargetCadenceRpm
        1,R-1,Ride,1,single,1,1,Cycling,warmup,1,120,0,5,85-95
        1,R-1,Ride,1,single,1,1,Cycling,warmup,2,120,0,6,90
        """

    @Test func aPlansCadenceCanBeARange() throws {
        let result = PlanParser.parse(Self.plan)
        #expect(result.errors.isEmpty)
        let sets = WorkoutRecord(plan: try #require(result.plan)).allSets
        #expect(sets.map(\.targetCadenceRpm) == [85, 90] && sets.map(\.targetCadenceMaxRpm) == [95, nil])
        #expect(SyncSet(sets[0], order: 0).record.targetCadenceMaxRpm == 95)
        #expect(Spoken.target(sets[0]) == "2 minutes at level 5, 85 to 95 rpm")
        for bad in ["95-85", "fast"] {
            #expect(PlanParser.parse(Self.plan.replacingOccurrences(of: "85-95", with: bad)).errors.contains { $0.message.contains("TargetCadenceRpm") })
        }
    }

    @Test func theLogGoesThroughBackupAndSync() throws {
        var s = SetRecord(id: UUID(), roundNo: 1, kind: .working, status: .completed, durationS: 120)
        s.ride = "0:5:,60:6:90"
        #expect(SyncSet(s, order: 0).record.ride == s.ride)
        #expect(try JSONDecoder().decode(SetRecord.self, from: JSONEncoder().encode(s)).ride == s.ride)
    }
}
