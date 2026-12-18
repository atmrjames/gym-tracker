import Testing
import Foundation
@testable import GymCore

@Suite struct RestDetectorTests {
    /// Quiet at 0.01 g, sets of 30 s at 0.3 g starting at 60, 180, 300 s; each logged 15 s after it ends, with
    /// the wrist raised to log 6 s before.
    func synthetic() -> (RestDetector.Recording, [(id: Int, at: Date)]) {
        var x = [Double](repeating: 0.01, count: 420)
        for s in [60, 180, 300] {
            for i in s..<(s + 30) { x[i] = i % 7 == 0 ? 0.05 : 0.3 }
            for i in (s + 39)..<(s + 44) { x[i] = 0.5 }   // the logging gesture
        }
        let rec = RestDetector.Recording(start: 1000, intensity: x)
        let logs = [60, 180, 300].enumerated().map { (id: $0.offset, at: Date(timeIntervalSince1970: 1000 + Double($0.element + 45))) }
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
        #expect(rec?.seconds == 2)
        #expect(abs((rec?.acceleration[0] ?? 0) - 0.3) < 0.001)
    }

    /// Alternating-arm curls: the Watch's arm moves 6 s in every 9, the other arm's turn still. One set, not twelve.
    @Test func keepsAlternatingArmsAsOneSet() {
        var x = [Double](repeating: 0.01, count: 300)
        for rep in 0..<12 { for i in (40 + rep * 9)..<(40 + rep * 9 + 6) { x[i] = 0.3 } }   // 40 to 145
        for i in 155..<160 { x[i] = 0.5 }
        let rec = RestDetector.Recording(start: 0, intensity: x)
        let spans = RestDetector.detect(rec, logged: [(id: 1, at: Date(timeIntervalSince1970: 161))])
        #expect(spans.count == 1)
        #expect(abs(spans[1]!.start.timeIntervalSince1970 - 40) <= 2)
        #expect(abs(spans[1]!.end.timeIntervalSince1970 - 145) <= 3)
        #expect(RestDetector.rhythm(rec, spans[1]!)?.period == 9)
        #expect(RestDetector.rhythm(rec, spans[1]!)?.cycles == 12)
    }

    /// The Watch hand holding a handle: nothing moves but the wrist raised to log. No set rather than the gesture.
    @Test func noSpanForTheLoggingGestureAlone() {
        var x = [Double](repeating: 0.01, count: 200)
        for i in 100..<108 { x[i] = 0.6 }
        let spans = RestDetector.detect(RestDetector.Recording(start: 0, intensity: x),
                                        logged: [(id: 1, at: Date(timeIntervalSince1970: 108))])
        #expect(spans.isEmpty)
    }

    /// His own recording, when one is given (MOTION_FILE and MOTION_LOGS, unix times): prints each set's span.
    @Test func realRecording() throws {
        guard let path = ProcessInfo.processInfo.environment["MOTION_FILE"],
              let logs = ProcessInfo.processInfo.environment["MOTION_LOGS"] else { return }
        let rec = try #require(RestDetector.read(Data(contentsOf: URL(fileURLWithPath: path))))
        let times = logs.split(separator: ",").compactMap { Double($0) }
        let spans = RestDetector.detect(rec, logged: times.map { (id: Int($0), at: Date(timeIntervalSince1970: $0)) })
        for t in times {
            if let s = spans[Int(t)] {
                print("SPAN", Int(t), Int(s.start.timeIntervalSince1970 - t), Int(s.end.timeIntervalSince1970 - t),
                      RestDetector.rhythm(rec, s).map { "\($0.period)s x\($0.cycles)" } ?? "-")
            } else { print("SPAN", Int(t), "none") }
        }
    }
}
