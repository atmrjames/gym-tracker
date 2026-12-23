import Foundation

// Swims planned in sections and matched to what the Watch recorded (James, 23 Dec). The Watch's Workout app saves
// each length to Apple Health (its time, stroke, strokes and SWOLF); the app lines those lengths up with the plan's
// sections, and he corrects the split and marks what got in the way.

public enum SwimStroke: String, Codable, Sendable, CaseIterable {
    case freestyle, backstroke, breaststroke, butterfly, mixed, kickboard

    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

public enum SwimSectionType: String, Codable, Sendable, CaseIterable {
    case warmUp = "warm-up", normal, push, coolDown = "cool-down"

    public var label: String {
        switch self {
        case .warmUp: "Warm-up"
        case .normal: "Normal"
        case .push: "Push"
        case .coolDown: "Cool-down"
        }
    }
}

/// What got in a section's way.
public enum SwimInterruption: String, Codable, Sendable, CaseIterable {
    case traffic, cramps, other

    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

public struct SwimPlanSection: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var type: SwimSectionType
    public var lengths: Int
    public var stroke: SwimStroke
    /// Rest after the section, seconds.
    public var restS: Int
    public var note: String?

    public init(id: UUID = UUID(), type: SwimSectionType = .normal, lengths: Int = 4, stroke: SwimStroke = .freestyle,
                restS: Int = 30, note: String? = nil) {
        self.id = id; self.type = type; self.lengths = lengths; self.stroke = stroke; self.restS = restS; self.note = note
    }

    // Written by Claude too: a missing or unknown field gets its default instead of losing the plan.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        type = (try? c.decode(SwimSectionType.self, forKey: .type)) ?? .normal
        lengths = min(SwimPlan.maxLengths, max(1, try c.decode(Int.self, forKey: .lengths)))
        stroke = (try? c.decode(SwimStroke.self, forKey: .stroke)) ?? .freestyle
        restS = min(SwimPlan.maxRestS, max(0, (try? c.decode(Int.self, forKey: .restS)) ?? 0))
        note = try? c.decodeIfPresent(String.self, forKey: .note)
    }
}

public struct SwimPlan: Codable, Equatable, Sendable, Identifiable {
    public static let maxLengths = 400
    public static let maxRestS = 1800

    public var id: UUID
    /// "2026-12-23"
    public var date: String
    public var name: String?
    public var note: String?
    public var poolLengthM: Double
    public var sections: [SwimPlanSection]

    public init(id: UUID = UUID(), date: String, name: String? = nil, note: String? = nil, poolLengthM: Double = 25,
                sections: [SwimPlanSection] = []) {
        self.id = id; self.date = date; self.name = name; self.note = note; self.poolLengthM = poolLengthM; self.sections = sections
    }

    public var lengths: Int { sections.reduce(0) { $0 + $1.lengths } }
    public var distanceM: Double { Double(lengths) * poolLengthM }

    /// Swimming at his pace for each type of section, plus the rests (the last one's rest isn't part of the swim).
    public func estimatedS(pace: [SwimSectionType: Double], usual: Double) -> Double {
        var total = 0.0
        for s in sections { total += Double(s.lengths) * poolLengthM / 100 * (pace[s.type] ?? usual) }
        for s in sections.dropLast() { total += Double(s.restS) }
        return total
    }

    /// "Warm-up 8 lengths freestyle, rest 0:30"
    public static func line(_ s: SwimPlanSection, last: Bool = false) -> String {
        "\(s.type.label) \(SwimText.lengths(s.lengths)) \(s.stroke.rawValue)"
            + (s.restS > 0 && !last ? ", rest \(SwimText.clock(Double(s.restS)))" : "") + (s.note.map { " (\($0))" } ?? "")
    }
}

/// One length as the Watch recorded it.
public struct SwimLength: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var stroke: SwimStroke?
    public var strokes: Double?
    /// Health's own score where it has one, else seconds plus strokes.
    public var swolf: Double?
    public var avgHR: Double?
    public var maxHR: Double?

    public init(start: Date, end: Date, stroke: SwimStroke? = nil, strokes: Double? = nil, swolf: Double? = nil,
                avgHR: Double? = nil, maxHR: Double? = nil) {
        self.start = start; self.end = end; self.stroke = stroke; self.strokes = strokes
        self.swolf = swolf ?? strokes.flatMap { $0 > 0 ? $0 + end.timeIntervalSince(start) : nil }
        self.avgHR = avgHR; self.maxHR = maxHR
    }

    public var seconds: Double { max(0, end.timeIntervalSince(start)) }
}

/// A length the Watch recorded as one that was really several: it missed a turn (James, 23 Dec: 47 recorded, 48 swum).
/// The recorded length is kept, so it can be put back as it was.
public struct SwimSplit: Codable, Equatable, Sendable {
    public var recorded: SwimLength
    public var parts: Int
    public static let maxParts = 4

    public init(recorded: SwimLength, parts: Int) { self.recorded = recorded; self.parts = parts }

    /// Equal parts: nothing recorded says where the turn was, so time and strokes are shared evenly.
    var lengths: [SwimLength] {
        let each = recorded.seconds / Double(parts), strokes = recorded.strokes.map { $0 / Double(parts) }
        var out: [SwimLength] = []
        for k in 0..<parts {
            let start = recorded.start.addingTimeInterval(Double(k) * each)
            let end = k == parts - 1 ? recorded.end : recorded.start.addingTimeInterval(Double(k + 1) * each)
            out.append(SwimLength(start: start, end: end, stroke: recorded.stroke, strokes: strokes, avgHR: recorded.avgHR, maxHR: recorded.maxHR))
        }
        return out
    }

    func holds(_ l: SwimLength) -> Bool {
        let middle = l.start.addingTimeInterval(l.seconds / 2)
        return recorded.start <= middle && middle < recorded.end
    }
}

/// A run of recorded lengths, in order. A planned section he skipped has no lengths.
public struct SwimLogSection: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// The plan's section it was swum for; nil when it wasn't planned.
    public var plannedID: UUID?
    public var type: SwimSectionType
    public var lengths: Int
    /// Set by hand; nil: what the Watch detected.
    public var stroke: SwimStroke?
    public var interruptions: [SwimInterruption]
    public var note: String?

    public init(id: UUID = UUID(), plannedID: UUID? = nil, type: SwimSectionType = .normal, lengths: Int, stroke: SwimStroke? = nil,
                interruptions: [SwimInterruption] = [], note: String? = nil) {
        self.id = id; self.plannedID = plannedID; self.type = type; self.lengths = lengths; self.stroke = stroke
        self.interruptions = interruptions; self.note = note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        plannedID = try? c.decodeIfPresent(UUID.self, forKey: .plannedID)
        type = (try? c.decode(SwimSectionType.self, forKey: .type)) ?? .normal
        lengths = max(0, try c.decode(Int.self, forKey: .lengths))
        stroke = try? c.decodeIfPresent(SwimStroke.self, forKey: .stroke)
        interruptions = ((try? c.decode([String].self, forKey: .interruptions)) ?? []).compactMap(SwimInterruption.init)
        note = try? c.decodeIfPresent(String.self, forKey: .note)
    }
}

/// A recorded swim split into sections. Everything measured is worked out from its lengths, so moving a length from
/// one section to the next corrects both.
public struct SwimLog: Codable, Equatable, Sendable, Identifiable {
    /// The Health workout's id.
    public var id: UUID
    public var start: Date
    public var end: Date
    public var poolLengthM: Double
    public var lengths: [SwimLength]
    /// The plan as it was when matched, so changing or deleting it later doesn't change the comparison.
    public var plan: SwimPlan?
    public var sections: [SwimLogSection]
    /// He (or Claude) corrected the sections: they're no longer matched again by themselves.
    public var edited: Bool
    /// When the lengths were read from Health; a swim just finished is read again until its heart rate is all there.
    public var readAt: Date
    /// Lengths split by hand. Optional so swims saved before there were any still open.
    public var splits: [SwimSplit]?

    public init(id: UUID, start: Date, end: Date, poolLengthM: Double, lengths: [SwimLength], plan: SwimPlan? = nil, readAt: Date = Date()) {
        self.id = id; self.start = start; self.end = end; self.poolLengthM = poolLengthM
        self.lengths = lengths; self.plan = plan; self.readAt = readAt
        edited = false
        sections = SwimMatch.sections(lengths, plan: plan)
    }

    /// Matches the lengths to a plan (or none) afresh.
    public mutating func match(_ plan: SwimPlan?) {
        self.plan = plan
        sections = SwimMatch.sections(lengths, plan: plan)
        edited = false
    }

    /// Lengths read again from Health. The sections stay if he has corrected them and the count is the same.
    public mutating func update(lengths new: [SwimLength], readAt: Date) {
        // Lengths split by hand are split again, with what Health has for them now.
        var out: [SwimLength] = [], kept: [SwimSplit] = []
        for l in new {
            guard let old = splits?.first(where: { $0.holds(l) && abs($0.recorded.seconds - l.seconds) < 5 }) else { out.append(l); continue }
            let split = SwimSplit(recorded: l, parts: old.parts)
            kept.append(split)
            out += split.lengths
        }
        let sameCount = out.count == lengths.count
        lengths = out
        splits = kept.isEmpty ? nil : kept
        self.readAt = readAt
        if !(edited && sameCount) { match(plan) }
    }

    // MARK: Correcting the lengths

    /// How many lengths this one's recording was split into; nil if it's as the Watch recorded it.
    public func parts(_ n: Int) -> Int? { splitIndex(n).map { splits![$0].parts } }

    /// Whether a length looks like two the Watch ran together: far longer than usual, with far more strokes.
    public func looksMerged(_ n: Int) -> Bool {
        guard lengths.indices.contains(n), parts(n) == nil, let strokes = lengths[n].strokes else { return false }
        let others = lengths.filter { $0.stroke == lengths[n].stroke && $0.strokes != nil }
        guard others.count >= 5 else { return false }
        func middle(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        return lengths[n].seconds >= 1.6 * middle(others.map(\.seconds)) && strokes >= 1.6 * middle(others.compactMap(\.strokes))
    }

    /// Splits a recorded length in two, or one already split into one part more. Its section gets the extra length.
    public mutating func splitLength(_ n: Int) {
        guard lengths.indices.contains(n), let section = sections.indices.first(where: { range($0).contains(n) }) else { return }
        if let s = splitIndex(n) {
            guard splits![s].parts < SwimSplit.maxParts else { return }
            let r = partRange(splits![s])
            splits![s].parts += 1
            lengths.replaceSubrange(r, with: splits![s].lengths)
        } else {
            let split = SwimSplit(recorded: lengths[n], parts: 2)
            splits = (splits ?? []) + [split]
            lengths.replaceSubrange(n...n, with: split.lengths)
        }
        sections[section].lengths += 1
        edited = true
    }

    /// Puts a split length back as the Watch recorded it, in the section its first part was in.
    public mutating func joinLength(_ n: Int) {
        guard let s = splitIndex(n) else { return }
        let r = partRange(splits![s])
        for k in r.dropFirst().reversed() {
            guard let i = sections.indices.first(where: { range($0).contains(k) }) else { continue }
            sections[i].lengths -= 1
            if sections[i].lengths == 0, sections[i].plannedID == nil { sections.remove(at: i) }
            lengths.remove(at: k)
        }
        lengths[r.lowerBound] = splits![s].recorded
        splits!.remove(at: s)
        if splits!.isEmpty { splits = nil }
        edited = true
    }

    /// Everything as recorded, and matched to the plan afresh.
    public mutating func undoCorrections() {
        for s in splits ?? [] { lengths.replaceSubrange(partRange(s), with: [s.recorded]) }
        splits = nil
        match(plan)
    }

    private func splitIndex(_ n: Int) -> Int? {
        guard lengths.indices.contains(n) else { return nil }
        return splits?.firstIndex { $0.holds(lengths[n]) }
    }

    private func partRange(_ s: SwimSplit) -> Range<Int> {
        let from = lengths.firstIndex { s.holds($0) } ?? 0
        return from..<min(lengths.count, from + s.parts)
    }

    // MARK: Correcting the sections (they always add up to the lengths)

    /// The most lengths a section can have: its own and its neighbour's (the next, or the one before for the last).
    public func maxLengths(_ i: Int) -> Int {
        guard sections.indices.contains(i) else { return 0 }
        let other = i + 1 < sections.count ? i + 1 : i - 1
        return sections[i].lengths + (sections.indices.contains(other) ? sections[other].lengths : 0)
    }

    /// Gives a section this many lengths, from or to the next section (the one before, for the last).
    public mutating func setLengths(_ i: Int, _ n: Int) {
        guard sections.indices.contains(i), sections.count > 1 else { return }
        let other = i + 1 < sections.count ? i + 1 : i - 1
        let total = sections[i].lengths + sections[other].lengths
        sections[i].lengths = min(total, max(0, n))
        sections[other].lengths = total - sections[i].lengths
        edited = true
    }

    /// Splits a section after its first n lengths; the second part is unplanned.
    public mutating func split(_ i: Int, after n: Int) {
        guard sections.indices.contains(i), n > 0, n < sections[i].lengths else { return }
        let old = sections[i]
        sections[i].lengths = n
        sections.insert(SwimLogSection(type: old.type, lengths: old.lengths - n, stroke: old.stroke), at: i + 1)
        edited = true
    }

    /// Joins a section with the one after it, keeping the first's type and plan.
    public mutating func mergeNext(_ i: Int) {
        guard sections.indices.contains(i), sections.indices.contains(i + 1) else { return }
        let next = sections.remove(at: i + 1)
        sections[i].lengths += next.lengths
        if sections[i].plannedID == nil { sections[i].plannedID = next.plannedID }
        for x in next.interruptions where !sections[i].interruptions.contains(x) { sections[i].interruptions.append(x) }
        let notes = [sections[i].note, next.note].compactMap { $0 }.filter { !$0.isEmpty }
        sections[i].note = notes.isEmpty ? nil : notes.joined(separator: "\n")
        edited = true
    }

    /// Sections from Claude, only if they add up to the recorded lengths.
    public mutating func setSections(_ new: [SwimLogSection]) -> Bool {
        guard !new.isEmpty, new.reduce(0, { $0 + $1.lengths }) == lengths.count else { return false }
        sections = new
        // A stroke that only repeats what the Watch saw isn't a correction.
        for i in sections.indices where sections[i].stroke == figures(range(i)).stroke { sections[i].stroke = nil }
        edited = true
        return true
    }

    // MARK: Figures

    public struct Figures: Equatable, Sendable {
        public var start: Date?
        public var end: Date?
        /// Time in the water moving, and stopped between this section's own lengths.
        public var swimS = 0.0
        public var pausedS = 0.0
        public var distanceM = 0.0
        public var strokes: Double?
        /// Mean per length.
        public var swolf: Double?
        public var avgHR: Double?
        public var maxHR: Double?
        public var stroke: SwimStroke?
        /// Rest after it, to the next length swum; nil after the last.
        public var restAfterS: Double?

        /// Seconds per 100 m while swimming.
        public var pace: Double? { distanceM > 0 && swimS > 0 ? swimS / distanceM * 100 : nil }
    }

    public func range(_ i: Int) -> Range<Int> {
        let from = min(lengths.count, sections.prefix(i).reduce(0) { $0 + $1.lengths })
        return from..<min(lengths.count, from + sections[i].lengths)
    }

    public func figures(_ i: Int) -> Figures {
        let r = range(i)
        var f = figures(r)
        f.stroke = sections[i].stroke ?? f.stroke
        return f
    }

    /// The stroke the Watch saw most in some lengths.
    public static func detected(_ log: SwimLog, _ r: Range<Int>) -> SwimStroke? { log.figures(r).stroke }

    /// The whole swim. Its rest is all the time between lengths.
    public var total: Figures { figures(0..<lengths.count) }

    private func figures(_ r: Range<Int>) -> Figures {
        var f = Figures()
        guard let first = r.first else { return f }
        let part = lengths[r]
        f.start = part.first!.start; f.end = part.last!.end
        f.swimS = part.reduce(0) { $0 + $1.seconds }
        for i in r.dropFirst() { f.pausedS += SwimMatch.gap(lengths, before: i) }
        f.distanceM = Double(r.count) * poolLengthM
        let strokes = part.compactMap(\.strokes)
        if !strokes.isEmpty { f.strokes = strokes.reduce(0, +) }
        let swolf = part.compactMap(\.swolf)
        if !swolf.isEmpty { f.swolf = swolf.reduce(0, +) / Double(swolf.count) }
        // Weighted by time, so a slow length counts for as long as it took.
        let hr = part.compactMap { l in l.avgHR.map { (bpm: $0, s: max(1, l.seconds)) } }
        if !hr.isEmpty { f.avgHR = hr.reduce(0) { $0 + $1.bpm * $1.s } / hr.reduce(0) { $0 + $1.s } }
        f.maxHR = part.compactMap(\.maxHR).max()
        let counts = Dictionary(part.compactMap(\.stroke).map { ($0, 1) }, uniquingKeysWith: +)
        f.stroke = counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key.rawValue > $1.key.rawValue }?.key
        if first + r.count < lengths.count { f.restAfterS = SwimMatch.gap(lengths, before: first + r.count) }
        return f
    }

    /// Time before the first length, and from the last to stopping the workout.
    public var startS: Double { lengths.first.map { max(0, $0.start.timeIntervalSince(start)) } ?? 0 }
    public var endS: Double { lengths.last.map { max(0, end.timeIntervalSince($0.end)) } ?? 0 }

    public func planned(_ s: SwimLogSection) -> SwimPlanSection? {
        s.plannedID.flatMap { id in plan?.sections.first { $0.id == id } }
    }

    /// How a section differed from its plan: "plan 8 lengths", "rest 0:20 longer". Empty when it went to plan.
    public func differences(_ i: Int) -> [String] {
        let s = sections[i], f = figures(i)
        guard plan != nil else { return [] }
        guard let p = planned(s) else { return ["not in the plan"] }
        if s.lengths == 0 { return ["skipped, plan \(SwimText.lengths(p.lengths))"] }
        var out: [String] = []
        if s.lengths != p.lengths { out.append("plan \(SwimText.lengths(p.lengths))") }
        if let stroke = f.stroke, stroke != p.stroke { out.append("plan \(p.stroke.rawValue)") }
        if s.type != p.type { out.append("plan \(p.type.label.lowercased())") }
        if let rest = f.restAfterS, p.id != plan?.sections.last?.id {
            let d = rest - Double(p.restS)
            if abs(d) >= 10 { out.append("rest \(SwimText.clock(abs(d))) \(d > 0 ? "longer" : "shorter")") }
        }
        return out
    }
}

public enum SwimMatch {
    /// A stop at the wall this long or longer is a rest; turns are shorter.
    public static let restGapS = 10.0

    public static func gap(_ l: [SwimLength], before i: Int) -> Double {
        i > 0 && i < l.count ? max(0, l[i].start.timeIntervalSince(l[i - 1].end)) : 0
    }

    /// Without a plan, a new section after every rest. With one, the split of the lengths into the plan's sections
    /// that fits best: near the planned lengths, with the rests where they were planned and the strokes as planned.
    public static func sections(_ lengths: [SwimLength], plan: SwimPlan?) -> [SwimLogSection] {
        guard !lengths.isEmpty else { return [] }
        guard let plan, !plan.sections.isEmpty else { return natural(lengths, 0..<lengths.count) }
        let p = plan.sections, n = lengths.count
        let gaps = (0...n).map { gap(lengths, before: $0) }
        // Cost of resting inside a section, summed so any stretch of lengths is one subtraction.
        var restCost = [0.0, 0.0]
        if n > 1 { for i in 1..<n { restCost.append(restCost[i] + (gaps[i] >= restGapS ? 1.5 * min(1, gaps[i] / 20) : 0)) } }
        var best = [Double](repeating: .infinity, count: n + 1)
        best[0] = 0
        var from: [[Int]] = []
        for (k, s) in p.enumerated() {
            // Lengths up to here that the Watch saw swum in another stroke.
            var other = [0.0]
            for l in lengths { other.append(other.last! + (l.stroke != nil && l.stroke != .mixed && s.stroke != .mixed && l.stroke != s.stroke ? 2.2 : 0)) }
            var next = [Double](repeating: .infinity, count: n + 1)
            var back = [Int](repeating: 0, count: n + 1)
            for e in 0...n {
                // Ending here means resting here, unless it's the end of the swim.
                let missing = e > 0 && e < n && s.restS > 0 ? 3 * max(0, 1 - gaps[e] / Double(s.restS)) : 0
                for b in 0...e where best[b] < .infinity {
                    var c = best[b]
                    if b == e {
                        c += Double(s.lengths) + 2 + 0.01 * Double(p.count - k)   // skipped; a tie skips the later one
                    } else {
                        // The stroke places a boundary, but a whole section swum in another stroke is still that section.
                        c += abs(Double(e - b - s.lengths)) + missing + min(5, other[e] - other[b]) + restCost[e] - restCost[b + 1]
                    }
                    if c < next[e] { next[e] = c; back[e] = b }
                }
            }
            from.append(back)
            best = next
        }
        // Lengths after the plan's last section are extra.
        var end = (0...n).min { best[$0] + Double(n - $0) * 1.1 < best[$1] + Double(n - $1) * 1.1 }!
        let extra = natural(lengths, end..<n)
        var out: [SwimLogSection] = []
        for i in p.indices.reversed() {
            let b = from[i][end]
            out.append(SwimLogSection(plannedID: p[i].id, type: p[i].type, lengths: end - b))
            end = b
        }
        return out.reversed() + extra
    }

    private static func natural(_ lengths: [SwimLength], _ r: Range<Int>) -> [SwimLogSection] {
        var out: [SwimLogSection] = []
        for i in r {
            if i == r.lowerBound || gap(lengths, before: i) >= restGapS { out.append(SwimLogSection(lengths: 1)) }
            else { out[out.count - 1].lengths += 1 }
        }
        return out
    }
}

/// The planned and logged swims, kept in one file and in the backup.
public struct SwimBook: Codable, Equatable, Sendable {
    public var plans: [SwimPlan] = []
    public var logs: [SwimLog] = []

    public init(plans: [SwimPlan] = [], logs: [SwimLog] = []) { self.plans = plans; self.logs = logs }

    public func plan(on day: String) -> SwimPlan? { plans.first { $0.date == day } }

    public mutating func save(_ plan: SwimPlan) {
        plans.removeAll { $0.id == plan.id || $0.date == plan.date }   // one swim plan a day
        plans.append(plan)
        plans.sort { $0.date < $1.date }
    }

    public mutating func save(_ log: SwimLog) {
        logs.removeAll { $0.id == log.id }
        logs.append(log)
        logs.sort { $0.start < $1.start }
    }

    /// Matches the day's swims to its plan again, leaving any he has corrected. The first swim of a day gets the plan.
    public mutating func rematch(day: String, calendar: Calendar = .current) {
        let plan = plan(on: day)
        var first = true
        for i in logs.indices where DayPlan.key(logs[i].start, calendar: calendar) == day {
            let p = first ? plan : nil
            first = false
            if !logs[i].edited, logs[i].plan != p { logs[i].match(p) }
        }
    }

    /// Adds what a backup has; nothing here is deleted.
    public mutating func restore(_ other: SwimBook) {
        for p in other.plans { save(p) }
        for l in other.logs { save(l) }
    }

    /// Seconds per 100 m by type of section, over his latest swims, for a plan's time; `usual` over all of them.
    public func paces(last: Int = 8) -> (byType: [SwimSectionType: Double], usual: Double) {
        var sums: [SwimSectionType: (s: Double, m: Double)] = [:]
        for log in logs.suffix(last) {
            for i in log.sections.indices {
                let f = log.figures(i)
                let old = sums[log.sections[i].type] ?? (0, 0)
                sums[log.sections[i].type] = (old.s + f.swimS, old.m + f.distanceM)
            }
        }
        let all = sums.values.reduce((s: 0.0, m: 0.0)) { ($0.s + $1.s, $0.m + $1.m) }
        return (sums.compactMapValues { $0.m > 0 && $0.s > 0 ? $0.s / $0.m * 100 : nil }, all.m > 0 && all.s > 0 ? all.s / all.m * 100 : 150)
    }

    // MARK: For Claude

    /// Lines for the context pack: swims planned from today, then the last three swum, section by section.
    public func contextLines(today: String, calendar: Calendar = .current) -> [String] {
        let next = plans.filter { $0.date >= today && !hasLog(for: $0) }
        guard !next.isEmpty || !logs.isEmpty else { return [] }
        var out = ["", "## Swims", "",
                   "Planned and logged in sections (save_swim_plan, list_swims, edit_swim). Pace is per 100 m while swimming, without the rests. SWOLF is seconds plus strokes, per length."]
        for p in next {
            out.append("- Planned \(p.date)\(p.name.map { " " + $0 } ?? ""): \(SwimText.lengths(p.lengths)), \(Int(p.distanceM)) m: "
                + p.sections.enumerated().map { SwimPlan.line($1, last: $0 == p.sections.count - 1) }.joined(separator: "; "))
        }
        for log in logs.suffix(3).reversed() {
            let t = log.total
            out.append("- Swum \(DayPlan.key(log.start, calendar: calendar)): \(SwimText.lengths(log.lengths.count)), \(Int(t.distanceM)) m"
                + (t.pace.map { ", \(SwimText.clock($0))/100 m" } ?? "") + ", resting \(SwimText.clock(t.pausedS))"
                + (log.plan == nil ? ", no plan" : ""))
            for i in log.sections.indices { out.append("  - " + log.line(i)) }
        }
        let types = typeLines(calendar: calendar)
        if !types.isEmpty {
            out += ["", "Like with like, newest first (only swims whose sections have types; judge a push against pushes, not the whole swim):"] + types
        }
        return out
    }

    private func hasLog(for p: SwimPlan) -> Bool { logs.contains { $0.plan?.id == p.id } }
}

public extension SwimLog {
    /// "Push: 4 lengths freestyle, 1:52/100 m, HR 141 (max 150), SWOLF 41, rest 0:42 | plan 6 lengths | traffic"
    func line(_ i: Int) -> String {
        let s = sections[i], f = figures(i)
        var parts = [SwimText.lengths(s.lengths) + (f.stroke.map { " " + $0.rawValue } ?? "")]
        if let p = f.pace { parts.append("\(SwimText.clock(p))/100 m") }
        if let hr = f.avgHR { parts.append("HR \(Int(hr.rounded()))" + (f.maxHR.map { " (max \(Int($0.rounded())))" } ?? "")) }
        if let w = f.swolf { parts.append("SWOLF \(Int(w.rounded()))") }
        if f.pausedS >= SwimMatch.restGapS { parts.append("stopped \(SwimText.clock(f.pausedS)) during it") }
        if let r = f.restAfterS { parts.append("rest \(SwimText.clock(r))") }
        let extra = [differences(i).joined(separator: ", "), s.interruptions.map(\.rawValue).joined(separator: ", "), s.note ?? ""].filter { !$0.isEmpty }
        return ([s.type.label + ": " + parts.joined(separator: ", ")] + extra).joined(separator: " | ")
    }
}

public enum SwimText {
    public static func clock(_ s: Double) -> String {
        let t = Int(s.rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
    public static func lengths(_ n: Int) -> String { "\(n) length\(n == 1 ? "" : "s")" }
}

// MARK: Sync with Claude's server (worker/src/swims.ts)

public extension SwimPlan {
    var syncItem: SyncLibraryItem {
        var doc: [String: JSONValue] = [
            "date": .string(date), "poolLengthM": .number(poolLengthM),
            "sections": .array(sections.map { s in
                var o: [String: JSONValue] = ["id": .string(s.id.uuidString), "type": .string(s.type.rawValue), "lengths": .number(Double(s.lengths)),
                                              "stroke": .string(s.stroke.rawValue), "restS": .number(Double(s.restS))]
                if let n = s.note { o["note"] = .string(n) }
                return .object(o)
            }),
        ]
        if let name { doc["name"] = .string(name) }
        if let note { doc["note"] = .string(note) }
        return SyncLibraryItem(kind: "swimPlan", key: id.uuidString, doc: doc)
    }

    /// From Claude's fields; nil if they don't make a plan.
    init?(key: String, doc: [String: JSONValue]) {
        guard let id = UUID(uuidString: key), let date = doc["date"]?.string, DayPlan.date(fromKey: date) != nil,
              let raw = doc["sections"], let data = try? JSONEncoder().encode(raw),
              let sections = try? JSONDecoder().decode([SwimPlanSection].self, from: data), !sections.isEmpty else { return nil }
        self.init(id: id, date: date, name: doc["name"]?.string, note: doc["note"]?.string,
                  poolLengthM: doc["poolLengthM"]?.double ?? 25, sections: sections)
    }
}

public extension SwimLog {
    /// Sections with their figures and the plan's beside them, and each length as [seconds, strokes, SWOLF, average HR].
    func syncItem(timeZone: TimeZone = .current) -> SyncLibraryItem {
        func n(_ v: Double?) -> JSONValue { v.map { .number($0.rounded()) } ?? .null }
        let t = total
        var doc: [String: JSONValue] = [
            "date": .string(SyncDate.string(start, timeZone: timeZone)!), "poolLengthM": .number(poolLengthM), "lengths": .number(Double(lengths.count)),
            "distanceM": n(t.distanceM), "swimS": n(t.swimS), "restS": n(t.pausedS), "startS": n(startS), "endS": n(endS),
            "pacePer100S": n(t.pace), "avgHR": n(t.avgHR), "maxHR": n(t.maxHR), "strokes": n(t.strokes), "swolf": n(t.swolf),
            "corrected": .bool(edited),
            "eachLength": .array(lengths.map { .array([n($0.seconds), n($0.strokes), n($0.swolf), n($0.avgHR)]) }),
            "sections": .array(sections.indices.map { i in
                let s = sections[i], f = figures(i)
                var o: [String: JSONValue] = [
                    "id": .string(s.id.uuidString), "type": .string(s.type.rawValue), "lengths": .number(Double(s.lengths)),
                    "stroke": f.stroke.map { .string($0.rawValue) } ?? .null, "distanceM": n(f.distanceM), "swimS": n(f.swimS),
                    "pacePer100S": n(f.pace), "avgHR": n(f.avgHR), "maxHR": n(f.maxHR), "strokes": n(f.strokes), "swolf": n(f.swolf),
                    "restAfterS": n(f.restAfterS), "interruptions": .array(s.interruptions.map { .string($0.rawValue) }),
                ]
                if f.pausedS >= SwimMatch.restGapS { o["stoppedDuringS"] = n(f.pausedS) }
                if let note = s.note { o["note"] = .string(note) }
                if let id = s.plannedID { o["plannedID"] = .string(id.uuidString) }
                let d = differences(i)
                if !d.isEmpty { o["vsPlan"] = .string(d.joined(separator: ", ")) }
                return .object(o)
            }),
        ]
        if let plan { doc["plan"] = .object(plan.syncItem.doc.merging(["id": .string(plan.id.uuidString)]) { a, _ in a }) }
        return SyncLibraryItem(kind: "swimLog", key: id.uuidString, doc: doc)
    }
}

public extension SwimBook {
    /// Applies Claude's change to a swim plan or a logged swim's sections. False when it no longer fits (the swim is
    /// gone, or its lengths have changed since).
    mutating func apply(_ change: SyncChange) -> Bool {
        let fields = change.op == .insert ? change.after?["doc"]?.object : change.after
        switch change.target {
        case .swimPlan:
            let old = plans.first { $0.id.uuidString == change.targetKey.uppercased() }
            if change.op == .delete {
                guard let old else { return false }
                plans.removeAll { $0.id == old.id }
                rematch(day: old.date)
                return true
            }
            let doc = (old?.syncItem.doc ?? [:]).merging(fields ?? [:]) { _, new in new }
            guard let plan = SwimPlan(key: change.targetKey, doc: doc) else { return false }
            save(plan)
            if let old, old.date != plan.date { rematch(day: old.date) }
            rematch(day: plan.date)
            return true
        case .swimLog:
            guard change.op == .update, let i = logs.firstIndex(where: { $0.id.uuidString == change.targetKey.uppercased() }),
                  let raw = fields?["sections"], let data = try? JSONEncoder().encode(raw),
                  let sections = try? JSONDecoder().decode([SwimLogSection].self, from: data) else { return false }
            return logs[i].setSections(sections)
        default: return false
        }
    }
}
