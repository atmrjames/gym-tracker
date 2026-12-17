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

    @Test func beingOverAnExerciseOffersASuperset() {
        let bench = ReorderLayout.Moving.exercise(block: 1, index: 0)
        let mid = l.middle(of: .block(3))
        // At once: the upper half goes first, the lower half second.
        #expect(l.slot(at: mid - 8, moving: bench) == .into(block: 3, index: 0))
        #expect(l.slot(at: mid + 8, moving: bench) == .into(block: 3, index: 1))
        // Its very top and foot still drop above or below it.
        #expect(l.slot(at: l.cards[3].y + 2, moving: bench) == .before(3))
        #expect(l.slot(at: l.cards[3].y + l.cards[3].height - 2, moving: bench) == .before(4))
        // Never itself, a stretch, an existing superset (that has places of its own) or a whole superset.
        #expect(l.joined(at: l.middle(of: bench), moving: bench) == nil)
        #expect(l.joined(at: l.middle(of: .block(0)), moving: bench) == nil)
        #expect(l.joined(at: l.middle(of: .block(2)), moving: bench) == nil)
        #expect(l.joined(at: mid, moving: .block(2)) == nil)
        #expect(l.joined(at: mid, moving: .exercise(block: 0, index: 0)) == nil)
    }

    @Test func warmUpsAndWholeSupersetsStayOut() {
        for m in [ReorderLayout.Moving.exercise(block: 0, index: 0), .block(3)] {
            if case .into = l.slot(at: l.y(of: .into(block: 2, index: 1)), moving: m) { Issue.record("went into a superset") }
        }
    }

    @Test func longWorkoutsShrinkALittleThenScroll() {
        #expect(ReorderLayout(Array(repeating: .init(count: 1), count: 11), available: 600).height <= 600.01)
        #expect(ReorderLayout(Array(repeating: .init(count: 2), count: 10), available: 600).scale == 0.8)
    }

    /// The warm-up's blocks sit together as one card, and can still be reordered one by one (James, 18 Dec).
    @Test func warmUpsShareACard() {
        let l = ReorderLayout([.init(count: 1, warmUp: true), .init(count: 1, warmUp: true), .init(count: 1, warmUp: true), .init(count: 1)])
        #expect(l.cards.map(\.titled) == [true, false, false, false])
        #expect(l.cards.map(\.joinsBelow) == [true, true, false, false])
        #expect(l.cards[0].y + l.cards[0].height == l.cards[1].y)
        #expect(l.cards[3].y > l.cards[2].y + l.cards[2].height)
        #expect(l.slot(at: l.y(of: .before(2)), moving: .exercise(block: 0, index: 0)) == .before(2))
        #expect(!ReorderLayout([.init(count: 1, warmUp: true), .init(count: 1)]).cards[0].titled)
    }
}
