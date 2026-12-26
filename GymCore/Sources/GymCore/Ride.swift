import Foundation

/// Indoor cycling in sections (James, 26 Dec): each planned set is a section with a time, a resistance level and a
/// cadence to aim for, and the sections run on from one to the next.
public enum Ride {
    /// A cardio exercise on a bike: "Cycling", "Upright Bike", "Spin". Not "Bicycle Crunch", which isn't cardio.
    public static func named(_ name: String, cardio: Bool) -> Bool {
        guard cardio else { return false }
        return name.lowercased().split { !$0.isLetter }.contains { w in ["bike", "cycl", "spin"].contains { w.hasPrefix($0) } }
    }

    /// Whether a workout is only a ride, so Apple Health gets an Indoor Cycle rather than strength training: warm-ups
    /// and stretches around it don't count. Apple doesn't let one workout mix strength and cycling.
    public static func isWhole(_ exercises: [(ride: Bool, kinds: [SetType])]) -> Bool {
        exercises.contains { $0.ride && !$0.kinds.isEmpty }
            && exercises.allSatisfy { e in e.ride || e.kinds.allSatisfy { $0 == .warmup || $0 == .mobility } }
    }

    /// "85-95 rpm", "90 rpm".
    public static func rpm(_ low: Double?, _ high: Double?) -> String? {
        guard let low else { return nil }
        let a = Int(low.rounded()), b = high.map { Int($0.rounded()) } ?? a
        return (a == b ? "\(a)" : "\(a)-\(b)") + " rpm"
    }

    /// What − and + do to the cadence. The first tap is the middle of the target, so one tap says "on target".
    public static func stepRpm(_ now: Double?, by step: Int, low: Double?, high: Double?) -> Double {
        guard let now else { return low.map { l in (((high ?? l) + l) / 2).rounded() } ?? 80 }
        return min(200, max(20, now + 5 * Double(step)))
    }

    public static func stepLevel(_ now: Double?, by step: Int) -> Double {
        guard let now else { return 5 }
        return min(40, max(1, now + Double(step)))
    }
}

/// The level and cadence through one section, each change at the seconds ridden when it was made. Stored as text,
/// "0:5:,65:6:90" (seconds:level:rpm, either blank when not known).
public struct RideLog: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public var at: Double
        public var level: Double?
        public var rpm: Double?
        public init(at: Double, level: Double?, rpm: Double?) { self.at = at; self.level = level; self.rpm = rpm }
    }

    public var points: [Point]
    public init(_ points: [Point] = []) { self.points = points }

    public init?(_ text: String?) {
        guard let text else { return nil }
        points = text.split(separator: ",").compactMap { part in
            let f = part.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
            guard f.count == 3, let at = f[0], at.isFinite, at >= 0 else { return nil }
            return Point(at: at, level: f[1], rpm: f[2])
        }
        if points.isEmpty { return nil }
    }

    public var text: String {
        func n(_ d: Double?) -> String { d.map(PlanParser.format) ?? "" }
        return points.map { "\(n($0.at.rounded())):\(n($0.level)):\(n($0.rpm))" }.joined(separator: ",")
    }

    /// Notes a change. Taps within `settle` seconds of the last change are one change (5 to 7 goes past 6), except that
    /// what the section started at is only replaced in its first moments.
    public mutating func change(at: Double, level: Double?, rpm: Double?, settle: Double = 4) {
        let p = Point(at: max(at, points.last?.at ?? 0), level: level, rpm: rpm)
        guard let last = points.last else { points = [Point(at: 0, level: level, rpm: rpm)]; return }
        guard last.level != level || last.rpm != rpm else { return }
        if p.at - last.at < settle {
            points[points.count - 1] = Point(at: last.at, level: level, rpm: rpm)
            // Tapped back to where it was: no change at all.
            if points.count > 1, points[points.count - 2].level == level, points[points.count - 2].rpm == rpm { points.removeLast() }
        } else {
            points.append(p)
        }
    }

    /// The stretches at one level and cadence, up to the section's length.
    public func stretches(duration: Double) -> [(from: Double, to: Double, level: Double?, rpm: Double?)] {
        points.indices.compactMap { i in
            let to = i + 1 < points.count ? min(points[i + 1].at, duration) : duration
            guard to > points[i].at else { return nil }
            return (points[i].at, to, points[i].level, points[i].rpm)
        }
    }

    private func average(_ duration: Double, _ value: (Double?, Double?) -> Double?) -> Double? {
        var sum = 0.0, time = 0.0
        for s in stretches(duration: duration) { if let v = value(s.level, s.rpm) { sum += v * (s.to - s.from); time += s.to - s.from } }
        return time > 0 ? sum / time : nil
    }

    /// Averages over the time each was held: the level to a tenth, the cadence to a whole rpm.
    public func averageLevel(duration: Double) -> Double? { average(duration) { l, _ in l }.map { ($0 * 10).rounded() / 10 } }
    public func averageRpm(duration: Double) -> Double? { average(duration) { _, r in r }.map { $0.rounded() } }

    /// "level 5", or "level 5-7" when it was changed on the way.
    public func levelText(duration: Double) -> String? {
        let levels = stretches(duration: duration).compactMap(\.level)
        guard let lo = levels.min(), let hi = levels.max() else { return nil }
        return "level " + (lo == hi ? PlanParser.format(lo) : "\(PlanParser.format(lo))-\(PlanParser.format(hi))")
    }

    /// The clock time `offset` seconds into a section of `duration` seconds that ended at `end`: worked back from the
    /// end, over any pauses, which the section's own time leaves out.
    public static func date(_ offset: Double, duration: Double, end: Date, pauses: [DateInterval] = []) -> Date {
        var left = max(0, duration - offset), at = end
        for p in pauses.sorted(by: { $0.start > $1.start }) where p.start < at {
            let from = min(p.end, at)
            let run = at.timeIntervalSince(from)
            if run >= left { break }
            left -= run
            at = p.start
        }
        return at.addingTimeInterval(-left)
    }
}
