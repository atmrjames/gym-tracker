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
