import Foundation
import Testing
@testable import GymCore

@Suite struct Ordering {
    struct S { var name: String; var kind: SetType; var round: Int; var tag: String }
    func sets(_ name: String, ramps: Int, working: Int) -> [S] {
        (0..<ramps).map { S(name: name, kind: .ramp, round: 1, tag: "\(name)R\($0 + 1)") }
            + (0..<working).map { S(name: name, kind: .working, round: $0 + 1, tag: "\(name)W\($0 + 1)") }
    }
    func run(_ blocks: [ExecutionOrder.Block<S>]) -> [String] {
        ExecutionOrder.order(blocks, kind: \.kind, round: \.round).map { $0.set.tag + ($0.endsRound ? "|" : "") }
    }

    @Test func rampsLineUpToFinishTogetherThenWorkingSetsShareRounds() {
        // Bench with 2 ramps as its own block, then a superset of Pushdown (1 ramp in a ramp-only block) and Row.
        let blocks: [ExecutionOrder.Block<S>] = [
            .init(kind: .single, exercises: [("Pushdown", sets("P", ramps: 1, working: 0))]),
            .init(kind: .single, exercises: [("Row", sets("Q", ramps: 2, working: 0))]),
            .init(kind: .superset, exercises: [("Row", sets("Q", ramps: 0, working: 3)), ("Pushdown", sets("P", ramps: 0, working: 3))]),
        ]
        // Both ramp-only blocks join the superset (the plan format gives each superset exercise its own one).
        #expect(run(blocks) == ["QR1|", "QR2", "PR1|", "QW1", "PW1|", "QW2", "PW2|", "QW3", "PW3|"])
    }

    @Test func rampBlocksForOtherExercisesStayWhereTheyAre() {
        let blocks: [ExecutionOrder.Block<S>] = [
            .init(kind: .single, exercises: [("Bench", sets("B", ramps: 2, working: 0))]),
            .init(kind: .single, exercises: [("Row", sets("Q", ramps: 1, working: 0))]),
            .init(kind: .superset, exercises: [("Row", sets("Q", ramps: 0, working: 2)), ("Pushdown", sets("P", ramps: 0, working: 2))]),
            .init(kind: .single, exercises: [("Curl", sets("C", ramps: 1, working: 0))]),
        ]
        #expect(run(blocks) == ["BR1|", "BR2|", "QR1|", "QW1", "PW1|", "QW2", "PW2|", "CR1|"])
    }

    @Test func consecutiveRampBlocksBeforeASupersetJoinIt() {
        let blocks: [ExecutionOrder.Block<S>] = [
            .init(kind: .single, exercises: [("Row", sets("Q", ramps: 2, working: 0))]),
            .init(kind: .superset, exercises: [("Row", sets("Q", ramps: 0, working: 2)),
                                               ("Pushdown", sets("P", ramps: 1, working: 2))]),
        ]
        #expect(run(blocks) == ["QR1|", "QR2", "PR1|", "QW1", "PW1|", "QW2", "PW2|"])
    }

    @Test func unevenWorkingSetsFinishInTheSameRound() {
        let blocks: [ExecutionOrder.Block<S>] = [
            .init(kind: .superset, exercises: [("A", sets("A", ramps: 0, working: 3)), ("B", sets("B", ramps: 0, working: 2))]),
        ]
        #expect(run(blocks) == ["AW1|", "AW2", "BW1|", "AW3", "BW2|"])
    }

    @Test func singleBlocksStayAsWritten() {
        let blocks: [ExecutionOrder.Block<S>] = [.init(kind: .single, exercises: [("Bench", sets("B", ramps: 2, working: 2))])]
        #expect(run(blocks) == ["BR1|", "BR2|", "BW1|", "BW2|"])
    }
}
