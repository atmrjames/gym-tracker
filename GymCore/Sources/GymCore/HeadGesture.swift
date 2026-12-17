import Foundation

/// Spots deliberate head gestures in AirPods head-tracking data (James, 12 Dec: nod to log a set).
///
/// Apple gives apps the head's attitude, not its gestures, so this looks for them itself:
/// - a double nod: the head dips and comes back twice, in the same direction, within about a second and a half;
/// - a shake: the head turns one way then the other past the baseline within a second.
/// A single nod is too easy to make by accident mid-lift, so it takes two. Slow movements (looking down at the
/// phone, lying on a bench) move the baseline instead of counting.
public struct HeadGestureDetector: Sendable {
    public enum Gesture: Sendable, Equatable { case doubleNod, shake }

    /// Radians the head must move from its resting angle: about 10° down for a nod, 13° sideways for a shake.
    public var nodThreshold = 0.21   // about 12°: 15° missed nods and needed hard ones (James, 15 Dec)
    public var shakeThreshold = 0.52   // about 30° (~40° for a shake)
    /// A dip that takes longer than this is a change of posture, not a nod.
    public var maxDip: TimeInterval = 1.0
    public var doubleNodWindow: TimeInterval = 2.0
    public var shakeWindow: TimeInterval = 1.0
    /// Quiet time after a gesture, so its own wobble isn't read as the next one.
    public var lockout: TimeInterval = 1.2

    private var basePitch: Double?
    private var baseYaw: Double?
    private var lastTime: TimeInterval?
    private var dipStart: (time: TimeInterval, sign: Double)?
    /// The last 0.3 s of pitch, so a nod must be quick: a slow lean down is a change of posture, not a nod.
    private var recentPitch: [(t: TimeInterval, p: Double)] = []
    /// The furthest the current dip has gone: it's back once it has come halfway home (James, 14 Dec: nods
    /// weren't caught when the head didn't settle exactly where it started).
    private var dipPeak = 0.0
    /// After a dip, the closest the head has come to rest: the next dip must move clearly away from it, so one
    /// nod's way back up isn't counted as a second.
    private var trough = 0.0
    private var dips: [(start: TimeInterval, sign: Double)] = []
    private var turns: [(time: TimeInterval, sign: Double)] = []
    private var quietUntil: TimeInterval = 0

    public init() {}

    /// Wraps an angle difference into -π...π (yaw jumps by 2π when it crosses behind the head).
    static func delta(_ a: Double, _ b: Double) -> Double { atan2(sin(a - b), cos(a - b)) }

    /// One head-tracking sample: time in seconds, pitch and yaw in radians. Returns a gesture when one completes.
    public mutating func add(time t: TimeInterval, pitch: Double, yaw: Double) -> Gesture? {
        guard let bp = basePitch, let by = baseYaw, let last = lastTime else {
            basePitch = pitch; baseYaw = yaw; lastTime = t
            return nil
        }
        let dt = max(0, min(0.5, t - last))
        lastTime = t
        let dp = Self.delta(pitch, bp), dy = Self.delta(yaw, by)
        let still = abs(dp) < nodThreshold * 0.4 && abs(dy) < shakeThreshold * 0.4
        if dipStart == nil {
            // Follow slow drift: about a second's lag at rest, and a few seconds when the head has settled a
            // little off its old resting angle. Before, the baseline only moved when the head was already close to
            // it, so after a set (head up a bit, on a bench) it stuck and the next nods fell short (James, 15 Dec:
            // ramp sets 2 and 3 not caught).
            let a = min(1, dt / (still ? 1.0 : 3.0))
            basePitch = bp + dp * a
            baseYaw = by + dy * a
        }
        if t < quietUntil { return nil }

        recentPitch = recentPitch.filter { t - $0.t <= 0.3 } + [(t, abs(dp))]
        let quick = abs(dp) - (recentPitch.map(\.p).min() ?? 0) >= nodThreshold * 0.8

        // Nods: dips in pitch that come back.
        if let start = dipStart {
            if t - start.time > maxDip {
                // Held there: a new posture. Start again from it.
                rebase(pitch: pitch, yaw: yaw)
            } else if abs(dp) < max(nodThreshold * 0.4, dipPeak * 0.5) {
                dipStart = nil
                trough = abs(dp)
                dips = dips.filter { start.time - $0.start <= doubleNodWindow } + [(start.time, start.sign)]
                if dips.filter({ $0.sign == start.sign }).count >= 2 {
                    return fire(.doubleNod, at: t)
                }
            }
        } else if abs(dp) > nodThreshold, quick, abs(dp) > trough + nodThreshold * 0.5, abs(dy) < shakeThreshold {
            dipStart = (t, dp > 0 ? 1 : -1)
            dipPeak = abs(dp)
        }
        if dipStart != nil { dipPeak = max(dipPeak, abs(dp)) }

        if dipStart == nil { trough = min(trough, abs(dp)) }

        // Shakes: past the baseline one way, then the other.
        if abs(dy) > shakeThreshold, abs(dp) < nodThreshold * 1.5 {
            let sign: Double = dy > 0 ? 1 : -1
            if turns.last?.sign != sign {
                turns = turns.filter { t - $0.time <= shakeWindow } + [(t, sign)]
                if turns.count >= 2 { return fire(.shake, at: t) }
            }
        }
        return nil
    }

    private mutating func rebase(pitch: Double, yaw: Double) {
        basePitch = pitch; baseYaw = yaw
        dipStart = nil; dips = []; turns = []
    }

    private mutating func fire(_ g: Gesture, at t: TimeInterval) -> Gesture {
        dipStart = nil; dips = []; turns = []
        quietUntil = t + lockout
        return g
    }
}
