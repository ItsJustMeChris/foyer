import FoyerKit
import SwiftUI

/// Film, series, season, collection or playlist.
struct ItemView: View {
    @Environment(AppModel.self) private var app
    let initial: MediaItem
    @State private var full: MediaItem?
    @State private var children: [MediaItem] = []
    @State private var season: MediaItem?
    @State private var episodes: [MediaItem] = []
    @State private var related: [Hub] = []
    @State private var copies: [Copy] = []
    /// Set when the viewer picks something other than the preferred copy.
    @State private var chosenCopy: String?
    @State private var chosenSeries: String?

    init(item: MediaItem) { initial = item }
    private var item: MediaItem { full ?? initial }
    private var copy: Copy? { copies.first { $0.id == chosenCopy } ?? copies.first }
    /// The same series in other libraries, which may hold different episodes.
    private var otherSeries: [MediaItem] { item.kind == .show && app.mergesCopies ? app.index.copies(of: item) : [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                header
                if item.kind == .show, !children.isEmpty { seasons }
                if item.kind == .season { episodeList(children) }
                if item.kind == .collection || item.kind == .playlist { members }
                if !item.roles.isEmpty { cast }
                if let extras = item.extras?.items, !extras.isEmpty { Shelf(title: "Trailers and extras") { ForEach(extras) { StillCard(item: $0, width: 230) } } }
                ForEach(related) { PosterShelf(title: $0.title, items: $0.items) }
                if !copies.isEmpty { FileDetails(copies: copies) }
            }
            .padding(.bottom, 44)
        }
        .ignoresSafeArea(edges: .top)
        .ambient(item.colors, strength: 0.7)
        .navigationTitle(item.displayTitle)
        .task { await load() }
        // Progress changes while the player is open; catch up when it closes.
        .onChange(of: PlayerModel.shared.isActive) { _, active in if !active { Task { try? await Task.sleep(for: .milliseconds(400)); await load() } } }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            PageArt(path: item.backdrop, height: 500)
            HStack(alignment: .bottom, spacing: 28) {
                Artwork(path: item.poster, width: 190, height: 285).frame(width: 190, height: 285).clipShape(.rect(cornerRadius: 10)).shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                VStack(alignment: .leading, spacing: 13) {
                    TitleArt(item: item)
                    if item.kind == .episode || item.kind == .season { Text(item.kind == .episode ? item.title : "\(item.parentTitle ?? "") – \(item.title)").font(.system(size: 18, weight: .semibold)) }
                    BillingLine(item: item, quality: copy?.quality)
                    if let tagline = item.tagline, !tagline.isEmpty { Text(tagline).font(.system(size: 14).italic()).foregroundStyle(.white.opacity(0.7)) }
                    if let summary = item.summary, !summary.isEmpty { Text(summary).font(.system(size: 14)).lineSpacing(3).foregroundStyle(.white.opacity(0.85)).frame(maxWidth: 620, alignment: .leading).textSelection(.enabled) }
                    credits
                    actions.padding(.top, 4)
                }
            }
            .foregroundStyle(.white).padding(.horizontal, 32)
        }
    }

    @ViewBuilder private var credits: some View {
        let lines = [("Directed by", item.directors), ("Written by", item.writers)].filter { !$0.1.isEmpty }
        if !lines.isEmpty || !item.genres.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(lines, id: \.0) { label, people in
                    HStack(spacing: 5) {
                        Text(label).foregroundStyle(.white.opacity(0.55))
                        ForEach(people.prefix(3)) { person in NavigationLink(value: Destination.person(person)) { Text(person.tag) }.buttonStyle(.plain) }
                    }
                }
                if !item.genres.isEmpty { Text(item.genres.prefix(4).map(\.tag).joined(separator: ", ")).foregroundStyle(.white.opacity(0.55)) }
            }
            .font(.system(size: 12.5))
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if item.kind == .playlist || item.kind == .collection {
                if children.contains(where: \.isPlayable) {
                    Button { playAll(shuffled: false) } label: { Label("Play all", systemImage: "play.fill") }.buttonStyle(.primaryAction)
                    Button { playAll(shuffled: true) } label: { Image(systemName: "shuffle") }.buttonStyle(.quietCircle).help("Shuffle")
                }
            } else {
                PlayButton(item: item, copy: copy)
                if item.kind == .episode || item.kind == .season, let show = item.grandparentRatingKey ?? item.parentRatingKey {
                    NavigationLink(value: Destination.item(MediaItem(ratingKey: show, kind: .show, title: item.grandparentTitle ?? item.parentTitle ?? ""))) { Text("All episodes") }.buttonStyle(.quiet)
                }
                if item.progress != nil, let server = app.server {
                    Button { PlayerModel.shared.play(item, on: server, app: app, fromStart: true, copy: copy) } label: { Image(systemName: "arrow.counterclockwise") }.buttonStyle(.quietCircle).help("Play from the beginning")
                }
                if copies.count > 1, let copy { versions(copy) }
                if otherSeries.count > 1 { libraries }
                if app.personal != nil {
                    Button { Task { await app.setWatched(!item.isWatched, item); await load() } } label: { Image(systemName: item.isWatched ? "checkmark.circle.fill" : "checkmark.circle") }
                        .buttonStyle(.quietCircle).help(item.isWatched ? "Mark as unwatched" : "Mark as watched").accessibilityLabel(item.isWatched ? "Mark as unwatched" : "Mark as watched")
                }
                if app.canUseWatchlist, item.kind == .movie || item.kind == .show {
                    Button { Task { await app.toggleWatchlist(item) } } label: { Image(systemName: app.isWatchlisted(item) ? "bookmark.fill" : "bookmark") }
                        .buttonStyle(.quietCircle).help(app.isWatchlisted(item) ? "Remove from watchlist" : "Add to watchlist").accessibilityLabel("Watchlist")
                }
            }
        }
    }

    private func versions(_ copy: Copy) -> some View {
        Menu {
            ForEach(copies) { option in
                Toggle(isOn: Binding(get: { option.id == copy.id }, set: { _ in chosenCopy = option.id })) { Text(option.name); Text(option.detail) }
            }
        } label: { MenuLabel(copy.name) }
        .menuStyle(.button).buttonStyle(.quiet).fixedSize().help("Choose which copy to play")
    }

    private var libraries: some View {
        Menu {
            ForEach(otherSeries) { option in
                Toggle(isOn: Binding(get: { option.ratingKey == item.ratingKey }, set: { _ in chosenSeries = option.ratingKey; season = nil; Task { await load() } })) {
                    Text(app.libraryName(option) ?? "Library"); Text("\(option.leafCount ?? 0) episodes")
                }
            }
        } label: { MenuLabel(app.libraryName(item) ?? "Library") }
        .menuStyle(.button).buttonStyle(.quiet).fixedSize().help("This series is in several libraries")
    }

    private func playAll(shuffled: Bool) {
        guard let server = app.server else { return }
        var queue = children.filter(\.isPlayable)
        if shuffled { queue.shuffle() }
        guard let first = queue.first else { return }
        PlayerModel.shared.play(first, on: server, app: app, queue: Array(queue.dropFirst()), fromStart: shuffled)
    }

    private var seasons: some View {
        VStack(alignment: .leading, spacing: 14) {
            if children.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(children) { option in
                            Button { season = option } label: {
                                Text(option.title).font(.system(size: 13, weight: .medium)).foregroundStyle(option.id == season?.id ? .black : .white)
                                    .padding(.horizontal, 14).frame(height: 30).background(option.id == season?.id ? AnyShapeStyle(Color.ivory) : AnyShapeStyle(.white.opacity(0.1)), in: .capsule).contentShape(.capsule)
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(option.id == season?.id ? .isSelected : [])
                        }
                    }
                }
                .contentMargins(.horizontal, 32, for: .scrollContent).scrollIndicators(.never)
            }
            episodeList(episodes)
        }
        .task(id: season?.ratingKey) {
            guard let season, let server = app.server else { return }
            if let loaded = try? await server.children(season.ratingKey), !Task.isCancelled { episodes = loaded }
        }
    }

    private func episodeList(_ episodes: [MediaItem]) -> some View {
        LazyVStack(spacing: 2) { ForEach(episodes) { EpisodeRow(episode: $0) } }.padding(.horizontal, 20)
    }

    @ViewBuilder private var members: some View {
        if children.contains(where: { $0.kind == .episode }) { episodeList(children) } else { PosterGrid(items: children).padding(.horizontal, 32) }
    }

    private var cast: some View {
        Shelf(title: "Cast") {
            ForEach(item.roles.prefix(24)) { person in
                NavigationLink(value: Destination.person(person)) {
                    VStack(spacing: 6) {
                        ZStack {
                            Text(person.tag.split(separator: " ").compactMap(\.first).prefix(2).map(String.init).joined()).font(.billing(28, .semibold)).foregroundStyle(.white.opacity(0.5))
                            if let thumb = person.thumb { Artwork(path: thumb, width: 92, height: 92) }
                        }
                        .frame(width: 92, height: 92).background(.white.opacity(0.08)).clipShape(.circle)
                        Text(person.tag).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                        Text(person.role ?? "").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                    }
                    .lineLimit(1).frame(width: 112)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func load() async {
        guard let server = app.server else { return }
        do {
            switch initial.kind {
            case .collection: children = app.tidy(try await server.personal?.collectionItems(initial.ratingKey) ?? [])
            case .playlist: children = try await server.personal?.playlistItems(initial.ratingKey) ?? []
            default:
                let item = try await server.item(chosenSeries ?? initial.ratingKey)
                full = item
                if item.isPlayable { copies = try await app.copies(of: item) }
                if item.kind == .show || item.kind == .season {
                    children = try await server.children(item.ratingKey)
                    if item.kind == .show {
                        let current = item.onDeck?.items.first?.parentRatingKey
                        let keep = season.flatMap { s in children.first { $0.id == s.id } }
                        season = keep ?? children.first { $0.ratingKey == current } ?? children.first { ($0.index ?? 0) > 0 } ?? children.first
                        if let season { episodes = try await server.children(season.ratingKey) }
                    }
                }
                if related.isEmpty { related = app.tidy((try? await server.related(item.ratingKey)) ?? []) }
            }
        } catch { app.report(error) }
    }
}

private struct EpisodeRow: View {
    @Environment(AppModel.self) private var app
    let episode: MediaItem
    @State private var hovering = false

    var body: some View {
        Button { if let server = app.server { PlayerModel.shared.play(episode, on: server, app: app) } } label: {
            HStack(alignment: .top, spacing: 16) {
                Artwork(path: episode.still, width: 192, height: 108).frame(width: 192, height: 108)
                    .overlay { if hovering { ZStack { Color.black.opacity(0.35); Image(systemName: "play.fill").font(.system(size: 22)) } } }
                    .overlay(alignment: .bottom) { if let p = episode.progress { ProgressLine(value: p).padding(8) } }
                    .clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(episode.index.map(String.init) ?? "").font(.billing(20, .bold)).foregroundStyle(.white.opacity(0.5))
                        Text(episode.title).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                        if episode.isWatched { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.5)).help("Watched") }
                        Spacer()
                        Text(episode.remainingLabel ?? episode.runtimeLabel ?? "").font(.billing(14)).foregroundStyle(.white.opacity(0.55))
                    }
                    Text(episode.summary ?? "").font(.system(size: 13)).lineSpacing(2).foregroundStyle(.white.opacity(0.65)).lineLimit(3).multilineTextAlignment(.leading)
                }
                .padding(.top, 4)
            }
            .foregroundStyle(.white).padding(12)
            .background(hovering ? .white.opacity(0.07) : .clear, in: .rect(cornerRadius: 14)).contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .contextMenu { ItemActions(item: episode) }
        .accessibilityLabel("Play episode \(episode.index ?? 0), \(episode.title)")
    }
}

private struct MenuLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 7) { Text(text); Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).opacity(0.6) }
    }
}

private struct FileDetails: View {
    let copies: [Copy]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(copies.count > 1 ? "Files" : "File").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
            ForEach(copies) { copy in
                let version = copy.media
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 4) {
                    if copies.count > 1, let library = copy.library { row("Library", [library, copy.item.editionTitle].compactMap { $0 }.joined(separator: " · ")) }
                    row("Video", version.summary)
                    row("Size", [version.parts.first?.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }, version.bitrate.map { String(format: "%.1f Mbps", Double($0) / 1000) }, version.container?.uppercased()].compactMap { $0 }.joined(separator: " · "))
                    if let part = version.parts.first {
                        row("Audio", part.streams(.audio).map(\.label).joined(separator: ", "))
                        if !part.streams(.subtitle).isEmpty { row("Subtitles", part.streams(.subtitle).map(\.label).joined(separator: ", ")) }
                        if let file = part.file { row("Path", file) }
                    }
                }
                .font(.system(size: 12.5))
            }
        }
        .padding(.horizontal, 32).textSelection(.enabled)
    }

    private func row(_ name: String, _ value: String) -> some View {
        GridRow { Text(name).foregroundStyle(.white.opacity(0.5)); Text(value).foregroundStyle(.white.opacity(0.85)) }
    }
}
