import Foundation
import Testing
@testable import GymCore

@Suite struct HeadGestures {
    /// Samples at 25 Hz (AirPods' rate) from a function of time; returns each gesture with its time.
    func run(_ seconds: Double, pitch: (Double) -> Double, yaw: (Double) -> Double = { _ in 0 }) -> [(Double, HeadGestureDetector.Gesture)] {
        var d = HeadGestureDetector()
        var out: [(Double, HeadGestureDetector.Gesture)] = []
        for i in 0...Int(seconds * 25) {
            let t = Double(i) / 25
            if let g = d.add(time: t, pitch: pitch(t), yaw: yaw(t)) { out.append((t, g)) }
        }
        return out
    }
    /// A nod: down 18° and back over `length` seconds, starting at `at`.
    func dip(_ t: Double, at: Double, length: Double = 0.4, depth: Double = -0.31) -> Double {
        t >= at && t <= at + length ? depth * sin(.pi * (t - at) / length) : 0
    }
    func turn(_ t: Double, at: Double, length: Double = 0.3, angle: Double) -> Double {
        t >= at && t <= at + length ? angle * sin(.pi * (t - at) / length) : 0
    }

    @Test func doubleNodCountsOnce() {
        let g = run(4) { t in 0.05 + dip(t, at: 1) + dip(t, at: 1.5) }
        #expect(g.count == 1 && g[0].1 == .doubleNod && g[0].0 > 1.8 && g[0].0 < 2.0)
    }

    @Test func singleNodsAndSlowMovesDont() {
        #expect(run(4) { t in dip(t, at: 1) }.isEmpty)                                     // one nod
        #expect(run(6) { t in dip(t, at: 1) + dip(t, at: 3.5) }.isEmpty)                    // two, far apart
        #expect(run(6) { t in dip(t, at: 1, length: 1.6) + dip(t, at: 2.8, length: 1.6) }.isEmpty)   // slow bends
        #expect(run(6) { t in t > 1 ? -0.5 : 0 }.isEmpty)                                   // looks down and stays
        #expect(run(6) { t in t > 1 && t < 3 ? -0.5 : 0 }.isEmpty)                          // and back up later
        #expect(run(4) { t in dip(t, at: 1) + dip(t, at: 1.5, depth: 0.31) }.isEmpty)       // down then up: no
    }

    @Test func oneDeepNodIsntTwo() {
        // Coming back up from one deep nod, past halfway but still well off rest, isn't a second nod.
        for depth in [0.35, 0.52] {
            for length in [0.5, 0.8] {
                #expect(run(4) { t in dip(t, at: 1, length: length, depth: depth) }.isEmpty)
                #expect(run(4) { t in   // and swinging past rest on the way back
                    dip(t, at: 1, length: length, depth: depth) + dip(t, at: 1 + length, length: length, depth: -0.6 * depth)
                }.isEmpty)
            }
        }
    }

    @Test func nodsThatSwingPastRestCount() {
        // As in James's recording (14 Dec): each nod swings about 20 degrees one way, then the other.
        let g = run(4) { t in t >= 1 && t <= 3 ? 0.38 * sin(2 * .pi * (t - 1)) : 0 }
        #expect(g.map(\.1) == [.doubleNod])
    }

    @Test func nodAfterLookingDownStillWorks() {
        // Head settles 30° down (on a bench), then nods twice from there.
        let g = run(8) { t in (t > 1 ? -0.5 : 0) + dip(t, at: 5, depth: -0.3) + dip(t, at: 5.5, depth: -0.3) }
        #expect(g.map(\.1) == [.doubleNod])
    }

    @Test func shakeAndWrapAround() {
        let g = run(4, pitch: { _ in 0 }) { t in turn(t, at: 1, angle: 0.7) + turn(t, at: 1.3, angle: -0.7) }
        #expect(g.map(\.1) == [.shake])
        // Same shake while facing backwards, where yaw wraps between π and -π.
        let wrapped = run(4, pitch: { _ in 0 }) { t in
            let y = .pi - 0.05 + turn(t, at: 1, angle: 0.7) + turn(t, at: 1.3, angle: -0.7)
            return y > .pi ? y - 2 * .pi : y
        }
        #expect(wrapped.map(\.1) == [.shake])
        #expect(run(4, pitch: { _ in 0 }) { t in turn(t, at: 1, angle: 0.7) }.isEmpty)     // a glance to one side
    }
}
