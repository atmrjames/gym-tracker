import Foundation

/// A route's points turned into what the run page draws: speed and elevation over time, climb, and kilometre
/// splits (James, 14 Dec).
public struct RouteTrack: Equatable, Sendable {
    public struct Fix: Equatable, Sendable {
        public var time: Date, latitude: Double, longitude: Double, altitude: Double?
        /// Metres a second, nil when the GPS had none.
        public var speed: Double?
        public init(time: Date, latitude: Double, longitude: Double, altitude: Double? = nil, speed: Double? = nil) {
            self.time = time; self.latitude = latitude; self.longitude = longitude; self.altitude = altitude; self.speed = speed
        }
    }
    public struct Point: Equatable, Sendable, Identifiable {
        public var id: Date { time }
        public var time: Date, km: Double, altitude: Double?, kmh: Double?
        public init(time: Date, km: Double, altitude: Double? = nil, kmh: Double? = nil) {
            self.time = time; self.km = km; self.altitude = altitude; self.kmh = kmh
        }
    }
    public struct Split: Equatable, Sendable, Identifiable {
        public var id: Int { number }
        public var number: Int, km: Double, seconds: Double, climbM: Double
        /// Seconds a kilometre.
        public var pace: Double { km > 0 ? seconds / km : 0 }
    }

    public var points: [Point] = []
    public var splits: [Split] = []
    public var climbM = 0.0
    public var descentM = 0.0
    public var km = 0.0

    /// Speeds without a route (a treadmill run): just the line.
    public init(points: [Point]) { self.points = points }

    /// Metres between two places on the ground.
    static func metres(_ a: Fix, _ b: Fix) -> Double {
        let r = 6_371_000.0, rad = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * rad, dLon = (b.longitude - a.longitude) * rad
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.latitude * rad) * cos(b.latitude * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, h.squareRoot()))
    }

    /// `count` is how many points the charts get, whatever the route's length.
    public init(_ raw: [Fix], count: Int = 160) {
        let fixes = raw.sorted { $0.time < $1.time }
        guard let first = fixes.first, let last = fixes.last, last.time > first.time else { return }
        // Distance so far at each fix, and the height evened out over about 15 s, as GPS heights jitter.
        var travelled = [0.0]
        for (a, b) in zip(fixes, fixes.dropFirst()) { travelled.append(travelled.last! + Self.metres(a, b)) }
        km = travelled.last! / 1000
        var heights: [Double?] = []
        var lo = 0, hi = 0, sum = 0.0, n = 0
        for f in fixes {
            while hi < fixes.count, fixes[hi].time.timeIntervalSince(f.time) <= 7.5 { if let h = fixes[hi].altitude { sum += h; n += 1 }; hi += 1 }
            while fixes[lo].time.timeIntervalSince(f.time) < -7.5 { if let h = fixes[lo].altitude { sum -= h; n -= 1 }; lo += 1 }
            heights.append(n > 0 ? sum / Double(n) : nil)
        }
        // Climb counts once it passes 2 m, so wobble on the flat adds nothing.
        var climbAt = [Double](repeating: 0, count: fixes.count)
        var base: Double?
        for (i, h) in heights.enumerated() {
            if let h {
                if let b = base {
                    if h - b >= 2 { climbM += h - b; base = h } else if b - h >= 2 { descentM += b - h; base = h }
                } else { base = h }
            }
            climbAt[i] = climbM
        }
        // Even slices of time for the charts; speed is the ground covered, or the GPS's own where it has it.
        let span = last.time.timeIntervalSince(first.time)
        let width = max(5, span / Double(max(1, count)))
        var i = 0
        while i < fixes.count {
            let end = first.time.addingTimeInterval((fixes[i].time.timeIntervalSince(first.time) / width).rounded(.down) * width + width)
            var j = i
            while j + 1 < fixes.count, fixes[j + 1].time < end { j += 1 }
            let slice = fixes[i...j]
            let speeds = slice.compactMap(\.speed).filter { $0 >= 0 }
            let from = max(0, i - 1)
            let seconds = fixes[j].time.timeIntervalSince(fixes[from].time)
            let mps = speeds.isEmpty ? (seconds > 0 ? (travelled[j] - travelled[from]) / seconds : nil) : speeds.reduce(0, +) / Double(speeds.count)
            points.append(Point(time: fixes[(i + j) / 2].time, km: travelled[(i + j) / 2] / 1000, altitude: heights[(i + j) / 2], kmh: mps.map { $0 * 3.6 }))
            i = j + 1
        }
        // Splits: the moment each kilometre was passed, between the two fixes around it.
        var startTime = first.time, startClimb = 0.0, next = 1000.0
        for k in fixes.indices.dropFirst() {
            while travelled[k] >= next, travelled[k] > travelled[k - 1] {
                let f = (next - travelled[k - 1]) / (travelled[k] - travelled[k - 1])
                let t = fixes[k - 1].time.addingTimeInterval(f * fixes[k].time.timeIntervalSince(fixes[k - 1].time))
                splits.append(Split(number: splits.count + 1, km: 1, seconds: t.timeIntervalSince(startTime), climbM: climbAt[k] - startClimb))
                startTime = t; startClimb = climbAt[k]; next += 1000
            }
        }
        let rest = travelled.last! - (next - 1000)
        if rest >= 50 { splits.append(Split(number: splits.count + 1, km: rest / 1000, seconds: last.time.timeIntervalSince(startTime), climbM: climbM - startClimb)) }
    }
}
