import AVFoundation
import UIKit
import MediaPlayer
import SwiftUI

/// Nyócker's own radio player. It streams the audio files artists send us directly, so nothing
/// from another service runs inside the app. One player for the whole app keeps a record
/// going while you walk the map, and it answers the lock screen and headphone buttons.
final class RadioStation: ObservableObject {
    /// The album shown on the Radio tab, and the one playing once `active` is set.
    @Published var index = 0
    @Published private(set) var track = 0
    /// An album is loaded; the dock shows while this is true.
    @Published private(set) var active = false
    @Published private(set) var playing = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0

    let releases = Content.shared.radio
    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            guard let self else { return }
            self.elapsed = time.seconds.isFinite ? time.seconds : 0
            if let length = self.player.currentItem?.duration.seconds, length.isFinite, length > 0 {
                self.duration = length
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil,
                                                             queue: .main) { [weak self] note in
            guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
            self.advance()
        }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                      object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                  AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume), self.active else { return }
            self.player.play()
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.playing = player.timeControlStatus != .paused
                self.updateNowPlaying()
            }
        }
        setUpRemoteCommands()
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        for observer in [endObserver, interruptionObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var now: Release { releases[min(index, releases.count - 1)] }
    var nowTrack: Release.Track? { now.tracks.indices.contains(track) ? now.tracks[track] : nil }

    func isPlaying(_ release: Int, track number: Int? = nil) -> Bool {
        active && index == release && (number == nil || track == number)
    }

    /// Shows an album on the Radio tab without touching what is playing.
    func show(_ index: Int) {
        guard !active else { browse = index; return }
        self.index = index
    }

    /// The album the Radio tab is showing while another one plays.
    @Published var browse: Int?

    func play(_ index: Int, track number: Int = 0) {
        guard releases.indices.contains(index) else { return }
        browse = nil
        self.index = index
        track = number
        load()
        resume()
    }

    func toggle() {
        if playing {
            player.pause()
        } else if player.currentItem == nil {
            play(index, track: track)
        } else {
            resume()
        }
    }

    func next() {
        if track + 1 < now.tracks.count {
            track += 1
        } else {
            index = (index + 1) % releases.count
            track = 0
        }
        load()
        resume()
    }

    /// Back to the start of the song, or to the one before if it has only just begun.
    func previous() {
        if elapsed > 3 {
            seek(to: 0)
            return
        }
        if track > 0 {
            track -= 1
        } else {
            index = (index - 1 + releases.count) % releases.count
            track = max(now.tracks.count - 1, 0)
        }
        load()
        resume()
    }

    func seek(to seconds: Double) {
        elapsed = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) { [weak self] _ in
            DispatchQueue.main.async { self?.updateNowPlaying() }
        }
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        active = false
        playing = false
        elapsed = 0
        duration = 0
        browse = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func load() {
        guard let url = nowTrack?.link else { return }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        elapsed = 0
        duration = nowTrack?.seconds ?? 0
        active = true
        updateNowPlaying()
    }

    private func resume() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        player.play()
    }

    /// At the end of a song: the next one, then the next album, like a radio.
    private func advance() {
        next()
    }

    // MARK: Lock screen and Control Centre

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            guard let self, self.active else { return .noActionableNowPlayingItem }
            self.resume()
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.player.pause()
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self, self.active else { return .noActionableNowPlayingItem }
            self.toggle()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self, self.active else { return .noActionableNowPlayingItem }
            self.next()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self, self.active else { return .noActionableNowPlayingItem }
            self.previous()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self.seek(to: event.positionTime)
            return .success
        }
    }

    private func updateNowPlaying() {
        guard active, let song = nowTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: now.artist,
            MPMediaItemPropertyAlbumTitle: now.release,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        let colour = UIColor(Color(css: now.color))
        let cover = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { context in
            UIColor(red: 0.067, green: 0.071, blue: 0.078, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
            colour.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 96, y: 96, width: 108, height: 108))
        }
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: cover.size) { _ in cover }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

struct RadioScreen: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var station: RadioStation
    let showOnMap: (Spot) -> Void

    private var radio: [Release] { station.releases }
    /// The album on screen: the one being browsed, else the one playing or picked.
    private var index: Int { station.browse ?? station.index }
    private var shown: Release { radio[min(index, radio.count - 1)] }
    private var live: Bool { station.isPlaying(index) }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    ScreenTitle(title: "Rádió Nyócker")
                    Text("8.8 FM").font(.subheadline.weight(.bold)).foregroundStyle(theme.muted).fixedSize()
                }
                if radio.isEmpty {
                    Text("New albums are on their way, sent to us by the artists themselves.")
                        .font(.subheadline).foregroundStyle(theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    nowCard
                    trackList
                    playlist
                }
            }
            .padding(16)
        }
        .background(theme.bg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if station.active { Color.clear.frame(height: 72) }
        }
    }

    private var nowCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                SpinningVinyl(label: Color(css: shown.color), spinning: live && station.playing)
                    .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Album \(index + 1) of \(radio.count)").font(.footnote.weight(.medium)).foregroundStyle(theme.accent)
                    Text(shown.artist).font(.title3.weight(.bold)).foregroundStyle(theme.text)
                    Text(shown.release).font(.subheadline).foregroundStyle(theme.muted)
                }
            }
            Text(shown.meta).font(.subheadline).foregroundStyle(theme.muted)
            if let heard = shown.heard, !heard.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("HEARD LIVE IN THE DISTRICT").font(.caption2.weight(.heavy)).tracking(0.8)
                        .foregroundStyle(theme.accent)
                    ForEach(heard, id: \.spot) { line in
                        Text(line.source.map { "\(line.note) (\($0))" } ?? line.note)
                            .font(.footnote).foregroundStyle(theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    PlaceChips(spots: shown.venues, open: showOnMap)
                }
            }

            if live {
                VStack(spacing: 4) {
                    Slider(value: Binding(get: { min(station.elapsed, max(station.duration, 1)) },
                                          set: { station.seek(to: $0) }),
                           in: 0...max(station.duration, 1))
                        .tint(theme.accent)
                        .accessibilityLabel("Position in song")
                    HStack {
                        Text(clock(station.elapsed))
                        Spacer()
                        Text(station.nowTrack?.title ?? "").lineLimit(1)
                        Spacer()
                        Text(clock(station.duration))
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(theme.muted)
                }
                HStack(spacing: 28) {
                    transport("backward.fill", "Previous song") { station.previous() }
                    transport(station.playing ? "pause.fill" : "play.fill", station.playing ? "Pause" : "Play", big: true) {
                        station.toggle()
                    }
                    transport("forward.fill", "Next song") { station.next() }
                }
                .frame(maxWidth: .infinity)
            } else {
                Button { station.play(index) } label: { Label("Play album", systemImage: "play.fill") }
                    .buttonStyle(PrimaryButton())
            }

            HStack(spacing: 10) {
                Button("Previous album") { browse(-1) }.buttonStyle(OutlineButton())
                Button("Next album") { browse(1) }.buttonStyle(OutlineButton())
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(shown.rights ?? "Played on Nyócker with the artist's permission.")
                    .font(.footnote).foregroundStyle(theme.muted)
                if let page = shown.link {
                    Button { openURL(page) } label: {
                        Label("Artist's page", systemImage: "arrow.up.right.square").font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(theme.accent)
                }
            }
        }
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var trackList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Songs").font(.headline).foregroundStyle(theme.text).padding(.top, 4)
            ForEach(Array(shown.tracks.enumerated()), id: \.element.id) { number, song in
                let current = station.isPlaying(index, track: number)
                Button { station.play(index, track: number) } label: {
                    HStack(spacing: 12) {
                        Text(String(format: "%02d", number + 1)).font(.footnote.weight(.bold).monospacedDigit())
                        Text(song.title).font(.subheadline.weight(current ? .bold : .regular))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        if current {
                            Image(systemName: "waveform").font(.footnote.weight(.bold)).accessibilityLabel("Playing")
                        } else if let seconds = song.seconds {
                            Text(clock(seconds)).font(.caption.monospacedDigit()).opacity(0.7)
                        }
                    }
                    .foregroundStyle(current ? Color.ink : theme.text)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(current ? theme.fill : theme.surface, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var playlist: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Albums").font(.headline).foregroundStyle(theme.text).padding(.top, 4)
            ForEach(Array(radio.enumerated()), id: \.element.id) { i, release in
                Button { station.show(i) } label: {
                    HStack(spacing: 12) {
                        Text(String(format: "%02d", i + 1)).font(.subheadline.weight(.bold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(release.artist).font(.subheadline.weight(.bold))
                            Text(release.release).font(.footnote).multilineTextAlignment(.leading)
                            if !release.venues.isEmpty {
                                Label(release.venues.map(\.n).joined(separator: ", "), systemImage: "mappin")
                                    .font(.caption2.weight(.semibold)).opacity(0.8)
                            }
                        }
                        Spacer()
                        if station.isPlaying(i) {
                            Image(systemName: "waveform").font(.footnote.weight(.bold)).accessibilityLabel("Playing")
                        }
                    }
                    .foregroundStyle(i == index ? Color.ink : theme.text)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(i == index ? theme.fill : theme.surface, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func transport(_ symbol: String, _ label: String, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: big ? 24 : 18, weight: .bold))
                .foregroundStyle(big ? Color.ink : theme.text)
                .frame(width: big ? 64 : 48, height: big ? 64 : 48)
                .background(big ? theme.fill : theme.raised, in: Circle())
        }
        .accessibilityLabel(label)
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    private func browse(_ by: Int) {
        station.show((index + by + radio.count) % radio.count)
    }
}

/// The bar above the tabs while an album is loaded: what's on, play or pause, next, stop.
struct RadioDock: View {
    @Environment(\.theme) private var theme
    @ObservedObject var station: RadioStation

    var body: some View {
        HStack(spacing: 12) {
            SpinningVinyl(label: Color(css: station.now.color), spinning: station.playing)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(station.nowTrack?.title ?? station.now.release).font(.subheadline.weight(.bold))
                    .foregroundStyle(theme.text).lineLimit(1)
                Text(station.now.artist).font(.caption).foregroundStyle(theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { station.toggle() } label: {
                Image(systemName: station.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Color.ink)
                    .frame(width: 40, height: 40).background(theme.fill, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(station.playing ? "Pause" : "Play")
            Button { station.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(theme.text)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next song")
            Button { station.stop() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(theme.text)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Stop radio")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(theme.surface.ignoresSafeArea(edges: .horizontal))
        .overlay(alignment: .top) { Rectangle().fill(theme.line.opacity(0.4)).frame(height: 0.5) }
    }
}

/// A record that turns while its music plays.
struct SpinningVinyl: View {
    let label: Color
    let spinning: Bool
    @State private var angle = 0.0

    var body: some View {
        Vinyl(label: label)
            .rotationEffect(.degrees(angle))
            .onAppear { if spinning { start() } }
            .onChange(of: spinning) { on in
                if on {
                    start()
                } else {
                    withAnimation(.easeOut(duration: 0.4)) { angle = angle.truncatingRemainder(dividingBy: 360) }
                }
            }
            .accessibilityHidden(true)
    }

    private func start() {
        angle = angle.truncatingRemainder(dividingBy: 360)
        withAnimation(.linear(duration: 7).repeatForever(autoreverses: false)) { angle += 360 }
    }
}

struct Vinyl: View {
    let label: Color

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0x111214))
            ForEach([0.82, 0.68], id: \.self) { Circle().stroke(Color(hex: 0x3C3F44), lineWidth: 1).scaleEffect($0) }
            Circle().fill(label).scaleEffect(0.36)
            Circle().fill(Color.ink).frame(width: 6, height: 6).offset(y: -12)
            Circle().fill(Color(hex: 0x111214)).scaleEffect(0.06)
        }
    }
}

extension View {
    /// Outside pages (news articles, venue sites, Facebook events) open in Safari, never inside Nyócker.
    func opensInSafari(_ url: Binding<URL?>) -> some View {
        background(SafariOpener(url: url))
    }
}

private struct SafariOpener: View {
    @Binding var url: URL?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Color.clear
            .onChange(of: url) { link in
                guard let link else { return }
                openURL(link)
                url = nil
            }
            .accessibilityHidden(true)
    }
}
