import Foundation
import Testing
@testable import GymCore

@Suite struct SwimTests {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let t0 = Date(timeIntervalSince1970: 1_798_012_800) // 2026-12-23 08:00 UTC

    /// Lengths of 30 s, with a rest (seconds) after the given counts of lengths.
    private func swim(_ sets: [(n: Int, rest: Double)], stroke: [SwimStroke] = []) -> [SwimLength] {
        var t = t0.addingTimeInterval(20), out: [SwimLength] = []
        for (k, set) in sets.enumerated() {
            for _ in 0..<set.n {
                out.append(SwimLength(start: t, end: t.addingTimeInterval(30), stroke: k < stroke.count ? stroke[k] : .freestyle, strokes: 12, avgHR: 120, maxHR: 130))
                t += 30
            }
            t += set.rest
        }
        return out
    }

    private func plan(_ s: [(SwimSectionType, Int, Int)]) -> SwimPlan {
        SwimPlan(date: "2026-12-23", sections: s.map { SwimPlanSection(type: $0.0, lengths: $0.1, restS: $0.2) })
    }

    private func log(_ l: [SwimLength], _ p: SwimPlan?) -> SwimLog {
        SwimLog(id: UUID(), start: t0, end: l.last!.end.addingTimeInterval(15), poolLengthM: 25, lengths: l, plan: p, readAt: t0)
    }

    @Test func withoutAPlanEachRestStartsASection() {
        let s = SwimMatch.sections(swim([(8, 30), (4, 3), (4, 20), (2, 0)]), plan: nil)
        #expect(s.map(\.lengths) == [8, 8, 2])   // 3 s is a turn
        #expect(s.allSatisfy { $0.plannedID == nil })
        #expect(SwimMatch.sections([], plan: nil).isEmpty)
    }

    @Test func aSwimToPlanMatchesExactly() {
        let p = plan([(.warmUp, 8, 30), (.normal, 20, 60), (.push, 4, 60), (.coolDown, 6, 0)])
        let l = log(swim([(8, 32), (20, 58), (4, 61), (6, 0)]), p)
        #expect(l.sections.map(\.lengths) == [8, 20, 4, 6])
        #expect(l.sections.map(\.plannedID) == p.sections.map(\.id))
        #expect(l.sections.map(\.type) == [.warmUp, .normal, .push, .coolDown])
        #expect(l.sections.indices.allSatisfy { l.differences($0).isEmpty })
    }

    @Test func restsDecideTheSplitWhenTheCountsDiffer() {
        // Two short in the main section, one over in the push.
        let p = plan([(.warmUp, 8, 30), (.normal, 20, 60), (.push, 4, 60), (.coolDown, 6, 0)])
        let l = log(swim([(8, 30), (18, 60), (5, 45), (6, 0)]), p)
        #expect(l.sections.map(\.lengths) == [8, 18, 5, 6])
        #expect(l.differences(1) == ["plan 20 lengths"])
        #expect(l.differences(2) == ["plan 4 lengths", "rest 0:15 shorter"])
    }

    @Test func aStopInTheMiddleOfASectionStaysInIt() {
        let p = plan([(.warmUp, 8, 30), (.normal, 20, 60), (.push, 4, 0)])
        let l = log(swim([(8, 30), (9, 25), (11, 60), (4, 0)]), p)
        #expect(l.sections.map(\.lengths) == [8, 20, 4])
        #expect(l.figures(1).pausedS == 25)
        #expect(l.figures(1).swimS == 600)
    }

    @Test func skippedAndExtraSections() {
        let p = plan([(.warmUp, 8, 30), (.normal, 10, 60), (.push, 10, 60)])
        let short = log(swim([(8, 30), (10, 0)]), p)
        #expect(short.sections.map(\.lengths) == [8, 10, 0])
        #expect(short.differences(2) == ["skipped, plan 10 lengths"])
        let long = log(swim([(8, 30), (10, 60), (10, 60), (6, 0)]), p)
        #expect(long.sections.map(\.lengths) == [8, 10, 10, 6])
        #expect(long.sections[3].plannedID == nil)
        #expect(long.differences(3) == ["not in the plan"])
    }

    @Test func strokesSplitSectionsWithNoRestBetween() {
        var p = plan([(.normal, 10, 0), (.normal, 10, 0)])
        p.sections[1].stroke = .breaststroke
        let l = log(swim([(12, 0), (8, 0)], stroke: [.freestyle, .breaststroke]), p)
        #expect(l.sections.map(\.lengths) == [12, 8])
        #expect(l.figures(1).stroke == .breaststroke)
        // Swum in the wrong stroke, it's still the section he planned.
        let changed = log(swim([(10, 20), (10, 0)]), p)
        #expect(changed.sections.map(\.lengths) == [10, 10])
        #expect(changed.differences(1) == ["plan breaststroke"])
    }

    @Test func figures() {
        let l = log(swim([(8, 30), (4, 0)]), nil)
        let f = l.figures(0)
        #expect(f.distanceM == 200)
        #expect(f.pace == 120)
        #expect(f.swolf == 42)
        #expect(f.strokes == 96)
        #expect(f.avgHR == 120)
        #expect(f.restAfterS == 30)
        #expect(l.figures(1).restAfterS == nil)
        #expect(l.startS == 20)
        #expect(l.endS == 15)
        #expect(l.total.pausedS == 30)
    }

    @Test func correctionsKeepEveryLength() {
        var l = log(swim([(8, 30), (4, 30), (4, 0)]), nil)
        l.setLengths(0, 6)
        #expect(l.sections.map(\.lengths) == [6, 6, 4])
        l.setLengths(2, 5)   // the last takes from the one before
        #expect(l.sections.map(\.lengths) == [6, 5, 5])
        l.setLengths(0, 99)
        #expect(l.sections.map(\.lengths) == [11, 0, 5])
        l.split(0, after: 4)
        #expect(l.sections.map(\.lengths) == [4, 7, 0, 5])
        l.sections[1].interruptions = [.traffic]
        l.sections[2].interruptions = [.cramps]
        l.mergeNext(1)
        #expect(l.sections.map(\.lengths) == [4, 7, 5])
        #expect(l.sections[1].interruptions == [.traffic, .cramps])
        #expect(l.edited)
        let ok1 = l.setSections([SwimLogSection(lengths: 15)])
        #expect(!ok1)
        #expect(l.sections.count == 3)
    }

    @Test func rematchingLeavesCorrectedSwimsAlone() {
        var book = SwimBook()
        book.save(log(swim([(8, 30), (4, 0)]), nil))
        let p = plan([(.warmUp, 8, 30), (.push, 4, 0)])
        book.save(p)
        book.rematch(day: p.date, calendar: utc)
        #expect(book.logs[0].sections.map(\.type) == [.warmUp, .push])
        book.logs[0].setLengths(0, 7)
        book.plans = []
        book.rematch(day: p.date, calendar: utc)
        #expect(book.logs[0].sections.map(\.lengths) == [7, 5])
        #expect(book.logs[0].plan == p)
        // Heart rate arriving late keeps his corrections; a different number of lengths can't.
        var late = book.logs[0]
        late.update(lengths: late.lengths, readAt: t0)
        #expect(late.sections.map(\.lengths) == [7, 5])
        late.update(lengths: Array(late.lengths.dropLast()), readAt: t0)
        #expect(late.sections.reduce(0) { $0 + $1.lengths } == 11)
    }

    @Test func onePlanADayAndEstimate() {
        var book = SwimBook()
        book.save(plan([(.normal, 10, 0)]))
        let p = plan([(.normal, 20, 60), (.push, 4, 30)])
        book.save(p)
        #expect(book.plans == [p])
        #expect(p.lengths == 24)
        #expect(p.estimatedS(pace: [.push: 100], usual: 120) == 600 + 100 + 60)
        #expect(book.paces().usual == 150)
    }

    @Test func claudesPlanAndSections() throws {
        var book = SwimBook()
        book.save(log(swim([(8, 30), (4, 0)]), nil))
        let id = UUID().uuidString
        let sections = JSONValue.array([
            .object(["type": .string("warm-up"), "lengths": .number(8), "restS": .number(30)]),
            .object(["type": .string("push"), "lengths": .number(4), "stroke": .string("backstroke"), "note": .string("hard")]),
        ])
        let add = SyncChange(seq: 1, workoutUid: SyncChange.library, target: .swimPlan, targetKey: id, op: .insert, before: nil,
                             after: ["doc": .object(["date": .string("2026-12-24"), "sections": sections])])
        let ok2 = book.apply(add)
        #expect(ok2)
        #expect(book.plans[0].sections.map(\.lengths) == [8, 4])
        #expect(book.plans[0].sections[1].stroke == .backstroke)
        let move = SyncChange(seq: 2, workoutUid: SyncChange.library, target: .swimPlan, targetKey: id, op: .update,
                              before: ["date": .string("2026-12-24")], after: ["date": .string("2026-12-25")])
        let ok3 = book.apply(move)
        #expect(ok3)
        #expect(book.plans[0].date == "2026-12-25")
        #expect(book.plans[0].sections.map(\.lengths) == [8, 4])
        let ok4 = book.apply(move.inverse)
        #expect(ok4)
        #expect(book.plans[0].date == "2026-12-24")
        let ok5 = book.apply(add.inverse)
        #expect(ok5)
        #expect(book.plans.isEmpty)

        // The uploaded sections read back as the same split, and a repeated detected stroke isn't kept as his own.
        let item = book.logs[0].syncItem()
        var up = SyncChange(seq: 3, workoutUid: SyncChange.library, target: .swimLog, targetKey: item.key, op: .update, before: nil,
                            after: ["sections": item.doc["sections"]!])
        let ok6 = book.apply(up)
        #expect(ok6)
        #expect(book.logs[0].sections.map(\.lengths) == [8, 4])
        #expect(book.logs[0].sections[0].stroke == nil)
        up.after = ["sections": .array([.object(["type": .string("push"), "lengths": .number(3)])])]
        let ok7 = book.apply(up)
        #expect(!ok7)
    }

    @Test func contextAndBackup() throws {
        var book = SwimBook()
        let p = plan([(.warmUp, 8, 30), (.push, 6, 0)])
        book.save(p)
        #expect(book.contextLines(today: "2026-12-23", calendar: utc).last
            == "- Planned 2026-12-23: 14 lengths, 350 m: Warm-up 8 lengths freestyle, rest 0:30; Push 6 lengths freestyle")
        book.save(log(swim([(8, 45), (4, 0)]), p))
        book.logs[0].sections[1].interruptions = [.traffic]
        let lines = book.contextLines(today: "2026-12-23", calendar: utc)
        #expect(!lines.contains { $0.hasPrefix("- Planned") })
        #expect(lines.contains("- Swum 2026-12-23: 12 lengths, 300 m, 2:00/100 m, resting 0:45"))
        #expect(lines.contains("  - Push: 4 lengths freestyle, 2:00/100 m, HR 120 (max 130), SWOLF 42 | plan 6 lengths | traffic"))
        #expect(lines.last == "- Push freestyle: 2026-12-23 4 lengths, 2:00/100 m, HR 120, SWOLF 42")
        #expect(SwimBook().contextLines(today: "2026-12-23").isEmpty)

        var b = Backup(exportedAt: t0, library: [], workouts: [])
        b.swims = book
        #expect(try Backup.read(try b.json()).swims == book)
    }

    @Test func aLongSwimMatchesQuickly() {
        let sets = (0..<30).map { _ in (n: 10, rest: 20.0) }
        let p = plan((0..<30).map { _ in (.normal, 10, 20) })
        #expect(SwimMatch.sections(swim(sets), plan: p).map(\.lengths) == Array(repeating: 10, count: 30))
    }

    /// His swim of 23 Dec: the first two lengths recorded as one, of 76 s and 26 strokes.
    private var merged: [SwimLength] {
        var l = swim([(1, 0), (2, 40), (8, 0)])
        l[0] = SwimLength(start: l[0].start.addingTimeInterval(-46), end: l[0].end, stroke: .freestyle, strokes: 26, swolf: 101, avgHR: 85, maxHR: 90)
        return l
    }

    @Test func aMergedLengthSplitsInTwoAndJoinsBack() {
        var l = log(merged, nil)
        let before = l
        #expect(l.sections.map(\.lengths) == [3, 8])
        #expect(l.looksMerged(0) && !l.looksMerged(1))
        l.splitLength(0)
        #expect(l.lengths.count == 12 && l.sections.map(\.lengths) == [4, 8])
        #expect(l.lengths[0].seconds == 38 && l.lengths[0].strokes == 13 && l.lengths[0].swolf == 51 && l.lengths[0].avgHR == 85)
        #expect(l.lengths[1].end == before.lengths[0].end && l.lengths[2] == before.lengths[1])
        #expect(l.total.distanceM == 300 && l.total.swimS == before.total.swimS && l.total.strokes == before.total.strokes)
        #expect(l.parts(0) == 2 && l.parts(1) == 2 && l.parts(2) == nil && !l.looksMerged(0) && l.edited)
        l.splitLength(1)
        #expect(l.parts(0) == 3 && l.lengths.count == 13 && l.sections.map(\.lengths) == [5, 8])
        l.joinLength(2)
        #expect(l.lengths == before.lengths && l.sections == before.sections && l.splits == nil)
    }

    @Test func joiningAcrossSectionsKeepsTheCount() {
        var l = log(merged, nil)
        l.splitLength(0)
        l.split(0, after: 1)          // a new section starts between the two halves
        l.split(1, after: 1)
        #expect(l.sections.map(\.lengths) == [1, 1, 2, 8])
        l.joinLength(1)
        #expect(l.sections.map(\.lengths) == [1, 2, 8] && l.lengths == merged)
    }

    @Test func aSplitOutlastsReadingTheSwimAgain() throws {
        var l = log(merged, plan([(.warmUp, 4, 40), (.normal, 8, 0)]))
        l.splitLength(0)
        l.sections[0].type = .push
        var again = merged
        again[0].avgHR = 88
        l.update(lengths: again, readAt: t0)
        #expect(l.lengths.count == 12 && l.lengths[1].avgHR == 88 && l.sections[0].type == .push && l.parts(0) == 2)
        #expect(try JSONDecoder().decode(SwimLog.self, from: JSONEncoder().encode(l)) == l)
        l.match(l.plan)
        #expect(l.sections.map(\.lengths) == [4, 8])
        // Recorded differently now: the split no longer fits, so it goes.
        l.update(lengths: swim([(3, 40), (8, 0)]), readAt: t0)
        #expect(l.splits == nil && l.lengths.count == 11 && l.sections.map(\.lengths).reduce(0, +) == 11)

        l = log(merged, nil)
        l.splitLength(0)
        l.undoCorrections()
        #expect(l.lengths == merged && l.splits == nil && !l.edited && l.sections.map(\.lengths) == [3, 8])
    }

    @Test func aSwimSavedBeforeSplitsStillOpens() throws {
        let l = log(merged, nil)
        let json = try JSONEncoder().encode(l)
        #expect(!String(decoding: json, as: UTF8.self).contains("splits"))
        #expect(try JSONDecoder().decode(SwimLog.self, from: json) == l)
    }

    // MARK: Like with like, and the chart's measures

    private func typed(_ day: Int, pushS: Double, normalS: Double = 30) -> SwimLog {
        var l = swim([(4, 30), (8, 30), (2, 20), (2, 20)])
        for i in l.indices { l[i].end = l[i].start.addingTimeInterval(i >= 12 ? pushS : normalS); l[i].swolf = 12 + l[i].seconds }
        let shift = Double(day) * 86_400
        for i in l.indices { l[i].start += shift; l[i].end += shift }
        var log = SwimLog(id: UUID(), start: t0 + shift, end: l.last!.end, poolLengthM: 25, lengths: l, readAt: t0)
        for (i, t) in [SwimSectionType.warmUp, .normal, .push, .push].enumerated() { log.sections[i].type = t }
        return log
    }

    @Test func sectionsAreComparedByTypeAcrossSwims() {
        let old = typed(-14, pushS: 25), before = typed(-7, pushS: 23), now = typed(0, pushS: 21)
        let untyped = log(swim([(8, 30), (8, 0)]), nil)
        #expect(now.typed && !untyped.typed && untyped.byType.map(\.type) == [.normal])
        let types = now.byType
        #expect(types.map(\.type) == [.warmUp, .normal, .push] && types.map(\.setsText) == ["4 lengths", "8 lengths", "2 × 2 lengths"])
        #expect(types[2].pace == 84 && types[2].swolf == 33 && types[2].avgHR == 120 && types[1].pace == 120)

        var book = SwimBook()
        for l in [now, untyped, old, before] { book.save(l) }
        #expect(book.history(.push, .freestyle).map(\.id) == [old.id, before.id, now.id])
        #expect(book.history(.push, .backstroke).isEmpty)
        let usual = book.usual(.push, .freestyle, before: now.start)
        #expect(usual?.swims == 2 && usual?.figures.pace == 96)
        #expect(types[2].differences(from: usual!.figures) == ["0:12 faster", "SWOLF 3 lower"])
        #expect(types[1].differences(from: book.usual(.normal, .freestyle, before: now.start)!.figures).isEmpty)
        #expect(book.usual(.push, .freestyle, before: old.start) == nil)
        #expect(book.typeLines(calendar: utc).last == "- Push freestyle: 2026-12-23 2 × 2 lengths, 1:24/100 m, HR 120, SWOLF 33; 2026-12-16 2 × 2 lengths, 1:32/100 m, HR 120, SWOLF 35; 2026-12-09 2 × 2 lengths, 1:40/100 m, HR 120, SWOLF 37")
        #expect(SwimBook(logs: [untyped]).typeLines().isEmpty)
    }

    @Test func aMeasureIsBrokenAtRestsAndScaledToItsOwnRange() throws {
        let l = typed(0, pushS: 21)
        let speed = try #require(SwimTrace(.speed, of: l))
        #expect(speed.runs.map(\.count) == [4, 8, 2, 2])
        #expect(speed.low == 25.0 / 30 && speed.high == 25.0 / 21 && speed.place(25.0 / 21) == 1 && speed.place(9) == 1 && speed.place(0) == 0)
        #expect(SwimMeasure.speed.text(speed.value(at: 1)) == "1:24 /100 m" && SwimMeasure.speed.text(speed.low, unit: false) == "2:00")
        // Every length the same still has a scale, and nothing recorded has no line.
        let strokes = try #require(SwimTrace(.strokes, of: l))
        #expect(strokes.low < 12 && strokes.high > 12)
        var bare = swim([(4, 0)])
        for i in bare.indices { bare[i].swolf = nil }
        #expect(SwimTrace(.swolf, of: log(bare, nil)) == nil)
    }
}
