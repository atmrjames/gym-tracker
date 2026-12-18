import Foundation

/// Works out when each set really started and ended from the Watch's motion (James, 15 Dec: use the Watch's
/// motion and heart rate to detect the actual rest between sets).
///
/// Second version (James, 18 Dec), tuned on his 18 Dec recording. The first went by acceleration alone, which
/// slow dumbbell work barely raises (controlled curls and RDLs looked like standing still), and it took the wrist
/// raise to log as the set. Now each second is scored on how much the wrist turns, tilts and accelerates, each
/// against the workout's own quiet and busy levels; the ~10 s before each log, where he raises the wrist and taps,
/// is left out; and short pauses are bridged, so alternating-arm curls (the Watch's arm rests while the other
/// works) stay one set. On 11 hand-marked sets the start and end were a median 4–5 s out (the first version: 17 s).
/// Sets where the Watch's hand holds a handle (knee raises, calf raises) barely move it and get no span.
public enum RestDetector {
    public struct Recording: Sendable {
        public var start: Double              // unix seconds
        /// Per second from the start: rotation rate (rad/s), user acceleration (g), and how far the gravity
        /// direction swung within the second (the wrist tilting).
        public var rotation: [Double]
        public var acceleration: [Double]
        public var tilt: [Double]
        public init(start: Double, rotation: [Double], acceleration: [Double], tilt: [Double]) {
            self.start = start; self.rotation = rotation; self.acceleration = acceleration; self.tilt = tilt
        }
        /// One movement measure for every second, as tests and older callers have it.
        public init(start: Double, intensity: [Double]) {
            self.init(start: start, rotation: intensity, acceleration: intensity, tilt: intensity)
        }
        public var seconds: Int { min(rotation.count, acceleration.count, tilt.count) }
    }

    public struct Span: Equatable, Sendable {
        public var start: Date
        public var end: Date
        public init(start: Date, end: Date) { self.start = start; self.end = end }
    }

    /// Reads a MotionRecorder file: a JSON header line, then Float32 records (t, ax, ay, az, rx, ry, rz, gx, gy, gz).
    public static func read(_ data: Data) -> Recording? {
        guard let nl = data.firstIndex(of: 0x0A),
              let header = try? JSONSerialization.jsonObject(with: data[data.startIndex..<nl]) as? [String: Any],
              let start = header["start"] as? Double else { return nil }
        let body = data[data.index(after: nl)...]
        let n = body.count / 40
        var rot: [Double] = [], acc: [Double] = [], counts: [Int] = []
        var gMax: [[Double]] = [], gMin: [[Double]] = []
        body.withUnsafeBytes { raw in
            for i in 0..<n {
                func f(_ k: Int) -> Double { Double(raw.loadUnaligned(fromByteOffset: i * 40 + k * 4, as: Float.self)) }
                let t = f(0)
                guard t >= 0, t < 6 * 3600 else { continue }
                let s = Int(t)
                while rot.count <= s {
                    rot.append(0); acc.append(0); counts.append(0)
                    gMax.append([-9, -9, -9]); gMin.append([9, 9, 9])
                }
                acc[s] += (f(1) * f(1) + f(2) * f(2) + f(3) * f(3)).squareRoot()
                rot[s] += (f(4) * f(4) + f(5) * f(5) + f(6) * f(6)).squareRoot()
                counts[s] += 1
                for k in 0..<3 { gMax[s][k] = max(gMax[s][k], f(7 + k)); gMin[s][k] = min(gMin[s][k], f(7 + k)) }
            }
        }
        let tilt = gMax.indices.map { i -> Double in
            guard counts[i] > 0 else { return 0 }
            return (0..<3).map { k in (gMax[i][k] - gMin[i][k]) * (gMax[i][k] - gMin[i][k]) }.reduce(0, +).squareRoot()
        }
        func mean(_ x: [Double]) -> [Double] { zip(x, counts).map { $1 > 0 ? $0 / Double($1) : 0 } }
        return Recording(start: start, rotation: mean(rot), acceleration: mean(acc), tilt: tilt)
    }

    /// The tuning (James's 18 Dec recording, against 11 hand-marked sets).
    static let active = 0.5          // score a second must reach to count as moving
    static let bridge = 5            // still seconds bridged inside a set (a rep's pause; the other arm's turn)
    static let logGesture = 12       // seconds before a log left out: raising the wrist and tapping
    static let shortest = 8          // a shorter burst is moving about, not a set
    static let lookBack = 240        // how far before a log its set can end

    /// Each second's movement, 0 (the workout's quietest quarter) to 1 (its busiest tenth) and beyond: the most
    /// of rotation, tilt and acceleration, each against its own levels.
    static func score(_ rec: Recording) -> [Double] {
        let n = rec.seconds
        func scaled(_ v: [Double]) -> [Double] {
            let x = Array(v.prefix(n)), sorted = x.sorted()
            guard let _ = sorted.first else { return [] }
            let quiet = sorted[sorted.count / 4], busy = sorted[min(sorted.count - 1, sorted.count * 9 / 10)]
            let range = max(1e-6, busy - quiet)
            return x.map { min(9, max(0, ($0 - quiet) / range)) }
        }
        let r = scaled(rec.rotation), t = scaled(rec.tilt), a = scaled(rec.acceleration)
        return (0..<n).map { max(r[$0], t[$0], a[$0]) }
    }

    /// Each logged set's active span, keyed by the caller's set id. Sets with no clear movement before their log
    /// (logged in a batch, the Watch's hand on a handle, or the Watch off) get none.
    public static func detect<ID: Hashable>(_ rec: Recording, logged: [(id: ID, at: Date)]) -> [ID: Span] {
        let x = score(rec)
        guard x.count > 30 else { return [:] }
        func moving(_ i: Int) -> Bool { i >= 0 && i < x.count && x[i] >= active }
        var out: [ID: Span] = [:]
        var floor = 0
        for log in logged.sorted(by: { $0.at < $1.at }) {
            let li = Int(log.at.timeIntervalSince1970 - rec.start)
            defer { floor = max(floor, li + 1) }
            guard li > 0, li - logGesture < x.count else { continue }
            // The last moving second before the logging gesture.
            var end = min(x.count - 1, li - logGesture)
            let lowest = max(floor, li - lookBack)
            while end >= lowest && !moving(end) { end -= 1 }
            guard end >= lowest else { continue }
            // Back to where that movement began, bridging short pauses.
            var start = end, still = 0
            while start - 1 >= floor && start - 1 >= end - 400 {
                if moving(start - 1) { start -= 1; still = 0 }
                else if still < bridge { start -= 1; still += 1 }
                else { break }
            }
            while !moving(start) && start < end { start += 1 }
            guard end - start >= shortest else { continue }
            out[log.id] = Span(start: Date(timeIntervalSince1970: rec.start + Double(start)),
                               end: Date(timeIntervalSince1970: rec.start + Double(end + 1)))
        }
        return out
    }

    /// The span's rhythm: seconds per cycle of the wrist's tilt (2 to 12), how regular it is (0 to 1), and the
    /// cycles that makes. One cycle is one rep of the Watch's arm: 10 of 10 on lat pulldowns and 12 of 12 on his
    /// alternating curls on 18 Dec, but ramps and fast sets came out wrong, so it isn't shown yet.
    public static func rhythm(_ rec: Recording, _ span: Span) -> (period: Int, regularity: Double, cycles: Int)? {
        let s = max(0, Int(span.start.timeIntervalSince1970 - rec.start)), e = min(rec.tilt.count, Int(span.end.timeIntervalSince1970 - rec.start))
        guard e - s >= 12 else { return nil }
        let y = Array(rec.tilt[s..<e]), m = y.reduce(0, +) / Double(y.count), d = y.map { $0 - m }
        func ac(_ lag: Int) -> Double { (0..<(d.count - lag)).reduce(0) { $0 + d[$1] * d[$1 + lag] } }
        let zero = ac(0)
        guard zero > 0 else { return nil }
        let lags = Array(2...max(2, min(12, d.count / 2 - 1)))
        guard let best = lags.max(by: { ac($0) < ac($1) }) else { return nil }
        return (best, ac(best) / zero, Int((Double(e - s) / Double(best)).rounded()))
    }

    /// Rest actually taken before each set: from the previous set's end to this one's start.
    public static func rests<ID: Hashable>(_ spans: [ID: Span], order: [ID]) -> [ID: Double] {
        var out: [ID: Double] = [:]
        var previous: Span?
        for id in order {
            guard let s = spans[id] else { previous = nil; continue }
            if let p = previous { out[id] = s.start.timeIntervalSince(p.end) }
            previous = s
        }
        return out
    }
}
