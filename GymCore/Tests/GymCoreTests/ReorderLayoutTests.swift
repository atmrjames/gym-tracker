import Testing
@testable import GymCore

@Suite struct ReorderLayoutTests {
    /// Stretch, bench, a superset of two, leg extension.
    let l = ReorderLayout([.init(count: 1, warmUp: true), .init(count: 1), .init(count: 2), .init(count: 1)])

    @Test func everySlotCanBeReached() {
        let bench = ReorderLayout.Moving.exercise(block: 1, index: 0)
        for s in [ReorderLayout.Slot.before(0), .before(3), .before(4), .into(block: 2, index: 0), .into(block: 2, index: 1), .into(block: 2, index: 2)] {
            #expect(l.slot(at: l.y(of: s), moving: bench) == s)
        }
        #expect(l.slot(at: -500, moving: bench) == .before(0))
        #expect(l.slot(at: 5000, moving: bench) == .before(4))
    }

    @Test func stayingPutIsNoMove() {
        for m in [ReorderLayout.Moving.block(2), .exercise(block: 1, index: 0), .exercise(block: 2, index: 1)] {
            #expect(l.slot(at: l.middle(of: m), moving: m) == nil)
        }
        // Out of the superset, to just above or below it, is a move.
        #expect(l.slot(at: l.y(of: .before(2)), moving: .exercise(block: 2, index: 0)) == .before(2))
        #expect(l.slot(at: l.y(of: .before(3)), moving: .exercise(block: 2, index: 1)) == .before(3))
    }

    @Test func warmUpsAndWholeSupersetsStayOut() {
        for m in [ReorderLayout.Moving.exercise(block: 0, index: 0), .block(3)] {
            if case .into = l.slot(at: l.y(of: .into(block: 2, index: 1)), moving: m) { Issue.record("went into a superset") }
        }
    }

    @Test func longWorkoutsFit() {
        let long = ReorderLayout(Array(repeating: .init(count: 2), count: 10), available: 600)
        #expect(long.height <= 600.01)
    }
}
