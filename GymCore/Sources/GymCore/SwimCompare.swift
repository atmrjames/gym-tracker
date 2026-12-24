import Foundation

// Like with like across swims, and what the swim's heart rate chart can show beside the heart rate (James, 24 Dec).

/// Every section of one type and stroke in a swim, taken together.
public struct SwimTypeFigures: Hashable, Sendable {
    public var type: SwimSectionType
    public var stroke: SwimStroke?
    /// The lengths of each section, in order.
    public var sets: [Int]
    /// Seconds per 100 m while swimming.
    public var pace: Double?
    /// Mean per length.
    public var swolf: Double?
    public var avgHR: Double?
    public var maxHR: Double?

    public var lengths: Int { sets.reduce(0, +) }

    /// "4 × 2 lengths", or "14 lengths" when the sections differ.
    public var setsText: String {
        guard sets.count > 1, Set(sets).count == 1 else { return SwimText.lengths(lengths) }
        return "\(sets.count) × \(SwimText.lengths(sets[0]))"
    }

    /// How it differs from another, leaving out what's too small to mean anything.
    public func differences(from other: SwimTypeFigures) -> [String] {
        var out: [String] = []
        if let a = pace, let b = other.pace, abs(a - b) >= 1 { out.append("\(SwimText.clock(abs(a - b))) \(a < b ? "faster" : "slower")") }
        if let a = swolf, let b = other.swolf, abs(a - b) >= 1 { out.append("SWOLF \(Int(abs(a - b).rounded())) \(a < b ? "lower" : "higher")") }
        if let a = avgHR, let b = other.avgHR, abs(a - b) >= 2 { out.append("HR \(Int(abs(a - b).rounded())) \(a < b ? "lower" : "higher")") }
        return out
    }
}

/// One swim's sections of a type, for a comparison over time.
public struct SwimTypePoint: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    public var figures: SwimTypeFigures
}

public extension SwimLog {
    /// Whether its sections' types mean something: it was matched to a plan, or types were set by hand. Without either
    /// every section is "normal", pushes too, which would spoil a comparison.
    var typed: Bool { plan != nil || sections.contains { $0.lengths > 0 && $0.type != .normal } }

    /// Its sections put together by type and stroke, in the order warm-up, normal, push, cool-down.
    var byType: [SwimTypeFigures] {
        struct Key: Hashable { var type: SwimSectionType; var stroke: SwimStroke? }
        var groups: [Key: [Int]] = [:]
        for i in sections.indices where sections[i].lengths > 0 {
            groups[Key(type: sections[i].type, stroke: figures(i).stroke), default: []].append(i)
        }
        let list = groups.map { key, parts -> SwimTypeFigures in
            let each = parts.flatMap { Array(lengths[range($0)]) }
            let metres = Double(each.count) * poolLengthM
            let seconds = each.reduce(0) { $0 + $1.seconds }
            let swolf = each.compactMap(\.swolf)
            // Weighted by time, as a section's own average is.
            var beats = 0.0, timed = 0.0
            for l in each {
                guard let hr = l.avgHR else { continue }
                let s = max(1, l.seconds)
                beats += hr * s
                timed += s
            }
            return SwimTypeFigures(type: key.type, stroke: key.stroke, sets: parts.map { sections[$0].lengths },
                                   pace: metres > 0 && seconds > 0 ? seconds / metres * 100 : nil,
                                   swolf: swolf.isEmpty ? nil : swolf.reduce(0, +) / Double(swolf.count),
                                   avgHR: timed > 0 ? beats / timed : nil, maxHR: each.compactMap(\.maxHR).max())
        }
        let order = SwimSectionType.allCases
        return list.sorted { a, b in
            let x = order.firstIndex(of: a.type)!, y = order.firstIndex(of: b.type)!
            return x != y ? x < y : a.lengths != b.lengths ? a.lengths > b.lengths : (a.stroke?.rawValue ?? "") < (b.stroke?.rawValue ?? "")
        }
    }
}

public extension SwimBook {
    /// Each typed swim's sections of a type and stroke, oldest first, up to and including a time.
    func history(_ type: SwimSectionType, _ stroke: SwimStroke?, through: Date = .distantFuture) -> [SwimTypePoint] {
        logs.filter { $0.typed && $0.start <= through }.compactMap { log in
            log.byType.first { $0.type == type && $0.stroke == stroke }.map { SwimTypePoint(id: log.id, date: log.start, figures: $0) }
        }
    }

    /// The average of the last few swims before one, each counting the same; nil when there's none to compare with.
    func usual(_ type: SwimSectionType, _ stroke: SwimStroke?, before date: Date, last: Int = 5) -> (figures: SwimTypeFigures, swims: Int)? {
        let earlier = history(type, stroke).filter { $0.date < date }.suffix(last).map(\.figures)
        guard !earlier.isEmpty else { return nil }
        func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
        return (SwimTypeFigures(type: type, stroke: stroke, sets: [], pace: mean(earlier.compactMap(\.pace)), swolf: mean(earlier.compactMap(\.swolf)),
                                avgHR: mean(earlier.compactMap(\.avgHR)), maxHR: mean(earlier.compactMap(\.maxHR))), earlier.count)
    }

    /// Lines for the context pack: each type and stroke over the last few typed swims, newest first.
    func typeLines(last: Int = 5, calendar: Calendar = .current) -> [String] {
        let recent = logs.filter(\.typed).suffix(last).reversed()
        var seen: [(type: SwimSectionType, stroke: SwimStroke?)] = []
        for log in recent {
            for f in log.byType where !seen.contains(where: { $0.type == f.type && $0.stroke == f.stroke }) { seen.append((f.type, f.stroke)) }
        }
        let order = SwimSectionType.allCases
        seen.sort { order.firstIndex(of: $0.type)! < order.firstIndex(of: $1.type)! }
        return seen.map { key in
            let swims = recent.compactMap { log -> String? in
                guard let f = log.byType.first(where: { $0.type == key.type && $0.stroke == key.stroke }) else { return nil }
                var parts = [f.setsText]
                if let p = f.pace { parts.append("\(SwimText.clock(p))/100 m") }
                if let hr = f.avgHR { parts.append("HR \(Int(hr.rounded()))") }
                if let w = f.swolf { parts.append("SWOLF \(Int(w.rounded()))") }
                return DayPlan.key(log.start, calendar: calendar) + " " + parts.joined(separator: ", ")
            }
            return "- \(key.type.label) \(key.stroke?.rawValue ?? ""): ".replacingOccurrences(of: " :", with: ":") + swims.joined(separator: "; ")
        }
    }
}

/// What a swim's heart rate chart can show with the heart rate, length by length.
public enum SwimMeasure: String, CaseIterable, Sendable, Identifiable {
    case speed, swolf, strokes
    public var id: Self { self }

    public var label: String {
        switch self {
        case .speed: "Speed"
        case .swolf: "SWOLF"
        case .strokes: "Strokes"
        }
    }

    /// Speed is in metres a second, so faster is higher on the chart; it's written as a pace.
    public func value(_ l: SwimLength, poolLengthM: Double) -> Double? {
        switch self {
        case .speed: l.seconds > 0 && poolLengthM > 0 ? poolLengthM / l.seconds : nil
        case .swolf: l.swolf
        case .strokes: l.strokes
        }
    }

    public func text(_ v: Double, unit: Bool = true) -> String {
        switch self {
        case .speed: SwimText.clock(v > 0 ? 100 / v : 0) + (unit ? " /100 m" : "")
        case .swolf: (unit ? "SWOLF " : "") + "\(Int(v.rounded()))"
        case .strokes: "\(Int(v.rounded()))" + (unit ? " strokes" : "")
        }
    }
}

/// One measure over a swim, ready to draw on another scale.
public struct SwimTrace: Equatable, Sendable {
    public struct Step: Equatable, Sendable { public var start: Date; public var end: Date; public var value: Double }
    /// The lengths swum without a rest between, so the line stops at each rest.
    public var runs: [[Step]] = []
    /// What the bottom and top of the line stand for. One or two odd lengths don't flatten the rest: they're cut off
    /// at the edge.
    public var low = 0.0
    public var high = 1.0

    public init?(_ measure: SwimMeasure, of log: SwimLog) {
        var values: [Double] = []
        for i in log.lengths.indices {
            let l = log.lengths[i]
            guard let v = measure.value(l, poolLengthM: log.poolLengthM) else { continue }
            values.append(v)
            let step = Step(start: l.start, end: l.end, value: v)
            if let end = runs.last?.last?.end, l.start.timeIntervalSince(end) < SwimMatch.restGapS { runs[runs.count - 1].append(step) }
            else { runs.append([step]) }
        }
        guard values.count > 1 else { return nil }
        values.sort()
        let cut = values.count / 20
        low = values[cut]; high = values[values.count - 1 - cut]
        if high - low < 0.0001 { low -= max(0.1, abs(low) * 0.1); high += max(0.1, abs(high) * 0.1) }
    }

    /// Where a value sits between the bottom and the top, 0 to 1.
    public func place(_ v: Double) -> Double { min(1, max(0, (v - low) / (high - low))) }
    public func value(at place: Double) -> Double { low + place * (high - low) }
}
