import CoreMotion
import Foundation
import WatchConnectivity

/// Records the Watch's motion through each workout and sends it to the iPhone afterwards (James, 15 Dec: collect
/// motion now, to correlate later with sets, reps, tempo, form and effort; not used for anything yet).
///
/// File layout: a JSON header line ({"format":1,"start":<unix s>,"hz":50,"fields":[...]}) then little-endian
/// Float32 records of 10 values: seconds since start, user acceleration x y z (g), rotation rate x y z (rad/s),
/// gravity x y z (g). About 2 KB a second, 7 MB an hour.
final class MotionRecorder: @unchecked Sendable {
    static let shared = MotionRecorder()
    static let hz = 50.0
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        return q
    }()
    // Touched only on the queue.
    private var handle: FileHandle?
    private var url: URL?
    private var start: TimeInterval = 0
    private var buffer = Data()

    private var folder: URL {
        let f = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Motion", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    func begin() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        queue.addOperation { [self] in
            let now = Date.now.timeIntervalSince1970
            let file = folder.appendingPathComponent("motion-\(Int(now)).bin")
            let header = #"{"format":1,"start":\#(now),"hz":\#(Self.hz),"fields":["t","ax","ay","az","rx","ry","rz","gx","gy","gz"]}"# + "\n"
            FileManager.default.createFile(atPath: file.path, contents: Data(header.utf8))
            handle = try? FileHandle(forWritingTo: file)
            _ = try? handle?.seekToEnd()
            url = file
            start = now
            buffer = Data()
        }
        manager.deviceMotionUpdateInterval = 1 / Self.hz
        manager.startDeviceMotionUpdates(to: queue) { [self] m, _ in
            guard let m, handle != nil else { return }
            // CoreMotion timestamps count from boot; the wall clock is close enough at 50 Hz.
            let t = Float(Date.now.timeIntervalSince1970 - start)
            let a = m.userAcceleration, r = m.rotationRate, g = m.gravity
            var v: [Float] = [t, Float(a.x), Float(a.y), Float(a.z), Float(r.x), Float(r.y), Float(r.z), Float(g.x), Float(g.y), Float(g.z)]
            v.withUnsafeMutableBytes { buffer.append(contentsOf: $0) }
            if buffer.count >= 40 * 250 { flush() }   // every 5 s
        }
    }

    private func flush() {
        guard !buffer.isEmpty else { return }
        try? handle?.write(contentsOf: buffer)
        buffer = Data()
    }

    /// Stops and sends the recording to the iPhone, named for the app's workout.
    func end(workoutID: UUID?) {
        manager.stopDeviceMotionUpdates()
        queue.addOperation { [self] in
            flush()
            try? handle?.close()
            handle = nil
            guard let url else { return }
            self.url = nil
            var meta: [String: Any] = ["kind": "motion", "start": start]
            if let workoutID { meta["workout"] = workoutID.uuidString }
            if WCSession.isSupported(), WCSession.default.activationState == .activated {
                WCSession.default.transferFile(url, metadata: meta)
            }
        }
    }

    /// A test workout: stops and keeps nothing (James, 17 Dec).
    func discard() {
        manager.stopDeviceMotionUpdates()
        queue.addOperation { [self] in
            try? handle?.close()
            handle = nil
            buffer = Data()
            if let url { try? FileManager.default.removeItem(at: url) }
            url = nil
        }
    }

    /// Recordings whose transfer never finished (they're deleted once it does) are sent again.
    func resendLeftovers() {
        queue.addOperation { [self] in
            guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
            let sending = Set(WCSession.default.outstandingFileTransfers.map { $0.file.fileURL.lastPathComponent })
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for f in files where f != url && !sending.contains(f.lastPathComponent) {
                let start = Double(f.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "motion-", with: "")) ?? 0
                WCSession.default.transferFile(f, metadata: ["kind": "motion", "start": start])
            }
        }
    }
}
