import Foundation

/// What the iPhone and Watch say to each other over the mirrored workout session. The iPhone owns the workout:
/// it sends a snapshot after every change, and the Watch sends commands back. A command is keyed by set ID, so
/// sending it twice (after a dropped connection or a Watch app relaunch) changes nothing.
enum WatchMessage: Codable, Sendable {
    case snapshot(WatchSnapshot)
    case log(set: UUID, reps: Int?, kg: Double?, seconds: Double?, at: Date)
    case skip(set: UUID)
    case addRest(seconds: Int)
    case skipRest
    /// Pause or resume from the Watch (James, 14 Dec); the iPhone's snapshot then carries `paused`.
    case pause
    case resume
    case end(rpe: Double?)
    case heartRate(Double)
    /// Active calories so far, from the Watch (James, 24 Dec).
    case calories(Double)
    /// iPhone to Watch: a tap on the wrist for an AirPods nod (or shake) when the voice is off (James, 15 Dec).
    case haptic(success: Bool)
    /// A timed set's countdown, from either side (James, 15 Dec: a timer started on one shows on the other).
    case startCountdown(set: UUID)
    /// Stop: log the time so far (`log`), or throw it away.
    case stopCountdown(log: Bool)
    /// RIR and quick notes for the exercise a set belongs to, from the Watch (James, 14 and 17 Dec: full Watch logging).
    case rir(set: UUID, value: Int?)
    case tag(set: UUID, tag: String)

    var data: Data? { try? JSONEncoder().encode(self) }
    static func decode(_ data: Data) -> WatchMessage? { try? JSONDecoder().decode(WatchMessage.self, from: data) }
}

struct WatchSnapshot: Codable, Equatable, Sendable {
    var workoutID: UUID
    var name: String
    var startedAt: Date
    var restEnds: Date?
    var ended: Bool
    /// Every set in the order it's done.
    var sets: [WatchSet]
    /// Paused on the iPhone (tap the clock): the Watch pauses its Health session too, so the time doesn't count.
    var paused: Bool? = nil
    /// A test workout: the Watch discards its Health workout instead of saving it (James, 15 Dec).
    var test: Bool? = nil
    /// The workout clock: started this long ago, less pauses; frozen at `pausedElapsed` while paused.
    var clockStart: Date? = nil
    var pausedElapsed: Double? = nil
    /// A timed set counting down on the iPhone: which set, when the 3, 2, 1 ends and when it reaches zero.
    var countdown: WatchCountdown? = nil
    /// An exercise just finished that has no RIR yet: the Watch asks for it, as the iPhone's bar does.
    var rir: WatchRIR? = nil
    /// The exercise just finished once it has its RIR: the Watch keeps its quick notes up if the RIR was picked there
    /// (James, 24 Dec). Apart from `rir`, which an older Watch app takes as still to be asked.
    var rated: WatchRIR? = nil
    /// When it should finish at his usual pace, as the iPhone's bar shows it (James, 20 Dec).
    var finishAt: Date? = nil

    var next: WatchSet? { sets.first { $0.status == .planned } }
    var done: Int { sets.filter { $0.status == .completed }.count }
}

struct WatchRIR: Codable, Equatable, Sendable {
    /// Its last logged set, which names the exercise to the iPhone.
    var set: UUID
    var exercise: String
    var tags: [String]
    var chosenTags: [String]
    /// The RIR picked, 4 for 4 or more.
    var value: Int? = nil
}

struct WatchCountdown: Codable, Equatable, Sendable {
    var set: UUID
    var starts: Date
    var ends: Date
}

struct WatchSet: Codable, Equatable, Identifiable, Sendable {
    enum Status: String, Codable, Sendable { case planned, completed, skipped }
    var id: UUID
    var exercise: String
    /// "Set 2 of 4", "Ramp set 1 of 2"
    var label: String
    /// "10-12 reps · 140 kg · RIR 2"
    var target: String
    var timed: Bool
    var reps: Int?
    var kg: Double?
    var seconds: Double?
    var restS: Int
    var status: Status
    var precaution: String?
    /// The loads this exercise's equipment has, for the Digital Crown; empty means any weight in 0.5 kg steps.
    var loads: [Double]
    /// SF Symbol for the exercise's type (push/pull, upper/lower/core, cardio, mobility).
    var symbol: String? = nil
    /// False for a stretch: ticked off with no countdown (James, 18 Dec). Nil from an older phone: as timed.
    var countdown: Bool? = nil
    /// "Level 5 · 85-95 rpm" for a bike section, under its countdown (James, 26 Dec).
    var level: String? = nil
}
