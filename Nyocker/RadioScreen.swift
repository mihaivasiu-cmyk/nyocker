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

    func show(_ index: Int) {
        self.index = index
    }

    /// Previous or next release. While playing, opens the player so Bandcamp's play button is one tap away.
    func step(_ by: Int) {
        index = (index + by + releases.count) % releases.count
        if active { expanded = true }
    }

    /// Back to the start of the current release.
    func rewind() {
        take += 1
        if active { expanded = true } else { play(index) }
    }

    func play(_ index: Int) {
        self.index = index
        active = true
        expanded = true
    }

    func stop() {
        active = false
        expanded = false
    }
}

struct RadioScreen: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject private var station: RadioStation
    @State private var spin = false
    let showOnMap: (Spot) -> Void

    private var radio: [Release] { station.releases }
    private var index: Int { station.index }
    private var now: Release { station.now }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    ScreenTitle(title: "Rádió Nyócker")
                    Text("8.8 FM").font(.subheadline.weight(.bold)).foregroundStyle(theme.muted).fixedSize()
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 16) {
                        Vinyl(label: Color(css: now.color))
                            .frame(width: 92, height: 92)
                            .rotationEffect(.degrees(spin ? 360 : 0))
                            .animation(.linear(duration: 7).repeatForever(autoreverses: false), value: spin)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Pick \(index + 1) of \(radio.count)").font(.footnote.weight(.medium)).foregroundStyle(theme.accent)
                            Text(now.artist).font(.title3.weight(.bold)).foregroundStyle(theme.text)
                            Text(now.release).font(.subheadline).foregroundStyle(theme.muted)
                        }
                    }
                    Text(now.meta).font(.subheadline).foregroundStyle(theme.muted)
                    if let heard = now.heard, !heard.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("HEARD LIVE IN THE DISTRICT").font(.caption2.weight(.heavy)).tracking(0.8)
                                .foregroundStyle(theme.accent)
                            ForEach(heard, id: \.spot) { line in
                                Text(line.source.map { "\(line.note) (\($0))" } ?? line.note)
                                    .font(.footnote).foregroundStyle(theme.text)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            PlaceChips(spots: now.venues, open: showOnMap)
                        }
                    }
                    Button { station.play(index) } label: {
                        Label(station.active && station.index == index ? "Now playing" : "Play in Nyócker", systemImage: "play.fill")
                    }
                    .buttonStyle(PrimaryButton())
                    HStack(spacing: 10) {
                        Button("Previous") { step(-1) }.buttonStyle(OutlineButton())
                        Button("Next") { step(1) }.buttonStyle(OutlineButton())
                    }
                    Text("Official Bandcamp player · streams and purchases support the artist.")
                        .font(.footnote).foregroundStyle(theme.muted)
                }
                .padding(16)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))

                Text("Playlist").font(.headline).foregroundStyle(theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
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
                        }
                        .foregroundStyle(i == index ? Color.ink : theme.text)
                        .overlay(alignment: .trailing) {
                            if station.active && i == index {
                                Image(systemName: "waveform").font(.footnote.weight(.bold))
                                    .foregroundStyle(Color.ink).padding(.trailing, 14)
                                    .accessibilityLabel("Playing")
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(i == index ? theme.fill : theme.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .padding(16)
        }
        .background(theme.bg.ignoresSafeArea())
        .onAppear { spin = true }
    }

    private func step(_ by: Int) {
        station.show((index + by + radio.count) % radio.count)
    }
}

/// Stays mounted across tabs. Collapsing it hides the player without destroying playback.
struct RadioDock: View {
    @Environment(\.theme) private var theme
    @ObservedObject var station: RadioStation
    @State private var spin = false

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
                    Vinyl(label: Color(css: station.now.color))
                        .frame(width: 40, height: 40)
                        .rotationEffect(.degrees(spin ? 360 : 0))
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
        .onAppear { updateSpin() }
        .onChange(of: station.active) { _ in updateSpin() }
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

    /// The record turns while something is on, and stops where it is when the music stops.
    private func updateSpin() {
        if station.active {
            withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) { spin = true }
        } else {
            withAnimation(.easeOut(duration: 0.3)) { spin = false }
        }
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


/// Bandcamp's official iframe player. Audio stays on Bandcamp; Nyócker does not copy it.
struct BandcampEmbeddedPlayer: UIViewRepresentable {
    let release: Release
    /// A new take reloads the same release, which starts it from the top.
    var take = 0

    private var loadKey: String { "\(release.player)#\(take)" }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        // Keep Bandcamp cookies and storage in memory only, never on disk between sessions.
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 16/255, green: 14/255, blue: 38/255, alpha: 1)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.isScrollEnabled = true
        context.coordinator.loaded = loadKey
        webView.loadHTMLString(embedHTML, baseURL: URL(string: "https://bandcamp.com"))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loaded != loadKey else { return }
        context.coordinator.loaded = loadKey
        webView.loadHTMLString(embedHTML, baseURL: URL(string: "https://bandcamp.com"))
    }

    final class Coordinator {
        var loaded: String?
    }

    private var embedHTML: String {
        let validPlayer = release.player.range(
            of: #"^(track|album)=[0-9]+$"#,
            options: .regularExpression
        ) != nil

        guard validPlayer else {
            return """
            <!doctype html><html><body style="background:#100e26;color:white;font:16px -apple-system;padding:24px">
            This Bandcamp release has an invalid player identifier.
            </body></html>
            """
        }

        let src = "https://bandcamp.com/EmbeddedPlayer/\(release.player)/size=large/bgcol=100e26/linkcol=ffd23f/tracklist=true/transparent=true/"
        return """
        <!doctype html>
        <html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          html,body{margin:0;padding:0;background:#100e26}
          iframe{display:block;border:0;width:100%;height:520px;max-width:100%}
        </style></head>
        <body>
          <iframe title="\(escapeHTML(release.artist)) — \(escapeHTML(release.release))"
            src="\(src)" seamless
            allow="autoplay; encrypted-media; fullscreen; picture-in-picture"></iframe>
        </body></html>
        """
    }

    private func escapeHTML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
