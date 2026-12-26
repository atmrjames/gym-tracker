import MediaPlayer
import SwiftUI

/// What the Music app is playing, for the full screen's now playing page (James, 26 Dec). iOS only shares the Music
/// app's own player: Spotify, Podcasts and other apps can't be seen or controlled from here.
@MainActor @Observable
final class MusicPlayer {
    private(set) var access = MPMediaLibrary.authorizationStatus()
    private(set) var title: String?
    private(set) var artist: String?
    private(set) var art: UIImage?
    private(set) var playing = false
    private(set) var elapsed: TimeInterval = 0
    /// 0 for radio, which has no end.
    private(set) var duration: TimeInterval = 0
    @ObservationIgnored private var player: MPMusicPlayerController { .systemMusicPlayer }

    /// Follows the player for as long as the page is up.
    func follow() async {
        if MPMediaLibrary.authorizationStatus() == .notDetermined { _ = await MPMediaLibrary.requestAuthorization() }
        access = MPMediaLibrary.authorizationStatus()
        guard access == .authorized else { return }
        player.beginGeneratingPlaybackNotifications()   // without it the player's state can be out of date
        defer { player.endGeneratingPlaybackNotifications() }
        while !Task.isCancelled {
            read()
            try? await Task.sleep(for: .seconds(0.5))
        }
    }

    func toggle() {
        if playing { player.pause() } else { player.play() }
        playing.toggle()
    }

    func next() { player.skipToNextItem() }

    /// Back to the start of the track, or to the one before in its first 3 s, as in the Music app.
    func previous() {
        if elapsed > 3 { player.skipToBeginning(); elapsed = 0 } else { player.skipToPreviousItem() }
    }

    private func read() {
        let item = player.nowPlayingItem
        if item?.title != title || item?.artist != artist { art = nil }
        title = item?.title
        artist = item?.artist
        // A streamed track's cover can come a moment after the track.
        if art == nil { art = item?.artwork?.image(at: CGSize(width: 600, height: 600)) }
        playing = player.playbackState == .playing
        duration = item?.playbackDuration ?? 0
        let at = player.currentPlaybackTime
        elapsed = at.isFinite ? max(0, at) : 0
    }
}

/// The cover, the track, how far through it is, and previous, play and next.
struct NowPlayingPanel: View {
    @State private var music = MusicPlayer()
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 18) {
            switch music.access {
            case .denied, .restricted:
                message("Gym can't see your music", "Allow Media & Apple Music for Gym in Settings.")
                button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            default:
                if let title = music.title {
                    cover
                    VStack(spacing: 2) {
                        Text(title).font(.title2.bold()).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                        if let artist = music.artist { Text(artist).font(.title3).opacity(0.85).lineLimit(1) }
                    }
                    if music.duration > 0 { progress }
                } else {
                    message("Nothing playing", "Shows what the Music app plays. Other apps, such as Spotify, don't share theirs.")
                    button("Open Music") { if let url = URL(string: "music://") { openURL(url) } }
                }
                controls
            }
        }
        .frame(maxWidth: .infinity)
        .task { await music.follow() }
    }

    private var cover: some View {
        Color.white.opacity(0.14)
            .overlay {
                if let art = music.art { Image(uiImage: art).resizable().scaledToFill() }
                else { Image(systemName: "music.note").font(.system(size: 72)).opacity(0.7) }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 18))
            .frame(maxWidth: 300)
            .accessibilityHidden(true)
    }

    private var progress: some View {
        VStack(spacing: 4) {
            ProgressView(value: min(music.elapsed, music.duration), total: music.duration).tint(.white)
            HStack {
                Text(Fmt.duration(music.elapsed.rounded(.down)))
                Spacer()
                Text("-" + Fmt.duration(max(0, music.duration - music.elapsed).rounded(.down)))
            }
            .font(.caption.monospacedDigit()).opacity(0.8)
        }
        .accessibilityHidden(true)
    }

    private var controls: some View {
        HStack(spacing: 28) {
            control("backward.fill", "Previous track", size: 30) { music.previous() }
            control(music.playing ? "pause.fill" : "play.fill", music.playing ? "Pause music" : "Play music", size: 44) { music.toggle() }
            control("forward.fill", "Next track", size: 30) { music.next() }
        }
    }

    private func control(_ icon: String, _ label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size)).contentTransition(.symbolEffect(.replace))
                .frame(width: 76, height: 76).background(.white.opacity(0.16), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "music.note").font(.system(size: 56)).opacity(0.7)
            Text(title).font(.title2.bold())
            Text(detail).font(.subheadline).opacity(0.85)
        }
        .multilineTextAlignment(.center)
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).padding(.horizontal, 20).padding(.vertical, 12).background(.white.opacity(0.2), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}
