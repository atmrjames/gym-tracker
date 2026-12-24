import Foundation

/// Heart rate per set (spec section 14): readings from the set's start to when it was logged. Fewer than three
/// readings is too few to mean anything, so the set is left blank.
public enum HeartRate {
    public struct Reading: Sendable { public var date: Date; public var bpm: Double
        public init(date: Date, bpm: Double) { self.date = date; self.bpm = bpm } }
    public struct Window: Sendable { public var id: UUID; public var start: Date; public var end: Date
        public init(id: UUID, start: Date, end: Date) { self.id = id; self.start = start; self.end = end } }
    public struct Result: Equatable, Sendable { public var avg: Double; public var max: Double }

    public static let minimumReadings = 3

    public static func perSet(_ readings: [Reading], windows: [Window]) -> [UUID: Result] {
        let sorted = readings.sorted { $0.date < $1.date }
        var out: [UUID: Result] = [:]
        for w in windows where w.end > w.start {
            let inside = sorted.filter { $0.date >= w.start && $0.date <= w.end }.map(\.bpm)
            guard inside.count >= minimumReadings else { continue }
            out[w.id] = Result(avg: (inside.reduce(0, +) / Double(inside.count)).rounded(), max: inside.max()!.rounded())
        }
        return out
    }
}

/// How far heart rate fell in the minutes after a workout (James, 24 Dec: on the summary and its chart).
public struct HeartRateRecovery: Equatable, Sendable {
    public static let seconds: TimeInterval = 180
    public var atEnd: Double
    /// bpm one and two minutes after the end; nil where there's no reading near then.
    public var after1: Double?
    public var after2: Double?
    public var drop1: Int? { after1.map { Int((atEnd - $0).rounded()) } }
    public var drop2: Int? { after2.map { Int((atEnd - $0).rounded()) } }

    /// Nil without a reading near the end and one a minute or two after it.
    public init?(_ readings: [HeartRate.Reading], end: Date) {
        guard let start = Self.at(readings, end) else { return nil }
        atEnd = start
        after1 = Self.at(readings, end.addingTimeInterval(60))
        after2 = Self.at(readings, end.addingTimeInterval(120))
        if after1 == nil && after2 == nil { return nil }
    }

    /// The reading nearest a moment, within 20 s.
    public static func at(_ readings: [HeartRate.Reading], _ t: Date) -> Double? {
        readings.min { abs($0.date.timeIntervalSince(t)) < abs($1.date.timeIntervalSince(t)) }
            .flatMap { abs($0.date.timeIntervalSince(t)) <= 20 ? $0.bpm : nil }
    }

    /// Readings as kept with a workout: "0:152,5:149", seconds after the end and bpm.
    public static func encode(_ readings: [HeartRate.Reading], end: Date) -> String {
        readings.map { "\(Int($0.date.timeIntervalSince(end).rounded())):\(Int($0.bpm.rounded()))" }.joined(separator: ",")
    }

    public static func decode(_ text: String, end: Date) -> [HeartRate.Reading] {
        text.split(separator: ",").compactMap { part in
            let v = part.split(separator: ":").compactMap { Double($0) }
            return v.count == 2 ? HeartRate.Reading(date: end.addingTimeInterval(v[0]), bpm: v[1]) : nil
        }
    }
}
