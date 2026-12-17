import Foundation

/// Bluetooth Fitness Machine Service (FTMS, 0x1826) data from treadmills, bikes, rowers and cross trainers
/// (James, 15 Dec: connected gym equipment). Parsed per the FTMS 1.0 data characteristics; every field is
/// optional because each machine sends its own mix, flagged in the first bytes.
public struct MachineReading: Equatable, Sendable {
    public enum Kind: String, Sendable { case treadmill, bike, rower, crossTrainer }
    public var kind: Kind
    public var speedKmh: Double?
    public var distanceM: Double?
    public var inclinePercent: Double?
    public var cadence: Double?          // rpm (bike), steps/min (cross trainer)
    public var strokeRate: Double?       // strokes/min (rower)
    public var strokes: Int?
    public var paceS500: Double?         // rower, s per 500 m
    public var resistance: Double?
    public var powerW: Double?
    public var kcal: Double?
    public var heartRate: Double?
    public var elapsedS: Double?

    public init(kind: Kind) { self.kind = kind }
}

public enum FitnessMachine {
    public static let service = "1826"
    /// Data characteristic UUIDs (16-bit) and the kind of machine each belongs to.
    public static let characteristics: [String: MachineReading.Kind] = [
        "2ACD": .treadmill, "2AD2": .bike, "2AD1": .rower, "2ACE": .crossTrainer,
    ]

    struct Reader {
        let bytes: [UInt8]
        var i = 0
        var ok: Bool { true }
        mutating func u8() -> Double? { guard i + 1 <= bytes.count else { i = bytes.count + 1; return nil }; defer { i += 1 }; return Double(bytes[i]) }
        mutating func u16() -> Double? {
            guard i + 2 <= bytes.count else { i = bytes.count + 1; return nil }
            defer { i += 2 }
            return Double(UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8)
        }
        mutating func s16() -> Double? {
            guard i + 2 <= bytes.count else { i = bytes.count + 1; return nil }
            defer { i += 2 }
            return Double(Int16(bitPattern: UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8))
        }
        mutating func u24() -> Double? {
            guard i + 3 <= bytes.count else { i = bytes.count + 1; return nil }
            defer { i += 3 }
            return Double(UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16)
        }
        mutating func skip(_ n: Int) { i += n }
    }

    /// One notification's value. Fields a machine doesn't send stay nil; a short packet keeps what it had.
    public static func parse(_ data: [UInt8], kind: MachineReading.Kind) -> MachineReading {
        var r = MachineReading(kind: kind)
        let flagBytes = kind == .crossTrainer ? 3 : 2
        guard data.count >= flagBytes else { return r }
        var flags = 0
        for b in 0..<flagBytes { flags |= Int(data[b]) << (8 * b) }
        func on(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
        var d = Reader(bytes: data, i: flagBytes)
        // "More data" (bit 0) clear means the first field is present.
        switch kind {
        case .treadmill:
            if !on(0) { r.speedKmh = d.u16().map { $0 / 100 } }
            if on(1) { d.skip(2) }
            if on(2) { r.distanceM = d.u24() }
            if on(3) { r.inclinePercent = d.s16().map { $0 / 10 }; d.skip(2) }
            if on(4) { d.skip(4) }
            if on(5) { d.skip(1) }
            if on(6) { d.skip(1) }
            if on(7) { r.kcal = d.u16(); d.skip(3) }
            if on(8) { r.heartRate = d.u8() }
            if on(9) { d.skip(1) }
            if on(10) { r.elapsedS = d.u16() }
            if on(11) { d.skip(2) }
            if on(12) { d.skip(2); r.powerW = d.s16() }
        case .bike:
            if !on(0) { r.speedKmh = d.u16().map { $0 / 100 } }
            if on(1) { d.skip(2) }
            if on(2) { r.cadence = d.u16().map { $0 / 2 } }
            if on(3) { d.skip(2) }
            if on(4) { r.distanceM = d.u24() }
            if on(5) { r.resistance = d.s16() }
            if on(6) { r.powerW = d.s16() }
            if on(7) { d.skip(2) }
            if on(8) { r.kcal = d.u16(); d.skip(3) }
            if on(9) { r.heartRate = d.u8() }
            if on(10) { d.skip(1) }
            if on(11) { r.elapsedS = d.u16() }
        case .rower:
            if !on(0) { r.strokeRate = d.u8().map { $0 / 2 }; r.strokes = d.u16().map { Int($0) } }
            if on(1) { d.skip(1) }
            if on(2) { r.distanceM = d.u24() }
            if on(3) { r.paceS500 = d.u16() }
            if on(4) { d.skip(2) }
            if on(5) { r.powerW = d.s16() }
            if on(6) { d.skip(2) }
            if on(7) { r.resistance = d.s16() }
            if on(8) { r.kcal = d.u16(); d.skip(3) }
            if on(9) { r.heartRate = d.u8() }
            if on(10) { d.skip(1) }
            if on(11) { r.elapsedS = d.u16() }
        case .crossTrainer:
            if !on(0) { r.speedKmh = d.u16().map { $0 / 100 } }
            if on(1) { d.skip(2) }
            if on(2) { r.distanceM = d.u24() }
            if on(3) { r.cadence = d.u16(); d.skip(2) }
            if on(4) { d.skip(2) }
            if on(5) { d.skip(4) }
            if on(6) { r.inclinePercent = d.s16().map { $0 / 10 }; d.skip(2) }
            if on(7) { r.resistance = d.s16() }
            if on(8) { r.powerW = d.s16() }
            if on(9) { d.skip(2) }
            if on(10) { r.kcal = d.u16(); d.skip(3) }
            if on(11) { r.heartRate = d.u8() }
            if on(12) { d.skip(1) }
            if on(13) { r.elapsedS = d.u16() }
        }
        return r
    }

    /// Some machines send speed and distance in separate notifications: later values fill in, older ones stay.
    public static func merge(_ old: MachineReading?, _ new: MachineReading) -> MachineReading {
        guard var r = old, r.kind == new.kind else { return new }
        func take<T>(_ k: WritableKeyPath<MachineReading, T?>) { if let v = new[keyPath: k] { r[keyPath: k] = v } }
        take(\.speedKmh); take(\.distanceM); take(\.inclinePercent); take(\.cadence); take(\.strokeRate); take(\.strokes)
        take(\.paceS500); take(\.resistance); take(\.powerW); take(\.kcal); take(\.heartRate); take(\.elapsedS)
        return r
    }
}
