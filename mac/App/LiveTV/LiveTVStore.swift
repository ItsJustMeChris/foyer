import FoyerKit
import SwiftUI

@Observable
final class LiveTVStore {
    enum Tab: String, CaseIterable { case now = "On now", guide = "Guide", favourites = "Favourites" }

    let player = LivePlayer()
    private(set) var source: LiveSource?
    private(set) var catalogue: LiveCatalogue?
    private(set) var matches = [Int]()
    private(set) var favourites = Set<String>()
    private(set) var pinnedGroups = Set<String>()
    private(set) var directory = LiveDirectory()
    private(set) var sectionByID: [String: LiveSection] = [:]
    private(set) var preferred: [Int: Int] = [:]
    var separateFeeds = false
    var rowIndices: [Int] { separateFeeds ? matches : directory.rows }
    var focused: Int? { selection ?? rowIndices.first.map(activeFeed) }

    func activeFeed(_ leader: Int) -> Int {
        guard !separateFeeds, let chosen = preferred[leader], directory.feeds[leader]?.contains(chosen) == true else { return leader }
        return chosen
    }

    func selectFeed(_ index: Int, leader: Int) {
        preferred[leader] = index
        selection = index
    }

    func pinGroup(_ group: String) {
        guard let source else { return }
        if !pinnedGroups.insert(group).inserted { pinnedGroups.remove(group) }
        if remembered { UserDefaults.standard.set(Array(pinnedGroups), forKey: pinKey(source.id)) }
    }

    private func pinKey(_ id: UUID) -> String { "live.pinned.\(id.uuidString)" }
    private(set) var revision = UUID()
    private(set) var loading = false
    private(set) var error: String?
    private(set) var remembered = false
    var tab: Tab = .now { didSet { filter() } }
    var group: String? { didSet { filter() } }
    var query = "" { didSet { filter(delay: true) } }
    var selection: Int?
    private var restored = false
    @ObservationIgnored private var filtering: Task<Void, Never>?
    @ObservationIgnored private var connecting: Task<Void, Never>?
    private let key = "live.source.\(Bundle.main.bundleIdentifier ?? "foyer")"

    private func favouriteKey(_ id: UUID) -> String { "live.favourites.\(id.uuidString)" }

    func restore() {
        guard !restored else { return }
        restored = true
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--live-demo") {
            var demo = LiveSource()
            demo.name = "Demo TV"
            let port = ProcessInfo.processInfo.environment["FOYER_TV_PORT"].flatMap(UInt16.init) ?? 32500
            demo.address = "http://127.0.0.1:\(port)"
            demo.username = "demo"
            demo.password = "demo"
            source = demo
            refresh()
            return
        }
        #endif
        guard let saved = Keychain.read(key), let decoded = try? JSONDecoder().decode(LiveSource.self, from: Data(saved.utf8)) else { return }
        remembered = true
        source = decoded
        refresh()
    }

    func refresh() {
        guard let source else { return }
        connecting?.cancel()
        loading = true
        error = nil
        connecting = Task {
            do {
                let fresh = try await LiveCatalogue.load(source)
                try Task.checkCancellation()
                install(fresh)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription; loading = false }
            }
        }
    }

    func save(_ fresh: LiveCatalogue, remember: Bool) {
        connecting?.cancel()
        let encoded = try? JSONEncoder().encode(fresh.source)
        let text = remember ? encoded.map { String(decoding: $0, as: UTF8.self) } : nil
        Keychain.write(key, text)
        let saved = Keychain.read(key)
        remembered = remember && saved != nil && saved == text
        install(fresh)
        if saved != text { error = "Keychain couldn't update this source. The new connection is available only for this session." }
    }

    private func install(_ fresh: LiveCatalogue) {
        if let previous = source, previous != fresh.source {
            player.stop()
            query = ""
            group = nil
            tab = .now
            if previous.id != fresh.source.id {
                UserDefaults.standard.removeObject(forKey: favouriteKey(previous.id))
                UserDefaults.standard.removeObject(forKey: pinKey(previous.id))
            }
        }
        let sameAccount = source?.id == fresh.source.id && catalogue != nil
        source = fresh.source
        catalogue = fresh
        sectionByID = Dictionary(uniqueKeysWithValues: fresh.sections.map { ($0.id, $0) })
        if !sameAccount { pinnedGroups = Set(UserDefaults.standard.stringArray(forKey: pinKey(fresh.source.id)) ?? []) }
        pinnedGroups.formIntersection(fresh.groups)
        if remembered { UserDefaults.standard.set(Array(pinnedGroups), forKey: pinKey(fresh.source.id)) }
        else { UserDefaults.standard.removeObject(forKey: pinKey(fresh.source.id)) }
        preferred = [:]
        directory = LiveDirectory()
        let key = favouriteKey(fresh.source.id)
        if !sameAccount { favourites = Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        if remembered { UserDefaults.standard.set(Array(favourites), forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
        loading = false
        error = nil
        if let group, !fresh.groups.contains(group) { self.group = nil }
        selection = nil
        revision = UUID()
        matches = []
        filter()
    }

    func disconnect() {
        connecting?.cancel()
        filtering?.cancel()
        player.stop()
        if let source {
            UserDefaults.standard.removeObject(forKey: favouriteKey(source.id))
            UserDefaults.standard.removeObject(forKey: pinKey(source.id))
        }
        pinnedGroups = []
        sectionByID = [:]
        directory = LiveDirectory()
        preferred = [:]
        Keychain.write(key, nil)
        loading = false
        source = nil
        catalogue = nil
        matches = []
        favourites = []
        query = ""
        group = nil
        tab = .now
        selection = nil
        remembered = false
        error = Keychain.read(key) == nil ? nil : "Couldn't remove the stored source from Keychain."
    }

    func toggle(_ station: LiveStation) {
        guard let source else { return }
        if !favourites.insert(station.id).inserted { favourites.remove(station.id) }
        if remembered { UserDefaults.standard.set(Array(favourites), forKey: favouriteKey(source.id)) }
        if tab == .favourites { filter() }
    }

    private func filter(delay: Bool = false) {
        filtering?.cancel()
        guard let catalogue else { return }
        filtering = Task {
            do {
                if delay { try await Task.sleep(for: .milliseconds(150)) }
                let indices = try await catalogue.matching(query, group: group, favourites: tab == .favourites ? favourites : nil)
                let rows = try await catalogue.directory(indices)
                try Task.checkCancellation()
                directory = rows
                matches = indices
                if let selection, !indices.contains(selection) { self.selection = nil }
            } catch {}
        }
    }

    func play(_ station: LiveStation) {
        guard let source else { return }
        if PlayerModel.shared.isActive { PlayerModel.shared.setPaused(true) }
        player.play(station, source: source)
    }
}

/// Only small, decoded thumbnails are cached. Station art URLs can contain
/// provider credentials, so this intentionally bypasses ImageStore's disk cache.
private actor TVImages {
    static let shared = TVImages()
    private let images = NSCache<NSURL, CGImage>()
    init() { images.totalCostLimit = 32 << 20 }

    func get(_ url: URL) async -> CGImage? {
        if let hit = images.object(forKey: url as NSURL) { return hit }
        guard let data = try? await LiveNetwork.read(url, maxMB: 5), !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 960,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        images.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        return image
    }
}

struct TVArt: View {
    let url: URL?
    var fill = false
    var placeholder: String?
    @State private var image: CGImage?
    var body: some View {
        Color.clear.overlay {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else if let placeholder {
                Text(placeholder).font(.billing(26, .bold)).multilineTextAlignment(.center).lineLimit(2)
            }
        }.clipped().task(id: url) {
            image = nil
            guard let url else { return }
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            let next = await TVImages.shared.get(url)
            if !Task.isCancelled { image = next }
        }
    }
}

/// State is local to the visible row. A programme update does not invalidate
/// the station catalogue, the rest of the grid or the search index.
struct TVListing<Content: View>: View {
    let station: LiveStation
    let guide: LiveGuide
    @ViewBuilder var content: ([LiveProgramme], Date) -> Content
    @State private var listings: [LiveProgramme] = []
    @State private var now = Date()
    var body: some View {
        content(listings, now)
            .task(id: station.id) {
                listings = []
                do {
                    try await Task.sleep(for: .milliseconds(190))
                    while !Task.isCancelled {
                        let rows = try await guide.programmes(for: station)
                        try Task.checkCancellation()
                        now = .now
                        listings = rows.filter { $0.end > now }
                        try await Task.sleep(for: .seconds(30))
                    }
                } catch {}
            }
    }
}
