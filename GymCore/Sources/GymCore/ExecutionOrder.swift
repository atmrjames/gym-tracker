import Foundation

/// The order sets are done in during a workout (James, 11 Dec): in a superset or circuit, the exercise with the
/// most ramps starts and the others join so every exercise's ramps finish in the same round; then the working
/// sets go round by round, again lined up to finish together. Ramp-only blocks just before a superset (the plan
/// format's way of giving a superset exercise its ramps) are pulled into it. Single blocks are done as written.
public enum ExecutionOrder {
    public struct Block<T> {
        public var kind: BlockType
        public var exercises: [(name: String, sets: [T])]
        public init(kind: BlockType, exercises: [(name: String, sets: [T])]) { self.kind = kind; self.exercises = exercises }
    }

    public struct Step<T> {
        public var set: T
        /// False when another exercise in the same superset round comes next (no rest between them by default).
        public var endsRound: Bool
    }

    public static func order<T>(_ blocks: [Block<T>], kind: (T) -> SetType, round: (T) -> Int) -> [Step<T>] {
        func isPrep(_ k: SetType) -> Bool { k == .ramp || k == .warmup }
        func key(_ name: String) -> String { name.lowercased() }
        var steps: [Step<T>] = []
        var waiting: [(name: String, sets: [T])] = []   // a run of ramp-only blocks, waiting to see what follows
        func flush() {
            steps += waiting.flatMap(\.sets).map { Step(set: $0, endsRound: true) }
            waiting = []
        }
        for block in blocks {
            if block.kind == .single {
                if block.exercises.count == 1, !block.exercises[0].sets.isEmpty,
                   block.exercises[0].sets.allSatisfy({ isPrep(kind($0)) }) {
                    waiting.append(block.exercises[0])
                    continue
                }
                flush()
                steps += block.exercises.flatMap(\.sets).map { Step(set: $0, endsRound: true) }
                continue
            }
            // Ramp-only blocks for exercises in this superset join it; any others are done first, as written.
            let names = Set(block.exercises.map { key($0.name) })
            var carried: [String: [T]] = [:]
            let kept = waiting.filter { !names.contains(key($0.name)) }
            for w in waiting where names.contains(key(w.name)) { carried[key(w.name), default: []] += w.sets }
            waiting = kept
            flush()
            let prep = block.exercises.map { e in (carried[key(e.name)] ?? []) + e.sets.filter { isPrep(kind($0)) } }
            let work = block.exercises.map { e in e.sets.filter { !isPrep(kind($0)) }.sorted { round($0) < round($1) } }
            steps += lined(prep) + lined(work)
        }
        flush()
        return steps
    }

    /// Round by round, each exercise joining late enough to finish in the last round.
    static func lined<T>(_ perExercise: [[T]]) -> [Step<T>] {
        let rounds = perExercise.map(\.count).max() ?? 0
        var out: [Step<T>] = []
        for r in 0..<rounds {
            var inRound: [T] = []
            for sets in perExercise where r >= rounds - sets.count { inRound.append(sets[r - (rounds - sets.count)]) }
            out += inRound.enumerated().map { Step(set: $1, endsRound: $0 == inRound.count - 1) }
        }
        return out
    }
}
