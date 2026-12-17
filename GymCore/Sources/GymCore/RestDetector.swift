import Foundation

/// Works out when each set really started and ended from the Watch's motion (James, 15 Dec: use the Watch's
/// motion and heart rate to detect the actual rest between sets). A first version, to be tuned on his recordings:
/// movement is summed into one-second bins, "active" is well above the workout's own quiet level, and a set is
/// the run of activity that ends just before it was logged.
public enum RestDetector {
    public struct Recording: Sendable {
        public var start: Double              // unix seconds
        /// Movement per second from the start: user acceleration magnitude (g) plus a little rotation.
        public var intensity: [Double]
        public init(start: Double, intensity: [Double]) { self.start = start; self.intensity = intensity }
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
        var sums: [Double] = [], counts: [Int] = []
        body.withUnsafeBytes { raw in
            for i in 0..<n {
                func f(_ k: Int) -> Double { Double(raw.loadUnaligned(fromByteOffset: i * 40 + k * 4, as: Float.self)) }
                let t = f(0)
                guard t >= 0, t < 6 * 3600 else { continue }
                let a = (f(1) * f(1) + f(2) * f(2) + f(3) * f(3)).squareRoot()
                let r = (f(4) * f(4) + f(5) * f(5) + f(6) * f(6)).squareRoot()
                let s = Int(t)
                while sums.count <= s { sums.append(0); counts.append(0) }
                sums[s] += a + 0.05 * r
                counts[s] += 1
            }
        }
        return Recording(start: start, intensity: zip(sums, counts).map { $1 > 0 ? $0 / Double($1) : 0 })
    }

    /// Each logged set's active span, keyed by the caller's set id. Sets with no clear activity before their log
    /// (logged in a batch, or the Watch was off) get none.
    public static func detect<ID: Hashable>(_ rec: Recording, logged: [(id: ID, at: Date)]) -> [ID: Span] {
        let x = smooth(rec.intensity, radius: 1)
        guard x.count > 30 else { return [:] }
        let sorted = x.sorted()
        let quiet = sorted[sorted.count / 4]                    // resting level: the quietest quarter
        let busy = sorted[min(sorted.count - 1, sorted.count * 9 / 10)]
        let threshold = quiet + max(0.02, (busy - quiet) * 0.35)
        func active(_ i: Int) -> Bool { i >= 0 && i < x.count && x[i] > threshold }
        var out: [ID: Span] = [:]
        var floor = 0
        for log in logged.sorted(by: { $0.at < $1.at }) {
            let li = Int(log.at.timeIntervalSince1970 - rec.start)
            defer { floor = max(floor, li + 1) }
            guard li > 0, li < x.count + 15 else { continue }
            // The last active second in the 3 minutes before the log (or a few seconds after: logged mid-set).
            var end = min(x.count - 1, li + 5)
            let lowest = max(floor, li - 180)
            while end >= lowest && !active(end) { end -= 1 }
            guard end >= lowest else { continue }
            // Back to where that activity began, bridging pauses of up to 3 s (a breath between reps).
            var start = end, gap = 0
            while start - 1 >= floor && start - 1 >= end - 600 {
                if active(start - 1) { start -= 1; gap = 0 }
                else if gap < 3 { start -= 1; gap += 1 }
                else { break }
            }
            while !active(start) && start < end { start += 1 }
            guard end - start >= 3 else { continue }       // a reach for the phone, not a set
            out[log.id] = Span(start: Date(timeIntervalSince1970: rec.start + Double(start)),
                               end: Date(timeIntervalSince1970: rec.start + Double(end + 1)))
        }
        return out
    }

    static func smooth(_ x: [Double], radius: Int) -> [Double] {
        x.indices.map { i in
            let lo = max(0, i - radius), hi = min(x.count - 1, i + radius)
            return x[lo...hi].reduce(0, +) / Double(hi - lo + 1)
        }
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
