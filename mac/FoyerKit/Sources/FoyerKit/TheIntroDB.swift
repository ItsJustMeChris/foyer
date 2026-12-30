import Foundation

/// TheIntroDB addresses episodes by the show's identifier and episode coordinates.
/// Only these public identifiers and the running time belong in a lookup.
struct IntroRequest: Hashable, Sendable {
    let identifier: String
    let value: String
    let season: Int?
    let episode: Int?
    let duration: Int?

    init?(item: MediaItem, series: MediaItem?, duration: Int?) {
        let ids: [ExternalID]
        switch item.kind {
        case .movie:
            ids = item.guids
            season = nil; episode = nil
        case .episode:
            guard let s = item.parentIndex, s >= 0, let e = item.index, e > 0 else { return nil }
            season = s; episode = e
            ids = item.seriesGuids ?? (series?.kind == .show ? series?.guids : nil) ?? []
        default: return nil
        }
        let order = item.kind == .episode ? ["tvdb", "imdb", "tmdb"] : ["imdb", "tmdb", "tvdb"]
        for source in order {
            for guid in ids where guid.id.hasPrefix(source + "://") {
                let id = String(guid.id.dropFirst(source.count + 3))
                let valid = source == "imdb" ? id.wholeMatch(of: /tt[0-9]{7,9}/) != nil : id.wholeMatch(of: /[1-9][0-9]{0,10}/) != nil
                guard valid else { continue }
                identifier = source + "_id"; value = id
                self.duration = duration.flatMap { (300_000...21_600_000).contains($0) ? $0 : nil }
                return
            }
        }
        return nil
    }

    var url: URL {
        URL(string: "https://api.theintrodb.org/v4/media")!.adding([
            (identifier, value), ("season", season.map(String.init)), ("episode", episode.map(String.init)),
            ("duration_ms", duration.map(String.init))
        ])
    }

    func markers(from data: Data) throws -> [Marker] {
        struct Response: Decodable {
            struct Interval: Decodable { let start_ms: Int?; let end_ms: Int? }
            let type: String
            let season, episode, tvdb_id: Int?
            let intro: [Interval]?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.type == (episode == nil ? "movie" : "tv"),
              response.season == season, response.episode == episode,
              identifier != "tvdb_id" || response.tvdb_id == Int(value) else { return [] }
        return (response.intro ?? []).compactMap { range -> Marker? in
            let start = range.start_ms ?? 0
            guard let end = range.end_ms, start >= 0, end > start, end <= 21_600_000,
                  end - start <= 300_000, duration.map({ end <= $0 }) ?? true else { return nil }
            return Marker(type: "intro", start: start, end: end)
        }.sorted { $0.start < $1.start }
    }
}

public actor TheIntroDB {
    public static let shared = TheIntroDB()
    private let session: URLSession
    private var cache: [IntroRequest: (expires: Date, markers: [Marker])] = [:]

    init(session: URLSession = URLSession(configuration: .ephemeral)) { self.session = session }

    public func intros(for item: MediaItem, duration: Int?, indexedShow: MediaItem?, provider: any MediaProvider) async -> [Marker] {
        guard !item.hasIntro, item.kind == .episode || item.kind == .movie else { return [] }
        var lookup = IntroRequest(item: item, series: indexedShow, duration: duration)
        // The user may press play before Plex's local library index is ready.
        if lookup == nil, item.kind == .episode, item.parentIndex != nil, item.index != nil,
           let key = item.grandparentRatingKey, provider.personal != nil,
           let show = try? await provider.item(key) {
            lookup = IntroRequest(item: item, series: show, duration: duration)
        }
        guard let lookup, !Task.isCancelled else { return [] }
        if let cached = cache[lookup], cached.expires > .now { return cached.markers }

        var request = URLRequest(url: lookup.url, timeoutInterval: 6)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode, [200, 404].contains(status) else { return [] }
            let markers = status == 404 ? [] : try lookup.markers(from: data)
            if cache.count >= 128, let oldest = cache.min(by: { $0.value.expires < $1.value.expires }) { cache[oldest.key] = nil }
            cache[lookup] = (.now.addingTimeInterval(markers.isEmpty ? 600 : 21_600), markers)
            return markers
        } catch { return [] } // An unavailable timing service must never interrupt a film.
    }
}

public extension MediaItem {
    var hasIntro: Bool { markers.contains { $0.kind == .intro && $0.start >= 0 && $0.end > $0.start } }

    func activeMarker(at ms: Int, duration: Int, supplementalIntros: [Marker]) -> Marker? {
        if let own = markers.first(where: {
            $0.kind != nil && $0.start >= 0 && $0.start <= ms && $0.end > ms &&
            ($0.kind == .intro ? $0.end <= duration : $0.end - ms > 1000)
        }) { return own }
        return supplementalIntros.first { $0.start <= ms && ms < $0.end && $0.end <= duration }
    }
}
