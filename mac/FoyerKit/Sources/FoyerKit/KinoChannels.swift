import Foundation

/// Resolves a channel's public lists against Kino's searchable catalogue on demand.
/// Each source contributes a small ranked sample, so opening a channel never scans the service.
public struct KinoChannelResolver: Sendable {
    public var provider: KinoProvider
    public var fetcher: ListFetcher

    public init(provider: KinoProvider, fetcher: ListFetcher) {
        self.provider = provider
        self.fetcher = fetcher
    }

    public func resolve(_ channel: Channel) async -> (items: [MediaItem], contents: ChannelContents) {
        var sourceEntries: [[ListEntry]] = []
        var errors: [String] = []
        for source in channel.sources {
            do {
                switch source {
                case .list(let address):
                    guard let location = ListLocation(address) else { continue }
                    sourceEntries.append(Array(try await fetcher.entries(for: location).prefix(24)))
                case .file(_, let entries):
                    sourceEntries.append(Array(entries.prefix(24)))
                case .tmdb(let id):
                    if !fetcher.credentials.tmdbKey.isEmpty {
                        sourceEntries.append(Array(try await fetcher.tmdbProvider(id).prefix(24)))
                    }
                case .radarr(let id, _):
                    sourceEntries.append(Array(try await fetcher.radarrEntries(listID: id).prefix(24)))
                case .studio, .collection:
                    break
                }
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        // Plex can select a studio from local metadata. Kino's catalogue has no
        // studio filter, so these two built-in channels use public title lists.
        if sourceEntries.isEmpty,
           let address = [
            "a24": "https://mdblist.com/lists/shearmr/a24",
            "ghibli": "https://mdblist.com/lists/benfishbus/studio-ghibli"
           ][channel.id], let location = ListLocation(address) {
            do {
                sourceEntries.append(Array(try await fetcher.entries(for: location).prefix(24)))
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        // Interleave independent lists and avoid repeated searches for the same title.
        var pending: [ListEntry] = [], seen = Set<String>()
        for i in 0..<(sourceEntries.map(\.count).max() ?? 0) {
            for list in sourceEntries where i < list.count {
                let entry = list[i], key = entry.imdb ?? "\(entry.kind?.rawValue ?? ""):\(entry.title ?? ""):\(entry.year ?? 0)"
                if entry.title != nil, seen.insert(key).inserted { pending.append(entry) }
            }
        }
        pending = Array(pending.prefix(48))

        var matches: [(Int, MediaItem)] = []
        for start in stride(from: 0, to: pending.count, by: 4) {
            let end = min(start + 4, pending.count)
            await withTaskGroup(of: (Int, MediaItem?).self) { group in
                for n in start..<end {
                    let entry = pending[n]
                    group.addTask {
                        guard let title = entry.title else { return (n, nil) }
                        let results = (try? await provider.search(title))?.flatMap(\.items) ?? []
                        if let match = LibraryIndex(results).match([entry]).first { return (n, match) }
                        // A file made by hand may omit the year. Only accept an unambiguous title.
                        if entry.year == nil, entry.imdb == nil, entry.tmdb == nil, entry.tvdb == nil {
                            let candidates = results.filter {
                                (entry.kind == nil || $0.kind == entry.kind) &&
                                [ $0.title, $0.originalTitle ?? "" ].contains {
                                    LibraryIndex.normalise($0) == LibraryIndex.normalise(title)
                                }
                            }
                            if candidates.count == 1 { return (n, candidates[0]) }
                        }
                        return (n, nil)
                    }
                }
                for await (n, item) in group {
                    if let item { matches.append((n, item)) }
                }
            }
        }
        var used = Set<String>()
        let items = matches.sorted { $0.0 < $1.0 }.map(\.1).filter { used.insert($0.ratingKey).inserted }
        if items.isEmpty, sourceEntries.isEmpty, errors.isEmpty {
            errors.append("This channel needs a list or file source to match titles on Kino.watch.")
        }
        let ids = items.map(\.ratingKey)
        let contents = ChannelContents(ratingKeys: ids, ranked: ids, errors: errors)
        return (items, contents)
    }
}
