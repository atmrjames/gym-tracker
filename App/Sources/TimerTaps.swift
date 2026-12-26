import CoreHaptics
import UIKit

/// The iPhone's taps for a timed set (James, 26 Dec: more prominent at the start and end). The standard success and
/// warning taps are easy to miss with the phone in a pocket or on the floor, so these are long buzzes at full strength.
@MainActor enum TimerTaps {
    private static var engine: CHHapticEngine?

    /// 3, 2, 1.
    static func tick() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1) }

    /// One long buzz.
    static func start() {
        if !buzz([(at: 0, length: 0.6)]) { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }

    /// Three buzzes, so it can't be taken for the start.
    static func end() {
        if !buzz([(at: 0, length: 0.35), (at: 0.5, length: 0.35), (at: 1, length: 0.6)]) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    /// False if the buzz couldn't be played, such as while the phone is locked (the notification covers that).
    private static func buzz(_ pulses: [(at: TimeInterval, length: TimeInterval)]) -> Bool {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return false }
        do {
            let engine = try Self.engine ?? CHHapticEngine()
            Self.engine = engine
            engine.playsHapticsOnly = true   // no sound, so his music isn't touched
            engine.isAutoShutdownEnabled = true
            try engine.start()
            let full = [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6)]
            let events = pulses.flatMap { p in
                // A sharp knock at the front of each buzz.
                [CHHapticEvent(eventType: .hapticTransient, parameters: full, relativeTime: p.at),
                 CHHapticEvent(eventType: .hapticContinuous, parameters: full, relativeTime: p.at, duration: p.length)]
            }
            try engine.makePlayer(with: CHHapticPattern(events: events, parameters: [])).start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            Self.engine = nil   // made again next time
            return false
        }
    }
}
