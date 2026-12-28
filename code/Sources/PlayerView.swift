import SwiftUI

struct PlayerView: View {
    @ObservedObject var player: SpotifyPlayer
    @ObservedObject var lyrics: Lyrics
    let ink: Color
    let still: Bool

    var body: some View {
        ZStack {
            if case .track(let track) = player.state {
                Group { if lyrics.isShown { singing(track) } else { playing(track) } }.transition(.opacity)
            } else {
                message.transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: still ? 0.15 : 0.25), value: hasTrack)
        .animation(.easeInOut(duration: still ? 0.15 : 0.25), value: lyrics.isShown)
        .foregroundStyle(ink)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hasTrack: Bool { if case .track = player.state { true } else { false } }

    // MARK: Track

    private func playing(_ track: Track) -> some View {
        HStack(spacing: 14) {
            cover
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 14, weight: .semibold))
                    Text(track.artist).font(.system(size: 12, weight: .medium)).opacity(0.85)
                }
                .lineLimit(1)
                .id(track.id)
                .transition(still ? .opacity : .asymmetric(insertion: .push(from: .trailing), removal: .opacity))
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                Spacer(minLength: 4)
                ProgressRow(track: track, ink: ink, player: player)
                Spacer(minLength: 2)
                HStack(spacing: 4) {
                    control("shuffle", track.shuffles ? "Turn shuffle off" : "Turn shuffle on", 11.5, lit: track.shuffles, action: player.toggleShuffle)
                    control("backward.fill", "Previous track", 14) { player.send(.previous) }
                    control(track.isPlaying ? "pause.fill" : "play.fill", track.isPlaying ? "Pause" : "Play", 19) { player.send(.playPause) }
                    control("forward.fill", "Next track", 14) { player.send(.next) }
                    control("repeat", track.repeats ? "Turn repeat off" : "Turn repeat on", 11.5, lit: track.repeats, action: player.toggleRepeat)
                    Spacer(minLength: 6)
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
                    SliderBar(value: track.volume, ink: ink, label: "Spotify volume", thickness: 4, changed: player.setVolume).frame(width: 42, height: 20)
                    control("quote.bubble", "Show lyrics", 13) { lyrics.isShown = true }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .animation(still ? .easeOut(duration: 0.15) : .smooth(duration: 0.4), value: track.id)
    }

    /// Lyrics take the place of the big controls. The cover stays.
    private func singing(_ track: Track) -> some View {
        HStack(spacing: 14) {
            cover
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    Text(track.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    control(track.isPlaying ? "pause.fill" : "play.fill", track.isPlaying ? "Pause" : "Play", 12) { player.send(.playPause) }
                    control("forward.fill", "Next track", 11) { player.send(.next) }
                    control("quote.bubble.fill", "Hide lyrics", 13) { lyrics.isShown = false }
                }
                .frame(height: 22)
                LyricsPane(lyrics: lyrics, track: track, ink: ink, still: still, seek: player.seek)
            }
        }
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ink.opacity(0.12))
            Image(systemName: "music.note").font(.system(size: 26)).opacity(0.6)
            if let art = player.artwork {
                Image(nsImage: art).resizable().scaledToFill()
                    .frame(width: 92, height: 92)
                    .id(ObjectIdentifier(art))
                    .transition(.opacity)
            }
        }
        .frame(width: 92, height: 92)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .animation(.easeInOut(duration: still ? 0.15 : 0.45), value: player.artwork)
        .accessibilityLabel("Album art")
    }

    private func control(_ symbol: String, _ label: String, _ size: CGFloat, lit: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .contentTransition(still ? .identity : .symbolEffect(.replace))
                .frame(width: 32, height: 26)
                .background(ink.opacity(lit ? 0.18 : 0), in: .capsule).contentShape(.rect)
        }
        .buttonStyle(PressStyle(still: still))
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: Everything else

    private var message: some View {
        HStack(spacing: 14) {
            Image(systemName: "music.note").font(.system(size: 24, weight: .semibold)).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(info.title).font(.system(size: 14, weight: .semibold))
                Text(info.detail).font(.system(size: 12, weight: .medium)).opacity(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                if let label = info.button {
                    Button(action: info.action) {
                        Text(label).font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(ink.opacity(0.12), in: .capsule).contentShape(.capsule)
                    }
                    .buttonStyle(PressStyle(still: still))
                    .padding(.top, 5)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 6)
    }

    private var info: (title: String, detail: String, button: String?, action: () -> Void) {
        switch player.state {
        case .notInstalled: ("Spotify isn't installed", "Install the desktop app to see your music here.", nil, {})
        case .closed: ("Spotify is closed", "Open it to see what's playing.", "Open Spotify", player.openSpotify)
        case .needsPermission: ("Connect Spotify", "macOS will ask to let Lintel control Spotify.", "Connect", player.connect)
        case .denied: ("Spotify access is off", "Turn on Spotify under Lintel in Automation.", "Open Privacy Settings", player.openPrivacySettings)
        case .idle: ("Nothing playing", "Play something in Spotify.", nil, {})
        case .failed(let reason): ("Spotify problem", reason, nil, {})
        case .checking, .track: ("Spotify", "Checking what's playing…", nil, {})
        }
    }
}

private struct ProgressRow: View {
    let track: Track
    let ink: Color
    @ObservedObject var player: SpotifyPlayer

    var body: some View {
        Ticking(isOn: track.isPlaying) {
            let live = track.position(at: track.isPlaying ? max(Date(), track.sampledAt) : track.sampledAt)
            let now = player.dragging.map { $0 * track.duration } ?? live
            HStack(spacing: 8) {
                Text(clock(now)).frame(minWidth: 30, alignment: .leading)
                SliderBar(value: track.duration > 0 ? now / track.duration : 0, ink: ink, label: "Position in song", thickness: 4,
                          ended: { player.seek(to: $0 * track.duration) }) { player.dragging = $0 }
                    .frame(height: 14)
                Text(clock(track.duration)).frame(minWidth: 30, alignment: .trailing)
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
        }
    }

    private func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct PressStyle: ButtonStyle {
    let still: Bool
    var depth: CGFloat = 0.86
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? depth : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.35), value: configuration.isPressed)
    }
}
