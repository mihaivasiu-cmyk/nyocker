import SafariServices
import SwiftUI
import WebKit

/// One Bandcamp player for the whole app, so a record keeps playing on the map.
final class RadioStation: ObservableObject {
    @Published var index = 0
    @Published var active = false
    @Published var expanded = false
    /// Goes up to load the same release again from its first track.
    @Published private(set) var take = 0
    let releases = Content.shared.radio

    var now: Release { releases[index] }

    /// The order previous and next move through: the album list the record was played from.
    @Published private(set) var queue: [Int] = []

    func show(_ index: Int) {
        self.index = index
    }

    /// Previous or next release. While playing, the next one starts by itself.
    func step(_ by: Int) {
        let order = queue.contains(index) ? queue : Array(releases.indices)
        guard let at = order.firstIndex(of: index) else { return }
        index = order[(at + by + order.count) % order.count]
    }

    /// Back to the start of the track that's playing.
    func rewind() {
        if active { take += 1 } else { play(index) }
    }

    func play(_ index: Int, in queue: [Int]? = nil) {
        if let queue { self.queue = queue }
        self.index = index
        active = true
    }

    func stop() {
        active = false
        expanded = false
    }
}

/// The radio as a record library: browse by artist, label or album, open a record, play it.
struct RadioScreen: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var station: RadioStation
    @State private var shelf = Shelf.albums
    @State private var filter: Filter?
    @State private var open: Int?
    let showOnMap: (Spot) -> Void

    enum Shelf: String, CaseIterable { case artists = "Artists", labels = "Labels", albums = "Albums" }

    enum Filter: Equatable {
        case artist(String), label(String)
        var name: String { switch self { case .artist(let n), .label(let n): return n } }
    }

    private var radio: [Release] { station.releases }
    private static let hungarian = Locale(identifier: "hu_HU")

    private static func byName(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive], locale: hungarian) == .orderedAscending
    }

    /// Albums in the order the list shows them, filtered by artist or label. Previous and next follow this order.
    private var albums: [Int] {
        radio.indices.filter { i in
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
                AlbumPage(index: open, back: { self.open = nil }, play: { station.play(open, in: albums) }, showOnMap: showOnMap)
            } else {
                header
                ScrollView {
                    LazyVStack(spacing: 0) {
                        switch shelf {
                        case .artists: artistRows
                        case .labels: labelRows
                        case .albums: albumRows
                        }
                    }
                }
            }
        }
        .background(theme.bg.ignoresSafeArea())
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                ScreenTitle(title: "Rádió Nyócker", subtitle: "\(artists.count) artists · \(labels.count) labels · \(radio.count) releases")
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

    private var albumRows: some View {
        let order = albums
        return ForEach(order, id: \.self) { i in
            let release = radio[i]
            let playing = station.active && station.index == i
            row {
                open = i
            } content: {
                Cover(release: release).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 3))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if playing {
                            Image(systemName: "waveform").font(.caption.weight(.bold)).foregroundStyle(theme.accent)
                                .accessibilityLabel("Playing")
                        }
                        Text(release.release).font(.subheadline.weight(.bold))
                            .foregroundStyle(playing ? theme.accent : theme.text).lineLimit(1)
                    }
                    Text("\(release.artist) · \(release.labelName)").font(.caption).foregroundStyle(theme.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    if let year = release.year { Text(String(year)) }
                    if let tracks = release.tracks { Text("\(tracks.count) trk").opacity(0.7) }
                }
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(theme.muted)
            }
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

    /// One line per label, from the label's own Bandcamp page or the record's credits.
    private static let about: [String: String] = [
        "Blue Sun": "Budapest concept label for slow, atmospheric and psychedelic sounds, run by Hanussen & Kozmo D.",
        "Inverted Spectrum": "Experimental label with releases from Serbia, North Macedonia, Turkey, Georgia and Budapest.",
        "Hunnia Records": "Credited with Qiyan's 2020 album.",
        "Self-released": "Artists who put their records out themselves, straight from their own Bandcamp pages.",
    ]
}

/// One record: cover, credits, where it was heard in the district, the tracklist, play and buy.
private struct AlbumPage: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var station: RadioStation
    @State private var buying: URL?
    let index: Int
    let back: () -> Void
    let play: () -> Void
    let showOnMap: (Spot) -> Void

    private var release: Release { station.releases[index] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button(action: back) {
                    Label("Library", systemImage: "chevron.left").font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.accent).frame(minHeight: 44)
                }
                .buttonStyle(.plain)

                HStack(alignment: .top, spacing: 14) {
                    Cover(release: release, size: 16).frame(width: 136, height: 136).clipShape(RoundedRectangle(cornerRadius: 4))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(release.release).font(.title3.weight(.heavy)).foregroundStyle(theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(release.artist).font(.subheadline).foregroundStyle(theme.text)
                        Text([release.labelName, release.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.accent)
                        if let tracks = release.tracks, !tracks.isEmpty {
                            Text("\(tracks.count) \(tracks.count == 1 ? "track" : "tracks") · \(release.minutes) min")
                                .font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.muted)
                        }
                    }
                }

                Text(release.blurb).font(.system(.body, design: .serif).italic()).foregroundStyle(theme.text.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button(action: play) {
                        Label(station.active && station.index == index ? "Now playing" : "Play", systemImage: "play.fill")
                    }
                    .buttonStyle(PrimaryButton())
                    Button("Buy on Bandcamp") { buying = release.link }.buttonStyle(OutlineButton())
                }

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
                }

                if let tracks = release.tracks, !tracks.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { n, track in
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", n + 1)).foregroundStyle(theme.muted)
                                    .font(.system(size: 12, design: .monospaced))
                                Text(track.title).font(.subheadline).foregroundStyle(theme.text).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(String(format: "%d:%02d", track.seconds / 60, track.seconds % 60))
                                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.muted)
                            }
                            .frame(minHeight: 38)
                            .overlay(alignment: .bottom) { Rectangle().fill(theme.line.opacity(0.35)).frame(height: 0.5) }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }

                Text("Cover, music and tracklist from Bandcamp. Streams and purchases support the artist.")
                    .font(.footnote).foregroundStyle(theme.muted)
            }
            .padding(16)
        }
        .sheet(item: $buying) { WebPage(url: $0).ignoresSafeArea() }
    }
}

/// A release's cover, loaded from Bandcamp. Until it arrives, or without a network, the record's own colour.
struct Cover: View {
    let release: Release
    var size = 9

    var body: some View {
        AsyncImage(url: release.cover(size), transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Color(css: release.color).opacity(0.85)
                    .overlay(Vinyl(label: Color(css: release.color)).padding(6))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Stays mounted across tabs. Collapsing it hides the player without destroying playback.
struct RadioDock: View {
    @Environment(\.theme) private var theme
    @ObservedObject var station: RadioStation

    var body: some View {
        VStack(spacing: 0) {
            if station.expanded {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(station.now.artist).font(.headline).foregroundStyle(.white).lineLimit(1)
                        Text(station.now.release).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button("Hide") { station.expanded = false }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color(hex: 0xFFD23F))
                        .frame(minWidth: 44, minHeight: 44)
                    Button("Stop") { station.stop() }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            // Only while playing. Kept in the hierarchy when the bar is collapsed, so the web view is
            // not recreated and the record keeps going.
            if station.active {
                BandcampEmbeddedPlayer(release: station.now, take: station.take)
                    .frame(maxWidth: .infinity)
                    .frame(height: station.expanded ? 460 : 1)
                    .opacity(station.expanded ? 1 : 0.01)
                    .accessibilityHidden(!station.expanded)
                    .allowsHitTesting(station.expanded)
                    .clipped()
            }

            if !station.expanded { bar }
        }
        .background(theme.surface.ignoresSafeArea(edges: .horizontal))
        .overlay(alignment: .top) { Rectangle().fill(theme.line.opacity(0.4)).frame(height: 0.5) }
    }

    /// Height of the collapsed bar, which screens keep clear at their bottom edge.
    static let barHeight: CGFloat = 64

    /// The always-on bar: what's on, then back, rewind, play or stop, and forward.
    private var bar: some View {
        HStack(spacing: 2) {
            Button {
                if station.active { station.expanded = true } else { station.play(station.index) }
            } label: {
                HStack(spacing: 10) {
                    Cover(release: station.now)
                        .frame(width: 42, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(station.active ? "ON AIR" : "RÁDIÓ NYÓCKER")
                            .font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1)
                            .foregroundStyle(station.active ? theme.accent : theme.muted)
                        Text(station.now.artist).font(.subheadline.weight(.bold)).foregroundStyle(theme.text).lineLimit(1)
                        Text(station.now.release).font(.caption).foregroundStyle(theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(station.now.artist), \(station.now.release)")
            .accessibilityHint(station.active ? "Opens the player" : "Plays this release")

            control("backward.end.fill", "Previous release") { station.step(-1) }
            control("backward.fill", "Rewind to the start") { station.rewind() }
            Button {
                if station.active { station.stop() } else { station.play(station.index) }
            } label: {
                Image(systemName: station.active ? "stop.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.ink)
                    .frame(width: 44, height: 44)
                    .background(theme.fill, in: Circle())
            }
            .accessibilityLabel(station.active ? "Stop" : "Play")
            control("forward.end.fill", "Next release") { station.step(1) }
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(height: Self.barHeight)
    }

    private func control(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.text)
                .frame(width: 40, height: 44)
        }
        .accessibilityLabel(label)
    }
}

extension RadioDock {
    /// Keeps a screen's content clear of the always-on radio bar.
    struct Inset: ViewModifier {
        @EnvironmentObject private var station: RadioStation

        func body(content: Self.Content) -> some View {
            content.safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: station.expanded ? 0 : RadioDock.barHeight)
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

/// Apple's in-app Safari, so releases and articles open on their own sites.
struct WebPage: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let page = SFSafariViewController(url: url)
        page.preferredBarTintColor = UIColor(red: 0.063, green: 0.055, blue: 0.149, alpha: 1)
        page.preferredControlTintColor = UIColor(red: 1, green: 0.824, blue: 0.247, alpha: 1)
        return page
    }

    func updateUIViewController(_ page: SFSafariViewController, context: Context) {}
}


/// Bandcamp's official embedded player, loaded as its own page so Nyócker can press its play button:
/// music starts as soon as you tap Play. Audio stays on Bandcamp; Nyócker does not copy it.
struct BandcampEmbeddedPlayer: UIViewRepresentable {
    let release: Release
    /// A new take starts the current track again from the top.
    var take = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        // Keep Bandcamp cookies and storage in memory only, never on disk between sessions.
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.watchAudio, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 16/255, green: 14/255, blue: 38/255, alpha: 1)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        context.coordinator.load(release, take: take, in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.player != release.player {
            coordinator.load(release, take: take, in: webView)
        } else if coordinator.take != take {
            coordinator.take = take
            webView.evaluateJavaScript(Self.restart)
        }
    }

    static func embedURL(_ release: Release) -> URL? {
        guard release.player.range(of: #"^(track|album)=[0-9]+$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://bandcamp.com/EmbeddedPlayer/\(release.player)/size=large/bgcol=100e26/linkcol=ffd23f/tracklist=true/transparent=true/")
    }

    /// Remembers the audio element the player starts, so Nyócker knows whether it is playing.
    private static let watchAudio = """
    (function(){var p=HTMLMediaElement.prototype.play;HTMLMediaElement.prototype.play=function(){window.__nyAudio=this;return p.apply(this,arguments);};})();
    """

    /// Presses Bandcamp's play button once the player is ready. Stops trying as soon as audio has started,
    /// so it never presses twice and pauses the record.
    fileprivate static let start = """
    (function(){var tries=0;function go(){if(window.__nyAudio)return;var b=document.getElementById('big_play_button');if(b)b.click();if(++tries<8)setTimeout(go,600);}go();})();
    """

    private static let restart = """
    (function(){var a=window.__nyAudio;if(a){a.currentTime=0;a.play();}else{var b=document.getElementById('big_play_button');if(b)b.click();}})();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var player: String?
        var take = 0

        func load(_ release: Release, take: Int, in webView: WKWebView) {
            player = release.player
            self.take = take
            if let url = BandcampEmbeddedPlayer.embedURL(release) {
                webView.load(URLRequest(url: url))
            } else {
                webView.loadHTMLString("""
                <!doctype html><html><body style="background:#100e26;color:white;font:16px -apple-system;padding:24px">
                This Bandcamp release has an invalid player identifier.
                </body></html>
                """, baseURL: nil)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(BandcampEmbeddedPlayer.start)
        }

        /// The player page itself stays here; its links (buy, artist, share) open in Safari.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            let isPlayer = url.host == "bandcamp.com" && url.path.hasPrefix("/EmbeddedPlayer/")
            if action.targetFrame?.isMainFrame == false || isPlayer || url.scheme == "about" {
                decisionHandler(.allow)
            } else {
                if url.scheme == "https" { UIApplication.shared.open(url) }
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, url.scheme == "https" { UIApplication.shared.open(url) }
            return nil
        }
    }
}
