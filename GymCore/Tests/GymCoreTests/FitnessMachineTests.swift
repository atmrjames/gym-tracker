import Testing
@testable import GymCore

@Suite struct FitnessMachineTests {
    @Test func treadmillSpeedDistanceIncline() {
        // Flags 0x000C: speed present (bit 0 clear), total distance (bit 2), incline (bit 3).
        // Speed 10.50 km/h = 1050, distance 1234 m, incline 2.5 % = 25, ramp 0.
        let r = FitnessMachine.parse([0x0C, 0x00, 0x1A, 0x04, 0xD2, 0x04, 0x00, 0x19, 0x00, 0x00, 0x00], kind: .treadmill)
        #expect(r.speedKmh == 10.5)
        #expect(r.distanceM == 1234)
        #expect(r.inclinePercent == 2.5)
    }

    @Test func bikeCadencePowerAndElapsed() {
        // Flags: cadence (2), power (6), elapsed (11) = 0x0844. Speed 30.00, cadence 90 rpm = 180, power 200 W, 600 s.
        let r = FitnessMachine.parse([0x44, 0x08, 0xB8, 0x0B, 0xB4, 0x00, 0xC8, 0x00, 0x58, 0x02], kind: .bike)
        #expect(r.speedKmh == 30)
        #expect(r.cadence == 90)
        #expect(r.powerW == 200)
        #expect(r.elapsedS == 600)
    }

    @Test func rowerAndShortPackets() {
        // Flags: distance (2) = 0x0004. Stroke rate 26/min = 52, 300 strokes, 1500 m.
        let r = FitnessMachine.parse([0x04, 0x00, 0x34, 0x2C, 0x01, 0xDC, 0x05, 0x00], kind: .rower)
        #expect(r.strokeRate == 26 && r.strokes == 300 && r.distanceM == 1500)
        let short = FitnessMachine.parse([0x04, 0x00, 0x34], kind: .rower)
        #expect(short.distanceM == nil)
    }

    @Test func mergeKeepsEarlierFields() {
        var a = MachineReading(kind: .treadmill); a.speedKmh = 8
        var b = MachineReading(kind: .treadmill); b.distanceM = 500
        let m = FitnessMachine.merge(a, b)
        #expect(m.speedKmh == 8 && m.distanceM == 500)
    }
}
