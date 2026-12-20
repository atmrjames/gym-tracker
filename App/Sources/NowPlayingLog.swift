import Foundation
import MediaPlayer
import SwiftData
import GymStore

/// Notes what plays from the Music app during a workout (James, 20 Dec: "show what was playing"). iOS only lets an
/// app read the Music app's own player: Spotify, Podcasts and other apps don't share what they play.
@MainActor final class NowPlayingLog {
    static let shared = NowPlayingLog()
    private var task: Task<Void, Never>?
    private var last: MPMediaEntityPersistentID?

    /// Every 20 s while the workout is active.
    func track(_ workout: Workout, _ context: ModelContext) {
        guard task == nil, workout.status == .active else { return }
        task = Task { [weak self] in
            if MPMediaLibrary.authorizationStatus() == .notDetermined { _ = await MPMediaLibrary.requestAuthorization() }
            guard MPMediaLibrary.authorizationStatus() == .authorized else { self?.task = nil; return }
            while !Task.isCancelled, workout.status == .active {
                self?.sample(workout, context)
                try? await Task.sleep(for: .seconds(20))
            }
            self?.task = nil
        }
    }

    func stop() { task?.cancel(); task = nil; last = nil }

    private func sample(_ workout: Workout, _ context: ModelContext) {
        let player = MPMusicPlayerController.systemMusicPlayer
        guard player.playbackState == .playing, let item = player.nowPlayingItem, item.persistentID != last else { return }
        last = item.persistentID
        let title = item.title ?? "Unknown"
        let line = Date.now.formatted(date: .omitted, time: .shortened) + " " + title + (item.artist.map { " · " + $0 } ?? "")
        workout.nowPlaying.append(line)
        try? context.save()
    }
}
