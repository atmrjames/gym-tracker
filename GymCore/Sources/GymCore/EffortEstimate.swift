import Foundation

/// A suggested whole-workout effort on Apple's 1 to 10 scale (James, 15 Dec: estimate my effort and pre-fill it).
/// Learnt from the efforts he has given before, against what each session was like: how hard the exercises felt
/// (their RIR, as RPE), how many working sets, how long, and his heart rate during the sets.
public struct EffortModel: Sendable, Equatable {
    /// Weights for [1, exercise RPE, sets / 20, minutes / 60, set HR / 100]; nil until there are enough ratings.
    public var weights: [Double]?
    public var samples = 0

    public init() {}

    static func features(_ w: WorkoutRecord) -> [Double]? {
        let entries = w.blocks.flatMap(\.exercises)
        let rpes = entries.compactMap(\.effortRPE)
        let working = w.allSets.filter { $0.status == .completed && $0.kind == .working }
        guard !rpes.isEmpty, !working.isEmpty else { return nil }
        let rpe = rpes.reduce(0, +) / Double(rpes.count)
        let minutes: Double
        if let s = w.startedAt, let e = w.endedAt { minutes = e.timeIntervalSince(s) / 60 } else { minutes = Double(working.count) * 3 }
        let hrs = working.compactMap(\.avgHR)
        let hr = hrs.isEmpty ? 110 : hrs.reduce(0, +) / Double(hrs.count)
        return [1, rpe, Double(working.count) / 20, minutes / 60, hr / 100]
    }

    /// Ridge least squares over finished workouts he rated himself; needs at least 8.
    public static func learn(_ workouts: [WorkoutRecord]) -> EffortModel {
        var rows: [[Double]] = [], ys: [Double] = []
        for w in workouts where w.status == .completed {
            guard let y = w.sessionRPE, let x = features(w) else { continue }
            rows.append(x); ys.append(y)
        }
        var m = EffortModel()
        m.samples = rows.count
        guard rows.count >= 8 else { return m }
        let n = rows[0].count
        var a = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        var b = [Double](repeating: 0, count: n)
        for (x, y) in zip(rows, ys) {
            for i in 0..<n { b[i] += x[i] * y; for j in 0..<n { a[i][j] += x[i] * x[j] } }
        }
        for i in 1..<n { a[i][i] += 1 }   // a little ridge keeps it steady with few ratings
        m.weights = solve(a, b)
        return m
    }

    /// The suggestion, 1 to 10, or nil when the workout has no exercise efforts yet.
    public func suggest(_ w: WorkoutRecord) -> Int? {
        guard let x = Self.features(w) else { return nil }
        let raw: Double
        if let weights { raw = zip(weights, x).map(*).reduce(0, +) }
        else { raw = x[1] - 1 }   // no history: a notch under how hard the exercises felt
        return Int(min(10, max(1, raw.rounded())))
    }

    /// Gaussian elimination with partial pivoting.
    static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        var m = a, v = b
        let n = v.count
        for c in 0..<n {
            guard let p = (c..<n).max(by: { abs(m[$0][c]) < abs(m[$1][c]) }), abs(m[p][c]) > 1e-9 else { return nil }
            m.swapAt(c, p); v.swapAt(c, p)
            for r in 0..<n where r != c {
                let f = m[r][c] / m[c][c]
                for k in c..<n { m[r][k] -= f * m[c][k] }
                v[r] -= f * v[c]
            }
        }
        return (0..<n).map { v[$0] / m[$0][$0] }
    }
}
