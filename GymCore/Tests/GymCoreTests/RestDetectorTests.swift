import Testing
import Foundation
@testable import GymCore

@Suite struct RestDetectorTests {
    /// Quiet at 0.01 g, sets of 30 s at 0.3 g starting at 60, 180, 300 s; each logged 8 s after it ends.
    func synthetic() -> (RestDetector.Recording, [(id: Int, at: Date)]) {
        var x = [Double](repeating: 0.01, count: 420)
        for s in [60, 180, 300] { for i in s..<(s + 30) { x[i] = i % 7 == 0 ? 0.05 : 0.3 } }
        let rec = RestDetector.Recording(start: 1000, intensity: x)
        let logs = [60, 180, 300].enumerated().map { (id: $0.offset, at: Date(timeIntervalSince1970: 1000 + Double($0.element + 38))) }
        return (rec, logs)
    }

    @Test func findsEachSetAndTheRestBetween() {
        let (rec, logs) = synthetic()
        let spans = RestDetector.detect(rec, logged: logs)
        #expect(spans.count == 3)
        let s1 = spans[1]!
        #expect(abs(s1.start.timeIntervalSince1970 - 1180) <= 2)
        #expect(abs(s1.end.timeIntervalSince1970 - 1210) <= 2)
        let rests = RestDetector.rests(spans, order: [0, 1, 2])
        #expect(abs(rests[1]! - 90) <= 4)
        #expect(rests[0] == nil)
    }

    @Test func readsTheRecorderFormat() {
        var data = Data(#"{"format":1,"start":1000,"hz":50}"#.utf8 + [0x0A])
        for i in 0..<100 {
            var v: [Float] = [Float(i) / 50, 0.3, 0, 0, 0, 0, 0, 0, 0, -1]
            v.withUnsafeBytes { data.append(contentsOf: $0) }
        }
        let rec = RestDetector.read(data)
        #expect(rec?.start == 1000)
        #expect(rec?.intensity.count == 2)
        #expect(abs((rec?.intensity[0] ?? 0) - 0.3) < 0.001)
    }
}
