import CryptoKit
import Foundation
import MediaPlayer
import SwiftData
import SwiftUI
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

    /// "14 tracks, mostly Fred again.. and Bicep".
    nonisolated static func summary(_ lines: [String]) -> String {
        let artists = lines.compactMap { $0.components(separatedBy: " · ").dropFirst().last }
        // Equal counts go by who played first: a dictionary's order changes each time, so the line changed as it was opened.
        let counts = Dictionary(artists.map { ($0, 1) }, uniquingKeysWith: +)
            .sorted { ($0.value, artists.firstIndex(of: $1.key)!) > ($1.value, artists.firstIndex(of: $0.key)!) }
        let top = counts.prefix(2).filter { $0.value > 1 }.map(\.key)
        let n = "\(lines.count) track\(lines.count == 1 ? "" : "s")"
        return top.isEmpty ? n : n + ", mostly " + top.joined(separator: " and ")
    }

    func stop() { task?.cancel(); task = nil; last = nil }

    private func sample(_ workout: Workout, _ context: ModelContext) {
        let player = MPMusicPlayerController.systemMusicPlayer
        guard player.playbackState == .playing, let item = player.nowPlayingItem, item.persistentID != last else { return }
        last = item.persistentID
        let title = item.title ?? "Unknown"
        let line = Date.now.formatted(date: .omitted, time: .shortened) + " " + title + (item.artist.map { " · " + $0 } ?? "")
        workout.nowPlaying.append(line)
        TrackArt.keep(item)
        try? context.save()
    }
}

/// A played track read back from its line in Workout.nowPlaying, "18:41 Title · Artist" (or "6:41 pm Title…").
struct PlayedTrack: Identifiable {
    let id: Int
    let line: String
    var time = "", title = "", artist: String?

    init(id: Int, line: String) {
        self.id = id
        self.line = line
        var rest = line[...]
        if let m = line.prefixMatch(of: /\d{1,2}[:.]\d{2}(?:\s?(?:am|pm|AM|PM|a\.m\.|p\.m\.))?\s/) {
            time = String(m.output).trimmingCharacters(in: .whitespaces)
            rest = line[m.range.upperBound...]
        }
        // The artist is after the last dot: a title can have one of its own.
        if let dot = rest.range(of: " · ", options: .backwards) {
            title = String(rest[..<dot.lowerBound])
            artist = String(rest[dot.upperBound...])
        } else { title = String(rest) }
    }
}

/// Album covers for played tracks (James, 24 Dec), kept as small files from when each was played; for older
/// workouts, looked up in the Music library. A streamed song that's in neither has none.
enum TrackArt {
    private static let folder = URL.applicationSupportDirectory.appending(path: "TrackArt", directoryHint: .isDirectory)

    private static func file(_ title: String, _ artist: String?) -> URL {
        // A stable name for the song: Swift's own hash changes at every launch.
        let name = SHA256.hash(data: Data((title + "|" + (artist ?? "")).lowercased().utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name + ".jpg")
    }

    static func keep(_ item: MPMediaItem) {
        let url = file(item.title ?? "Unknown", item.artist)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        write(item, to: url)
    }

    @discardableResult private static func write(_ item: MPMediaItem, to url: URL) -> Data? {
        guard let data = item.artwork?.image(at: CGSize(width: 150, height: 150))?.jpegData(compressionQuality: 0.8) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url)
        return data
    }

    @concurrent static func data(_ title: String, _ artist: String?) async -> Data? {
        let url = file(title, artist)
        if let data = try? Data(contentsOf: url) { return data }
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return nil }
        var filters: Set<MPMediaPredicate> = [MPMediaPropertyPredicate(value: title, forProperty: MPMediaItemPropertyTitle)]
        if let artist { filters.insert(MPMediaPropertyPredicate(value: artist, forProperty: MPMediaItemPropertyArtist)) }
        return MPMediaQuery(filterPredicates: filters).items?.first.flatMap { write($0, to: url) }
    }
}

/// What played during a workout: folded to a line and his starred track until it's opened (James, 24 Dec).
struct PlayedSection: View {
    let workout: Workout
    @Environment(\.modelContext) private var context
    @State private var open = false

    var body: some View {
        let tracks = workout.nowPlaying.enumerated().map { PlayedTrack(id: $0.offset, line: $0.element) }
        Section {
            Button { withAnimation(.smooth(duration: 0.25)) { open.toggle() } } label: {
                HStack {
                    Text(NowPlayingLog.summary(workout.nowPlaying)).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Hides the tracks" : "Shows the tracks")
            ForEach(open ? tracks : tracks.filter { $0.line == workout.starredTrack }) { t in
                PlayedRow(track: t, starred: t.line == workout.starredTrack) {
                    withAnimation(.smooth(duration: 0.25)) { workout.starredTrack = t.line == workout.starredTrack ? nil : t.line }
                    try? context.save()
                }
            }
        } header: { Text("Played") } footer: {
            if open { Text("Star one track to keep it showing when this is folded. From the Music app: other apps, such as Spotify and Podcasts, don't share what they play.") }
        }
    }
}

private struct PlayedRow: View {
    let track: PlayedTrack
    let starred: Bool
    let star: () -> Void
    @State private var art: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let art { Image(uiImage: art).resizable().scaledToFill() }
                else { Image(systemName: "music.note").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.tertiarySystemFill)) }
            }
            .frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text([track.artist, track.time.isEmpty ? nil : track.time].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: star) {
                Image(systemName: starred ? "star.fill" : "star").foregroundStyle(starred ? Color.yellow : Color.secondary)
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(starred ? "Remove the star" : "Star this track")
        }
        .task(id: track.line) { art = await TrackArt.data(track.title, track.artist).flatMap(UIImage.init(data:)) }
    }
}
