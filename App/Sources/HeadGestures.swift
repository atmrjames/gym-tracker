import AVFoundation
import UIKit
import CoreMotion
import Foundation
import SwiftData
import GymCore
import GymStore

/// AirPods head gestures during a workout (James, 12 Dec): nod twice to log the next set at its target, shake
/// your head within 10 seconds to undo it. The app says what it did in your AirPods, so the phone can stay in a
/// pocket. Head tracking works with AirPods Pro, AirPods Max and AirPods 3 or later.
@MainActor @Observable
final class HeadGestures: NSObject {
    static let shared = HeadGestures()
    static let key = "airpods.gestures"

    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.key)
            update()
        }
    }
    /// AirPods that report head movement are connected (only known while listening).
    private(set) var connected = false
    private(set) var listening = false
    /// What the last gesture did, for Settings to show it works.
    private(set) var lastEvent: String?
    /// Settings' test: listens without a workout and only says what it heard (James, 14 Dec: nod didn't work).
    private(set) var testing = false
    /// Live head angles in degrees while testing, so a gesture that isn't caught can be seen to move them.
    private(set) var pitchDegrees = 0.0
    private(set) var yawDegrees = 0.0
    private(set) var heard: (nods: Int, shakes: Int) = (0, 0)
    /// Why listening can't start, when that's known.
    var blocked: String? {
        if !manager.isDeviceMotionAvailable { return "Head tracking isn't available on this iPhone." }
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .denied, .restricted: return "Motion access is off: Settings › Privacy & Security › Motion & Fitness › Gym."
        default: return nil
        }
    }

    @ObservationIgnored private let manager = CMHeadphoneMotionManager()
    @ObservationIgnored private var detector = HeadGestureDetector()
    @ObservationIgnored private var workoutID: UUID?
    @ObservationIgnored private var lastLogged: (set: UUID, at: Date)?
    @ObservationIgnored private let speech = AVSpeechSynthesizer()
    /// Silence played while listening in a workout. Without audio playing, iOS stops head movement reaching a
    /// locked or backgrounded app, so nods worked in the Settings test but not with the phone in a pocket
    /// (James, 18 Dec).
    @ObservationIgnored private var keepAlive: AVAudioEngine?

    var available: Bool { manager.isDeviceMotionAvailable }

    private override init() {
        enabled = UserDefaults.standard.bool(forKey: Self.key)
        super.init()
        manager.delegate = self
        speech.delegate = self
    }

    /// Called with every change to the workout: listens while one is active and the setting is on.
    func sync(_ workout: Workout?) {
        guard let workout else { return }
        let active = workout.status == .active
        if active { workoutID = workout.uid } else if workoutID == workout.uid { workoutID = nil }
        update()
    }

    func setTesting(_ on: Bool) {
        testing = on
        if on { heard = (0, 0); lastEvent = nil }
        update()
    }

    private func update() {
        let want = (testing || enabled && workoutID != nil) && manager.isDeviceMotionAvailable
        if want && !listening {
            detector = HeadGestureDetector()
            listening = true
            if !testing { startKeepAlive() }
            manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let motion else { return }
                let t = motion.timestamp, pitch = motion.attitude.pitch, yaw = motion.attitude.yaw
                MainActor.assumeIsolated { self?.handle(time: t, pitch: pitch, yaw: yaw) }
            }
        } else if !want && listening {
            manager.stopDeviceMotionUpdates()
            listening = false
            connected = false
            stopKeepAlive()
        }
    }

    fileprivate func startKeepAlive() {
        guard keepAlive == nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
        buffer.frameLength = 44_100   // a second of silence, zeroed
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0
        do { try engine.start() } catch { return }
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
        keepAlive = engine
    }

    private func stopKeepAlive() {
        guard let engine = keepAlive else { return }
        engine.stop()
        keepAlive = nil
        if !speech.isSpeaking { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    /// The workout already running when the app opens (it's only told about workouts as they change).
    func resume(_ context: ModelContext) {
        guard workoutID == nil else { return }
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "active" })
        d.fetchLimit = 1
        if let w = try? context.fetch(d).first { sync(w) }
    }

    private func handle(time: TimeInterval, pitch: Double, yaw: Double) {
        connected = true
        let gesture = detector.add(time: time, pitch: pitch, yaw: yaw)
        if testing {
            pitchDegrees = pitch * 180 / .pi
            yawDegrees = yaw * 180 / .pi
            switch gesture {
            case .doubleNod: heard.nods += 1; lastEvent = "Heard a double nod"; say("Nod")
            case .shake: heard.shakes += 1; lastEvent = "Heard a shake"; say("Shake")
            case nil: break
            }
            return
        }
        switch gesture {
        case .doubleNod: logNext()
        case .shake: undoLast()
        case nil: break
        }
    }

    private func workout(_ context: ModelContext) -> Workout? {
        guard let uid = workoutID else { return nil }
        return try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.uid == uid })).first
    }

    /// Logs the next set as the Live Activity's Log Set button does: at its target, or what's typed in for it.
    private func logNext() {
        guard let context = AppStore.container?.mainContext, let w = workout(context), w.status == .active, w.pausedAt == nil else { return }
        guard let set = w.nextSet else { say("All sets are done."); return }
        let exercise = set.workoutExercise?.exerciseName ?? ""
        let timed = set.isTimed
        if Session.firstSide(set, in: w, context) {
            lastLogged = (set.uid, .now)
            say("First side done. \(Fmt.duration(Double(set.workoutExercise?.sideRestS ?? 0))) rest, then the other side.")
            return
        }
        Session.log(set, reps: timed ? nil : (set.reps ?? set.targetRepsTop),
                    weightKg: timed ? nil : (set.weightKg ?? set.targetWeightKg),
                    durationS: timed ? (set.durationS ?? set.targetDurationS) : nil, distanceM: nil, in: w, context)
        lastLogged = (set.uid, .now)
        let done = SetRow.target(set).replacingOccurrences(of: " · ", with: ", ")
        var line = "Logged \(exercise)" + (done.isEmpty ? "." : ", \(done).")
        if let next = w.nextSet, let name = next.workoutExercise?.exerciseName {
            line += name == exercise ? " Next set: \(SetRow.target(next).replacingOccurrences(of: " · ", with: ", "))." : " Next: \(name)."
        } else {
            line += " That was the last set."
        }
        lastEvent = "Nodded: logged \(exercise) at \(Date.now.formatted(date: .omitted, time: .shortened))"
        say(line.replacingOccurrences(of: " kg", with: " kilos"))
    }

    private func undoLast() {
        guard let last = lastLogged, Date.now.timeIntervalSince(last.at) < 10,
              let context = AppStore.container?.mainContext, let w = workout(context),
              let set = w.executionOrder.first(where: { $0.uid == last.set }),
              set.status == .completed || Session.undoPoint?.set == set.uid else { return }
        let timed = Session.undo(set, in: w, context)
        lastLogged = nil
        lastEvent = "Shook: undid \(set.workoutExercise?.exerciseName ?? "the set") at \(Date.now.formatted(date: .omitted, time: .shortened))"
        // Back where it was (James, 24 Dec): a timer goes on from the time it had left.
        let left = timed ? Countdown.shared.remaining() : nil
        say(left.map { "Undone. \(Spoken.duration($0)) left." } ?? "Undone.")
    }

    static let volumeKey = "voice.volume"
    /// Quieter than full, as the music dips under it (James, 24 Dec: full was very loud). Set in Settings.
    static let defaultVolume = 0.5

    /// Speaks over any music (which dips while it does), then hands the audio back at its own volume.
    private func say(_ text: String) {
        // Vibration only, if the voice is off in Settings (James, 15 Dec).
        if UserDefaults.standard.bool(forKey: "voice.off") {
            let ok = !text.lowercased().contains("undo")
            UINotificationFeedbackGenerator().notificationOccurred(ok ? .success : .warning)
            // The phone may be locked in a pocket: the Watch taps too (James, 15 Dec).
            WatchLink.shared.buzz(success: ok)
            return
        }
        let session = AVAudioSession.sharedInstance()
        // Music only ducks when the session is activated with .duckOthers: the silent keep-alive had it active
        // already (mixing), so the voice played at full music volume and was hard to hear (James, 20 Dec). Off,
        // then on again with ducking; the keep-alive restarts after speaking.
        keepAlive?.stop()
        try? session.setActive(false)
        // The plain mode, as the music itself uses, not .voicePrompt (James, 24 Dec: the voice was very loud).
        try? session.setCategory(.playback, mode: .default, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        speech.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice
        utterance.volume = Float(UserDefaults.standard.object(forKey: Self.volumeKey) as? Double ?? Self.defaultVolume)
        utterance.preUtteranceDelay = 0.15   // lets the music duck first
        speech.speak(utterance)
    }

    static let voiceKey = "voice.id"

    /// The voice picked in Settings, else the best one installed: Premium, then Enhanced, Australian then British
    /// English first (James, 18 Dec: the default sounded robotic). Siri's own voices aren't open to apps.
    static var voice: AVSpeechSynthesisVoice? {
        if let id = UserDefaults.standard.string(forKey: voiceKey), let v = AVSpeechSynthesisVoice(identifier: id) { return v }
        return voices.first ?? AVSpeechSynthesisVoice(language: "en-AU")
    }

    /// English voices, best first.
    static var voices: [AVSpeechSynthesisVoice] {
        func rank(_ v: AVSpeechSynthesisVoice) -> (Int, Int) {
            let quality = v.quality == .premium ? 0 : v.quality == .enhanced ? 1 : 2
            let place = ["en-AU", "en-GB", "en-IE", "en-NZ", "en-US"].firstIndex(of: v.language) ?? 9
            return (quality, place)
        }
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { rank($0) < rank($1) || rank($0) == rank($1) && $0.name < $1.name }
    }

    /// Says a sample in the chosen voice, for Settings.
    func preview() { say("Logged Lat Pulldown, 10 reps at 65 kilos.") }
}

extension HeadGestures: CMHeadphoneMotionManagerDelegate {
    nonisolated func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor in self.connected = true }
    }
    nonisolated func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor in self.connected = false }
    }
}

extension HeadGestures: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard !self.speech.isSpeaking else { return }
            // Music only comes back up once the ducking session is off. It used to stay on while listening in a
            // workout, which left the music quieter (James, 24 Dec). Turning it off is refused while the last of the
            // speech is still playing out, so try a few times.
            self.keepAlive?.stop()
            self.keepAlive = nil
            for _ in 0..<10 {
                do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation); break }
                catch { try? await Task.sleep(for: .milliseconds(100)) }
                if self.speech.isSpeaking { break }
            }
            // Speaking again already: its own end does this. Else, still in a workout, back to mixing silently.
            if !self.speech.isSpeaking, self.listening, !self.testing { self.startKeepAlive() }
        }
    }
}
