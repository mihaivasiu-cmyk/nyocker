import CoreLocation
import Foundation
import SwiftUI

struct Spot: Decodable, Identifiable, Hashable {
    let id: String
    let c: String
    let n: String
    let a: String
    let d: String
    let lat: Double
    let lon: Double
    let when: String?
    let src: String?
    let old: Bool?
    /// Asset name of the venue's own pin art, drawn instead of the category symbol.
    let icon: String?
    /// The venue's programme, opened inside the app.
    let events: String?
    /// Key of a page in `DiscoverPage.all`.
    let discover: String?

    var category: Category { Category(rawValue: c) ?? .local }
    var eventsLink: URL? { events.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil } }
    var discoverPage: DiscoverPage? { discover.flatMap { DiscoverPage.all[$0] } }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var tag: String { when.map { "LORE / \($0)" } ?? category.tag }

    /// Operating, closed, or historical. The Discover profile wins over the old map flag.
    var venueStatus: VenueStatus {
        if let raw = discoverPage?.profile?.status, let status = VenueStatus(rawValue: raw) {
            return status
        }
        if category == .lore { return .historical }
        if old == true { return .unconfirmed }
        return .open
    }

    var statusNote: String? { discoverPage?.profile?.statusNote }

    func metres(to other: Spot) -> Double {
        let lat1 = lat * .pi / 180
        let lat2 = other.lat * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (other.lon - lon) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 6_371_000 * 2 * atan2(sqrt(a), sqrt(1 - a))
    }

    func walkLabel(to other: Spot) -> String {
        let metres = metres(to: other)
        if metres < 1000 { return "\(Int(metres.rounded())) m" }
        return String(format: "%.1f km", metres / 1000)
    }

    /// Radio picks by artists who have played here, with the line that says when.
    var heardHere: [RadioPick] {
        Content.shared.radio.enumerated().compactMap { index, release in
            release.heard?.first { $0.spot == id }.map { RadioPick(index: index, release: release, note: $0.note) }
        }
    }

    /// Recurring events that happen here.
    var regulars: [QuestEvent] { Content.shared.events.filter { $0.spot == id } }

    static func find(_ id: String?) -> Spot? {
        guard let id else { return nil }
        return Content.shared.spots.first { $0.id == id }
    }

    var neighbours: [Spot] {
        Content.shared.spots
            .filter { $0.id != id }
            .sorted { metres(to: $0) < metres(to: $1) }
            .prefix(3)
            .map { $0 }
    }
}

/// How a place sits in the district today. Closed and historical spots keep their pages.
enum VenueStatus: String {
    case open
    case temporarilyClosed = "temporarily_closed"
    case closed
    case historical
    case unconfirmed

    var label: String {
        switch self {
        case .open: return "Open"
        case .temporarilyClosed: return "Temporarily closed"
        case .closed: return "Permanently closed"
        case .historical: return "Historical"
        case .unconfirmed: return "Status unconfirmed"
        }
    }
}

struct QuestEvent: Decodable, Identifiable {
    let id: String
    let title: String
    let place: String
    let spot: String
    let when: String
    let color: String
    let d: String
}

/// One of the 33 archive photos (pipeline/ARCHIVE.md). Its image is the asset "archive-<id>",
/// fetched at build time by pipeline/fetch_archive.py.
struct ArchivePhoto: Decodable, Identifiable {
    let id: String
    let when: String
    let place: String
    let story: String
    let credit: String
    let license: String
    let page: String
    let spot: String?

    var image: String { "archive-\(id)" }
    var creditLine: String { "\(credit) · \(license)" }
    var link: URL? { URL(string: page).flatMap { $0.scheme == "https" ? $0 : nil } }

    /// A different photo each day, the same for everyone.
    static var ofTheDay: ArchivePhoto? {
        let all = Content.shared.archive
        guard !all.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        return all[day % all.count]
    }

    /// The oldest and newest photo of a spot, for its then-and-now switch.
    static func thenAndNow(for spot: String) -> (then: ArchivePhoto, now: ArchivePhoto?)? {
        let photos = Content.shared.archive.filter { $0.spot == spot }
        guard let first = photos.first else { return nil }
        let last = photos.count > 1 ? photos.last : nil
        return (first, last)
    }
}

struct Release: Decodable, Identifiable {
    /// A district venue where the artist has played, and a sourced line about it.
    struct Heard: Decodable {
        let spot: String
        let note: String
        let source: String?
    }

    let artist: String
    let release: String
    let meta: String
    let color: String
    let url: String
    let player: String
    let heard: [Heard]?
    /// Who put the record out: a label name, or "Self-released".
    let label: String?
    let year: Int?
    /// Bandcamp's cover id. The picture is loaded from Bandcamp, never copied into the app.
    let art: String?
    let tracks: [Track]?

    struct Track: Decodable {
        let title: String
        let seconds: Int
    }

    var id: String { player }
    var labelName: String { label ?? "Self-released" }
    /// The description without the year it starts with, now that the year has its own place.
    var blurb: String { meta.replacingOccurrences(of: #"^\d{4}\.\s*"#, with: "", options: .regularExpression) }
    var minutes: Int { (tracks ?? []).reduce(0) { $0 + $1.seconds } / 60 }

    /// Bandcamp sizes: 9 is about 210 px for lists, 16 is 700 px for the album page.
    func cover(_ size: Int) -> URL? {
        guard let art, art.range(of: #"^a\d+$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://f4.bcbits.com/img/\(art)_\(size).jpg")
    }
    var venues: [Spot] { (heard ?? []).compactMap { Spot.find($0.spot) } }
    var link: URL { URL(string: url)! }
}

/// A radio release with its place in the playlist, for playing it from elsewhere in the app.
struct RadioPick: Identifiable {
    let index: Int
    let release: Release
    let note: String

    var id: String { release.id }
}

/// A present-day photo of a spot, freely licensed (Wikimedia Commons). The file is fetched at
/// build time by pipeline/fetch_archive.py from pipeline/photo_sources.json.
struct VenuePhoto: Decodable, Identifiable {
    let id: String
    let spot: String
    let caption: String
    let when: String
    let credit: String
    let license: String
    let page: String

    var image: String { "photo-\(id)" }
}

/// One picture in a venue's gallery: an archive photo or a present-day one.
struct GalleryPhoto: Identifiable {
    let id: String
    let image: String
    let caption: String
    let when: String
    let creditLine: String
    let link: URL?

    /// Archive photos first (oldest to newest), then present-day ones. Only pictures that are in the app.
    static func of(_ spot: String) -> [GalleryPhoto] {
        let old = Content.shared.archive.filter { $0.spot == spot }.map {
            GalleryPhoto(id: $0.image, image: $0.image, caption: $0.story, when: $0.when, creditLine: $0.creditLine, link: $0.link)
        }
        let new = Content.shared.photos.filter { $0.spot == spot }.map {
            GalleryPhoto(id: $0.image, image: $0.image, caption: $0.caption, when: $0.when,
                         creditLine: "\($0.credit) · \($0.license)",
                         link: URL(string: $0.page).flatMap { $0.scheme == "https" ? $0 : nil })
        }
        return (old + new).filter { UIImage(named: $0.image) != nil }
    }
}

struct Content: Decodable {
    let spots: [Spot]
    let events: [QuestEvent]
    let radio: [Release]
    let archive: [ArchivePhoto]
    let photos: [VenuePhoto]

    static let shared: Content = {
        let url = Bundle.main.url(forResource: "content", withExtension: "json")!
        return try! JSONDecoder().decode(Content.self, from: Data(contentsOf: url))
    }()
}

extension Color {
    init(css: String) {
        self.init(hex: UInt32(css.dropFirst(), radix: 16) ?? 0xFFFFFF)
    }
}

/// Things the viewer has marked, kept on this device only.
final class Progress: ObservableObject {
    @Published var found: Set<String> { didSet { save(found, "found") } }
    @Published var going: Set<String> { didSet { save(going, "going") } }

    init() {
        found = Set(UserDefaults.standard.stringArray(forKey: "found") ?? [])
        going = Set(UserDefaults.standard.stringArray(forKey: "going") ?? [])
    }

    private func save(_ value: Set<String>, _ key: String) {
        UserDefaults.standard.set(Array(value), forKey: key)
    }

    func toggle(_ id: String, in keyPath: ReferenceWritableKeyPath<Progress, Set<String>>) {
        if self[keyPath: keyPath].contains(id) {
            self[keyPath: keyPath].remove(id)
        } else {
            self[keyPath: keyPath].insert(id)
        }
    }
}
