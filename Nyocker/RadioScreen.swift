import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// Nyócker's own radio player. It streams the files artists send us directly, so nothing from
/// another service runs inside the app. One player for the whole app keeps a record going while
/// you walk the map, and it answers the lock screen, Control Centre and headphone buttons.
final class RadioStation: ObservableObject {
    /// The record in the bar: the one playing, or the one that plays when you press play.
    @Published var index = 0
    @Published private(set) var track = 0
    /// A record is loaded (playing or paused).
    @Published private(set) var active = false
    @Published private(set) var playing = false
    /// The bar is open into the full player.
    @Published var expanded = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    let releases = Content.shared.radio

    /// The order previous and next move through: the album list the record was played from.
    @Published private(set) var queue: [Int] = []

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var observers: [NSObjectProtocol] = []
    private var statusObservation: NSKeyValueObservation?

    /// Albums whose songs are all on our host, in list order.
    var playableIndices: [Int] { releases.indices.filter { releases[$0].playable } }
    var anyPlayable: Bool { releases.contains(where: \.playable) }

    init() {
        index = releases.firstIndex(where: \.playable) ?? 0
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            guard let self else { return }
            self.elapsed = time.seconds.isFinite ? time.seconds : 0
            if let length = self.player.currentItem?.duration.seconds, length.isFinite, length > 0 {
                self.duration = length
            }
        }
        observers.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil,
                                                                queue: .main) { [weak self] note in
            guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
            self.nextTrack()
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                object: nil, queue: .main) { [weak self] note in
            guard let self, self.active,
                  let raw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                  AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume) else { return }
            self.player.play()
        })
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
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    var now: Release { releases[min(index, releases.count - 1)] }
    var songs: [Release.Track] { now.tracks ?? [] }
    var nowTrack: Release.Track? { songs.indices.contains(track) ? songs[track] : nil }

    func show(_ index: Int) {
        guard !active else { return }
        self.index = index
    }

    /// Previous or next record, in the order of the list it was played from.
    /// While a record is loaded, the new one starts playing.
    func step(_ by: Int) {
        let order = (queue.contains(index) ? queue : Array(releases.indices)).filter { releases[$0].playable }
        guard let at = order.firstIndex(of: index) else {
            if let first = order.first { if active { play(first) } else { index = first } }
            return
        }
        let next = order[(at + by + order.count) % order.count]
        if active { play(next) } else { index = next }
    }

    /// Back to the start of the song that's playing.
    func rewind() {
        if active { seek(to: 0) } else { play(index) }
    }

    func play(_ index: Int, in queue: [Int]? = nil, track number: Int = 0) {
        guard releases.indices.contains(index), releases[index].playable else { return }
        if let queue { self.queue = queue }
        self.index = index
        track = number
        load()
        resume()
    }

    func toggle() {
        if !active {
            play(releases[index].playable ? index : (playableIndices.first ?? index))
        } else if playing {
            player.pause()
        } else {
            resume()
        }
    }

    /// The next song; after the last one, the next record, like a radio.
    func nextTrack() {
        if track + 1 < songs.count {
            track += 1
            load()
            resume()
        } else {
            step(1)
        }
    }

    /// The start of this song, or the one before if it has only just begun.
    func previousTrack() {
        if elapsed > 3 || track == 0 {
            seek(to: 0)
        } else {
            track -= 1
            load()
            resume()
        }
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
        expanded = false
        elapsed = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func load() {
        guard let url = nowTrack?.link else { return }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        elapsed = 0
        duration = Double(nowTrack?.seconds ?? 0)
        active = true
        updateNowPlaying()
    }

    private func resume() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        player.play()
    }

    // MARK: Lock screen and Control Centre

    private var artwork: (id: String, image: UIImage)?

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
            self.nextTrack()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self, self.active else { return .noActionableNowPlayingItem }
            self.previousTrack()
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
        if let artwork, artwork.id == now.id {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.image.size) { _ in artwork.image }
        } else {
            loadArtwork(for: now)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// The artist's cover for the lock screen, fetched once per record.
    private func loadArtwork(for release: Release) {
        guard let url = release.coverURL else { return }
        let id = release.id
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.now.id == id else { return }
                self.artwork = (id, image)
                self.updateNowPlaying()
            }
        }.resume()
    }
}

/// The radio as a record library: browse by artist, label or album, open a record, play it.
struct RadioScreen: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var station: RadioStation
    @State private var shelf = Shelf.albums
    @State private var filter: Filter?
    @State private var open: Int?
    @State private var query = ""
    let showOnMap: (Spot) -> Void

    enum Shelf: String, CaseIterable { case albums = "Albums", artists = "Artists", labels = "Labels" }

    enum Filter: Equatable {
        case artist(String), label(String)
        var name: String { switch self { case .artist(let n), .label(let n): return n } }
    }

    private var radio: [Release] { station.releases }
    private static let hungarian = Locale(identifier: "hu_HU")

    private static func byName(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive], locale: hungarian) == .orderedAscending
    }

    /// Albums in the order the list shows them, filtered by artist, label or search. Previous and next follow this order.
    private var albums: [Int] {
        let words = query.trimmingCharacters(in: .whitespaces)
        return radio.indices.filter { i in
            if !words.isEmpty,
               "\(radio[i].artist) \(radio[i].release) \(radio[i].labelName)".range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) == nil {
                return false
            }
            switch filter {
            case .artist(let name): return radio[i].artist == name
            case .label(let name): return radio[i].labelName == name
            case nil: return true
            }
        }
        .sorted { a, b in
            let x = radio[a], y = radio[b]
            if x.artist != y.artist { return Self.byName(x.artist, y.artist) }
            return (x.year ?? 0) > (y.year ?? 0)
        }
    }

    private var artists: [(name: String, releases: [Int])] {
        Dictionary(grouping: radio.indices, by: { radio[$0].artist })
            .map { (name: $0.key, releases: $0.value) }
            .sorted { Self.byName($0.name, $1.name) }
    }

    private var labels: [(name: String, releases: [Int])] {
        Dictionary(grouping: radio.indices, by: { radio[$0].labelName })
            .map { (name: $0.key, releases: $0.value.sorted { (radio[$0].year ?? 0) > (radio[$1].year ?? 0) }) }
            .sorted { a, b in
                // Labels first, biggest first; artists' own releases at the end.
                if (a.name == "Self-released") != (b.name == "Self-released") { return b.name == "Self-released" }
                return a.releases.count != b.releases.count ? a.releases.count > b.releases.count : Self.byName(a.name, b.name)
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let open {
                AlbumPage(index: open, queue: albums, back: { self.open = nil }, showOnMap: showOnMap,
                          showArtist: { name in
                              filter = .artist(name)
                              shelf = .albums
                              self.open = nil
                          },
                          openAlbum: { self.open = $0 })
            } else {
                header
                ScrollView {
                    LazyVStack(spacing: 0) {
                        switch shelf {
                        case .artists: artistRows
                        case .labels: labelRows
                        case .albums: albumGrid
                        }
                    }
                }
            }
        }
        .background(theme.bg.ignoresSafeArea())
    }

    private var subtitle: String {
        let onAir = station.playableIndices.count
        let base = "\(artists.count) artists · \(labels.count) labels · \(radio.count) albums"
        return onAir < radio.count ? "\(base) · \(onAir) on air" : base
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                ScreenTitle(title: "Rádió Nyócker", subtitle: subtitle)
                Text("8.8 FM").font(.system(.footnote, design: .monospaced).weight(.bold)).foregroundStyle(theme.accent).fixedSize()
            }
            HStack(spacing: 0) {
                ForEach(Shelf.allCases, id: \.self) { item in
                    Button {
                        shelf = item
                        filter = nil
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(shelf == item ? Color.ink : theme.text)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(shelf == item ? theme.fill : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(shelf == item ? .isSelected : [])
                }
            }
            .padding(3)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(theme.line.opacity(0.5), lineWidth: 1))

            if shelf == .albums {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.muted)
                    TextField("Search artists, albums, labels", text: $query)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .foregroundStyle(theme.text)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(theme.muted)
                        }
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12).frame(height: 40)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.line.opacity(0.5), lineWidth: 1))
            }

            if let filter {
                HStack {
                    Text(filter.name).font(.subheadline.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                    Spacer()
                    Button {
                        self.filter = nil
                    } label: {
                        Label("All albums", systemImage: "xmark")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 10).frame(minHeight: 32)
                            .overlay(Capsule().stroke(theme.accent.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show all albums")
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line.opacity(0.5)).frame(height: 0.5) }
    }

    private var artistRows: some View {
        ForEach(artists, id: \.name) { artist in
            let first = radio[artist.releases[0]]
            let labelNames = Set(artist.releases.map { radio[$0].labelName }).sorted().joined(separator: ", ")
            row {
                filter = .artist(artist.name)
                shelf = .albums
            } content: {
                Cover(release: first).frame(width: 44, height: 44).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(artist.name).font(.subheadline.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                    Text("\(artist.releases.count == 1 ? "1 release" : "\(artist.releases.count) releases") · \(labelNames)")
                        .font(.caption).foregroundStyle(theme.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(theme.muted)
            }
        }
    }

    private var labelRows: some View {
        ForEach(labels, id: \.name) { label in
            Button {
                filter = .label(label.name)
                shelf = .albums
            } label: {
                labelCard(label.name, label.releases)
            }
            .buttonStyle(.plain)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.line.opacity(0.35)).frame(height: 0.5) }
        }
    }

    private func labelCard(_ name: String, _ releases: [Int]) -> some View {
        let artistCount: Int = Set(releases.map { radio[$0].artist }).count
        let counts: String = "\(releases.count) rel. · \(artistCount) \(artistCount == 1 ? "artist" : "artists")"
        let shown: [Int] = Array(releases.prefix(4))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.title3.weight(.heavy)).foregroundStyle(theme.text)
                Spacer()
                Text(counts).font(.system(size: 11, design: .monospaced)).foregroundStyle(theme.muted)
            }
            HStack(spacing: 6) {
                ForEach(shown, id: \.self) { (i: Int) in
                    Cover(release: radio[i]).frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 4))
                }
                if releases.count > 4 {
                    Text("+\(releases.count - 4)")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(theme.accent)
                        .frame(width: 60, height: 60)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            if let about = Self.about[name] {
                Text(about).font(.footnote).foregroundStyle(theme.muted).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    /// The albums as a cover grid, two across, like a label's discography.
    private var albumGrid: some View {
        let order = albums
        return VStack(spacing: 0) {
            if order.isEmpty {
                Text(query.isEmpty ? "No albums yet." : "Nothing matches “\(query)”.")
                    .font(.subheadline).foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 18) {
                ForEach(order, id: \.self) { i in
                    AlbumTile(index: i) { open = i }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
    }

    private func row<Content: View>(_ action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            HStack(spacing: 12) { content() }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(minHeight: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line.opacity(0.35)).frame(height: 0.5).padding(.leading, 16) }
    }

    /// One line per label, from the label's own page or the record's credits.
    private static let about: [String: String] = [
        "Blue Sun": "Budapest concept label for slow, atmospheric and psychedelic sounds, run by Hanussen & Kozmo D.",
        "Inverted Spectrum": "Experimental label with releases from Serbia, North Macedonia, Turkey, Georgia and Budapest.",
        "Hunnia Records": "Credited with Qiyan's 2020 album.",
        "Self-released": "Artists who put their records out themselves.",
    ]
}

/// One album in the grid: its cover, title, artist and year, tagged ON AIR or SOON.
private struct AlbumTile: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var station: RadioStation
    let index: Int
    let action: () -> Void

    private var release: Release { station.releases[index] }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Cover(release: release)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay(alignment: .topLeading) { tag }
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 5)
                Text(release.release).font(.subheadline.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                    .padding(.top, 5)
                Text([release.artist, release.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(theme.muted).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(release.playable ? "Opens the album" : "Opens the album. Its songs are on their way.")
    }

    @ViewBuilder private var tag: some View {
        if station.active && station.index == index {
            Text(station.playing ? "ON AIR" : "PAUSED").font(Tag.font).tracking(1).modifier(Tag(on: true))
        } else if !release.playable {
            Text("SOON").font(Tag.font).tracking(1).modifier(Tag(on: false))
        }
    }

    private struct Tag: ViewModifier {
        @Environment(\.theme) private var theme
        let on: Bool
        static let font = Font.system(size: 9, weight: .bold, design: .monospaced)
        func body(content: Self.Content) -> some View {
            content
                .foregroundStyle(on ? Color.ink : Color(hex: 0xF2EFE6))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(on ? theme.fill : Color(hex: 0x16171A).opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
                .padding(6)
        }
    }
}

/// One record, laid out like a record shop's album page: title, cover, a player with a big play button,
/// the songs, then the story, where it was heard in the district, and more from the label.
private struct AlbumPage: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var station: RadioStation
    let index: Int
    /// The album list this page was opened from; previous and next follow it.
    let queue: [Int]
    let back: () -> Void
    let showOnMap: (Spot) -> Void
    let showArtist: (String) -> Void
    let openAlbum: (Int) -> Void

    private var release: Release { station.releases[index] }
    private var loaded: Bool { station.active && station.index == index }
    private var ready: Bool { release.playable }
    private var songs: [Release.Track] { release.tracks ?? [] }

    /// Other records on the same label, or by the same artist.
    private var more: [Int] {
        station.releases.indices.filter { j in
            j != index && (station.releases[j].artist == release.artist
                || (release.labelName != "Self-released" && station.releases[j].labelName == release.labelName))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: back) {
                    Label("Library", systemImage: "chevron.left").font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.accent).frame(minHeight: 44)
                }
                .buttonStyle(.plain)

                Text(release.release).font(.system(size: 26, weight: .heavy)).foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text("by").foregroundStyle(theme.muted)
                    Button { showArtist(release.artist) } label: {
                        Text(release.artist).fontWeight(.semibold).underline().foregroundStyle(theme.text)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows all albums by \(release.artist)")
                }
                .font(.subheadline).padding(.top, 2)

                Cover(release: release)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
                    .padding(.vertical, 14)

                player
                if !ready {
                    Text("The songs are on their way from the artist. Until they arrive you can browse the record here.")
                        .font(.footnote).foregroundStyle(theme.muted)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .padding(.top, 10)
                }

                tracklist.padding(.top, 14)

                Text([release.labelName, release.year.map(String.init),
                      songs.isEmpty ? nil : "\(songs.count) tracks · \(release.minutes) min"].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.accent)
                    .padding(.top, 14)
                Text(release.blurb).font(.system(.body, design: .serif).italic()).foregroundStyle(theme.text.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)

                if let heard = release.heard, !heard.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("HEARD LIVE IN THE DISTRICT").font(.caption2.weight(.heavy)).tracking(0.8).foregroundStyle(theme.accent)
                        ForEach(heard, id: \.spot) { line in
                            Text(line.source.map { "\(line.note) (\($0))" } ?? line.note)
                                .font(.footnote).foregroundStyle(theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        PlaceChips(spots: release.venues, open: showOnMap)
                    }
                    .padding(.top, 16)
                }

                Text(release.rights ?? (ready ? "Played on Nyócker with the artist's permission."
                                              : "Plays on Nyócker once the artist sends the files."))
                    .font(.footnote).foregroundStyle(theme.muted)
                    .padding(.top, 16)
                if let page = release.link {
                    Button("Artist's page") { openURL(page) }.buttonStyle(OutlineButton()).padding(.top, 10)
                }

                if !more.isEmpty {
                    Text("MORE FROM \((release.labelName != "Self-released" ? release.labelName : release.artist).uppercased())")
                        .font(.caption2.weight(.heavy)).tracking(0.8).foregroundStyle(theme.accent)
                        .padding(.top, 24)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(more, id: \.self) { j in
                                AlbumTile(index: j) { openAlbum(j) }.frame(width: 112)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .padding(16)
        }
    }

    /// The inline player: a big play button, the song, where it is, and previous and next.
    private var player: some View {
        let song = loaded ? station.nowTrack : songs.first
        return HStack(spacing: 12) {
            Button {
                if loaded { station.toggle() } else { station.play(index, in: queue) }
            } label: {
                Image(systemName: loaded && station.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(ready ? Color.ink : theme.muted)
                    .frame(width: 58, height: 58)
                    .background(ready ? theme.fill : theme.raised, in: RoundedRectangle(cornerRadius: 6))
            }
            .disabled(!ready)
            .accessibilityLabel(loaded && station.playing ? "Pause" : "Play \(release.release)")

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(song?.title ?? release.release).font(.subheadline.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(loaded ? "\(clock(station.elapsed)) / \(clock(station.duration))" : clock(Double(song?.seconds ?? 0)))
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.muted).fixedSize()
                }
                if loaded {
                    Slider(value: Binding(get: { min(station.elapsed, max(station.duration, 1)) },
                                          set: { station.seek(to: $0) }),
                           in: 0...max(station.duration, 1))
                        .tint(theme.accent)
                        .accessibilityLabel("Position in song")
                } else {
                    Capsule().fill(theme.raised).frame(height: 3).padding(.vertical, 12)
                }
            }

            VStack(spacing: 0) {
                transport("backward.end.fill", "Previous song") { station.previousTrack() }
                transport("forward.end.fill", "Next song") { station.nextTrack() }
            }
            .disabled(!loaded)
            .opacity(loaded ? 1 : 0.4)
        }
        .padding(10)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.line.opacity(0.5), lineWidth: 1))
    }

    private var tracklist: some View {
        VStack(spacing: 0) {
            ForEach(Array(songs.enumerated()), id: \.offset) { n, track in
                let current = loaded && station.track == n
                Button {
                    if current { station.toggle() } else { station.play(index, in: queue, track: n) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: current && station.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(current ? Color.ink : theme.text)
                            .frame(width: 28, height: 28)
                            .background(current ? theme.fill : Color.clear, in: Circle())
                            .overlay(Circle().stroke(current ? Color.clear : theme.line, lineWidth: 1.5))
                            .opacity(ready ? 1 : 0.35)
                        Text("\(n + 1).").font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.muted)
                            .frame(width: 24, alignment: .leading)
                        Text(track.title).font(.subheadline.weight(current ? .bold : .regular))
                            .foregroundStyle(current ? theme.accent : theme.text).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(clock(Double(track.seconds))).font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.muted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!ready)
                .overlay(alignment: .bottom) { Rectangle().fill(theme.line.opacity(0.35)).frame(height: 0.5) }
                .accessibilityLabel("\(n + 1). \(track.title), \(track.seconds / 60) minutes")
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
    }

    private func transport(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.text)
                .frame(width: 40, height: 34)
        }
        .accessibilityLabel(label)
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let whole = Int(seconds)
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// A record's cover: the one the artist sent, or one drawn from its title and colour until then.
struct Cover: View {
    let release: Release

    var body: some View {
        Group {
            if let url = release.coverURL {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        DrawnCover(release: release)
                    }
                }
            } else {
                DrawnCover(release: release)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Four cover designs in the archive colours, picked by the album's id, so each record keeps its look.
/// Drawn on a 300-point square and scaled to fit. The same designs as drawnCover() in the web app's radio.js.
struct DrawnCover: View {
    let release: Release

    private static let ink = Color(hex: 0x16171A)
    private static let paper = Color(hex: 0xF2EFE6)
    private var colour: Color { Color(css: release.color) }

    private var variant: Int {
        var h: UInt32 = 7
        for unit in release.id.utf16 { h = h &* 31 &+ UInt32(unit) }
        return Int(h % 4)
    }

    private var bits: UInt32 {
        var h: UInt32 = 7
        for unit in release.id.utf16 { h = h &* 31 &+ UInt32(unit) }
        return h
    }

    /// The title broken into at most five lines of about `width` letters.
    private func lines(_ width: Int) -> [String] {
        var out: [String] = []
        for word in release.release.split(separator: " ").map(String.init) {
            if let last = out.last, last.count + 1 + word.count <= width {
                out[out.count - 1] = last + " " + word
            } else {
                out.append(word)
            }
        }
        return Array(out.prefix(5))
    }

    private func title(width: Int, colour: Color) -> some View {
        let ls = lines(width)
        let size: CGFloat = ls.count > 3 ? 26 : ls.count > 1 ? 34 : 42
        return VStack(alignment: .leading, spacing: -size * 0.18) {
            ForEach(Array(ls.enumerated()), id: \.offset) { _, line in
                Text(line).font(.system(size: size, weight: .heavy)).foregroundStyle(colour)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
        }
    }

    private func artist(_ size: CGFloat, _ colour: Color) -> some View {
        Text(release.artist.uppercased()).font(.system(size: size, weight: .bold)).foregroundStyle(colour).lineLimit(1)
    }

    var body: some View {
        GeometryReader { geo in
            design
                .frame(width: 300, height: 300)
                .scaleEffect(min(geo.size.width, geo.size.height) / 300, anchor: .topLeading)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
    }

    @ViewBuilder private var design: some View {
        switch variant {
        case 0:
            ZStack(alignment: .topLeading) {
                colour
                title(width: 11, colour: Self.ink).padding(.leading, 20).padding(.top, 22).padding(.trailing, 14)
                VStack { Spacer(); Self.ink.opacity(0.9).frame(height: 64) }
                artist(15, Self.paper).padding(.leading, 20).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 22)
            }
        case 1:
            ZStack(alignment: .topLeading) {
                Self.ink
                ZStack {
                    Circle().fill(Color(hex: 0x0B0B0D)).frame(width: 256, height: 256)
                    ForEach([224.0, 192.0, 160.0], id: \.self) { d in
                        Circle().stroke(Color(hex: 0x2A2C31), lineWidth: 1).frame(width: d, height: d)
                    }
                    Circle().fill(colour).frame(width: 92, height: 92)
                    Circle().fill(Self.ink).frame(width: 8, height: 8)
                }
                .position(x: 196, y: 186)
                title(width: 12, colour: Self.paper).padding(.leading, 20).padding(.top, 14).padding(.trailing, 14)
                artist(13, colour).padding(.leading, 20).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 14)
            }
        case 2:
            ZStack(alignment: .topLeading) {
                colour
                VStack(spacing: 25) {
                    ForEach(0..<6, id: \.self) { i in Self.ink.opacity(0.06 + Double(i) * 0.05).frame(height: 25) }
                }
                VStack(alignment: .leading, spacing: 0) {
                    title(width: 14, colour: Self.ink)
                    Spacer(minLength: 4)
                    artist(12, Self.ink)
                }
                .padding(14)
                .frame(width: 264, height: 132, alignment: .topLeading)
                .background(Self.paper)
                .offset(x: 18, y: 150)
            }
        default:
            ZStack(alignment: .topLeading) {
                Self.paper
                ForEach(0..<16, id: \.self) { i in
                    if (bits >> UInt32(i)) & 1 == 1 {
                        (i % 3 == 0 ? Self.ink : colour)
                            .frame(width: 58, height: 36)
                            .offset(x: 20 + CGFloat(i % 4) * 66, y: 20 + CGFloat(i / 4) * 44)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    title(width: 15, colour: Self.paper)
                    Spacer(minLength: 2)
                    artist(12, colour)
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(width: 300, height: 104, alignment: .topLeading)
                .background(Self.ink)
                .offset(y: 196)
            }
        }
    }
}

/// Stays mounted across tabs, just above the tab bar. Opens into the full player.
struct RadioDock: View {
    @Environment(\.theme) private var theme
    @ObservedObject var station: RadioStation

    var body: some View {
        VStack(spacing: 0) {
            if station.expanded && station.active { player }
            bar
        }
        .background(theme.surface.ignoresSafeArea(edges: .horizontal))
        .overlay(alignment: .top) { Rectangle().fill(theme.line.opacity(0.4)).frame(height: 0.5) }
    }

    /// Height of the collapsed bar, which screens keep clear at their bottom edge.
    static let barHeight: CGFloat = 64

    /// The open player: the song, where it is, and song controls.
    private var player: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SONG \(station.track + 1) OF \(station.songs.count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1).foregroundStyle(theme.accent)
                    Text(station.nowTrack?.title ?? "").font(.headline).foregroundStyle(theme.text).lineLimit(2)
                }
                Spacer(minLength: 8)
                Button("Hide") { station.expanded = false }
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(theme.accent)
                    .frame(minWidth: 44, minHeight: 44)
                Button("Stop") { station.stop() }
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(theme.muted)
                    .frame(minWidth: 44, minHeight: 44)
            }
            Slider(value: Binding(get: { min(station.elapsed, max(station.duration, 1)) },
                                  set: { station.seek(to: $0) }),
                   in: 0...max(station.duration, 1))
                .tint(theme.accent)
                .accessibilityLabel("Position in song")
            HStack {
                Text(Self.clock(station.elapsed))
                Spacer()
                Text(Self.clock(station.duration))
            }
            .font(.system(size: 11, design: .monospaced)).foregroundStyle(theme.muted)
            HStack(spacing: 28) {
                control("backward.fill", "Previous song", size: 20) { station.previousTrack() }
                control("forward.fill", "Next song", size: 20) { station.nextTrack() }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16).padding(.top, 12)
    }

    /// The always-on bar: what's on, then previous record, rewind, play or pause, and next record.
    private var bar: some View {
        HStack(spacing: 2) {
            Button {
                if station.active { station.expanded.toggle() } else { station.play(station.index) }
            } label: {
                HStack(spacing: 10) {
                    Cover(release: station.now)
                        .frame(width: 42, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(station.playing ? "ON AIR" : "RÁDIÓ NYÓCKER")
                            .font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1)
                            .foregroundStyle(station.playing ? theme.accent : theme.muted)
                        Text(station.active ? (station.nowTrack?.title ?? station.now.release) : station.now.release)
                            .font(.subheadline.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                        Text(station.now.artist).font(.caption).foregroundStyle(theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(station.now.artist), \(station.now.release)")
            .accessibilityHint(station.active ? "Opens the player" : "Plays this release")

            control("backward.end.fill", "Previous release") { station.step(-1) }
            control("backward.fill", "Back to the start of the song") { station.rewind() }
            Button { station.toggle() } label: {
                Image(systemName: station.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.ink)
                    .frame(width: 44, height: 44)
                    .background(theme.fill, in: Circle())
            }
            .accessibilityLabel(station.playing ? "Pause" : "Play")
            control("forward.end.fill", "Next release") { station.step(1) }
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(height: Self.barHeight)
    }

    private func control(_ symbol: String, _ label: String, size: CGFloat = 15, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(theme.text)
                .frame(width: 40, height: 44)
        }
        .accessibilityLabel(label)
    }

    private static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

extension RadioDock {
    /// Keeps a screen's content clear of the always-on radio bar.
    struct Inset: ViewModifier {
        @EnvironmentObject private var station: RadioStation

        func body(content: Self.Content) -> some View {
            content.safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: station.anyPlayable ? RadioDock.barHeight : 0)
            }
        }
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
