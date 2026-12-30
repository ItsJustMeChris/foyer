import FoyerKit
import SwiftUI

struct TitleDetail: View {
    let item: MediaItem
    @Environment(AppModel.self) private var app
    @Environment(PhoneRouter.self) private var router
    @State private var detail: MediaItem?
    @State private var versions: [Copy] = []
    @State private var selectedCopy: String?
    @State private var seriesKey: String?
    @State private var seasons: [MediaItem] = []
    @State private var seasonKey: String?
    @State private var episodes: [MediaItem] = []
    @State private var related: [Hub] = []
    @State private var selectingCopy = false
    @State private var playlistItem: MediaItem?
    @State private var failure: String?
    @State private var episodeError: String?
    @State private var expanded = false
    @State private var revision = 0
    @State private var loadingEpisodes = false

    private var title: MediaItem { detail ?? item }
    private var copy: Copy? { versions.first { $0.id == selectedCopy } ?? versions.first }
    private var target: MediaItem {
        if title.kind == .show {
            if let onDeck = title.onDeck?.items.first, onDeck.parentRatingKey == seasonKey { return onDeck }
            return episodes.first(where: { !$0.isWatched }) ?? episodes.first ?? title
        }
        return title
    }
    private var seasonsTitle: String { seasons.first { $0.ratingKey == seasonKey }?.title ?? "Episodes" }
    private var seriesCopies: [MediaItem] { app.index.copies(of: item) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                feature
                if let failure { retry(failure) { revision += 1 } }
                if title.kind == .show { episodeList }
                if let extras = title.extras?.items.filter(\.isPlayable), !extras.isEmpty {
                    StillRow(title: "Extras", items: extras)
                }
                if !title.roles.isEmpty { cast }
                ForEach(related.filter { !$0.items.isEmpty }) { group in
                    PosterRow(title: group.title, items: group.items)
                }
                details
            }.padding(.bottom, 30)
        }
        .background(Color.house.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .foregroundStyle(Color.ivory)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if target.progress != nil {
                        Button("Play from beginning", systemImage: "arrow.counterclockwise") {
                            router.play(target, copy: copy, restart: true)
                        }
                    }
                    if app.personal != nil {
                        Button(title.isWatched ? "Mark as unwatched" : "Mark as watched", systemImage: "checkmark.circle") {
                            mark(title)
                        }
                        if title.isPlayable {
                            Button("Add to playlist", systemImage: "text.badge.plus") { playlistItem = title }
                        }
                    }
                    if versions.count > 1 {
                        Button("Choose version", systemImage: "square.stack") { selectingCopy = true }
                    }
                    Button("Refresh", systemImage: "arrow.clockwise") { revision += 1 }
                } label: {
                    Image(systemName: "ellipsis")
                }.accessibilityLabel("Title actions")
            }
        }
        .sheet(isPresented: $selectingCopy) {
            NavigationStack {
                List(versions) { option in
                    Button { selectedCopy = option.id; selectingCopy = false } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(option.name.isEmpty ? "Version \(option.version + 1)" : option.name).font(.headline)
                                if !option.detail.isEmpty { Text(option.detail).font(.subheadline).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if copy?.id == option.id { Image(systemName: "checkmark.circle.fill") }
                        }.foregroundStyle(Color.ivory).contentShape(.rect)
                    }
                }
                .navigationTitle("Choose version")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { selectingCopy = false } }
                }
            }.presentationDetents([.medium, .large])
        }
        .sheet(item: $playlistItem) { PlaylistPicker(item: $0) }
        .task(id: "\(seriesKey ?? item.ratingKey)-\(revision)") { await load() }
        .onChange(of: router.playing?.id) { old, new in
            if old != nil && new == nil { revision += 1 }
        }
    }

    private var feature: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .bottomLeading) {
                Color.house.containerRelativeFrame(.vertical) { size, _ in min(490, max(270, size * 0.48)) }
                    .overlay {
                        PhoneArtwork(path: title.backdrop, width: 1400, height: 980)
                    }.clipped()
                    .overlay {
                        LinearGradient(stops: [.init(color: .black.opacity(0.42), location: 0),
                                               .init(color: .clear, location: 0.35),
                                               .init(color: .house.opacity(0.38), location: 0.63),
                                               .init(color: .house, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                VStack(alignment: .leading, spacing: 9) {
                    Text(title.displayTitle.uppercased()).font(.billing(58))
                        .lineLimit(3).minimumScaleFactor(0.55)
                        .shadow(radius: 10)
                    if title.kind == .episode { Text(title.displaySubtitle).font(.headline) }
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            if let year = title.year { Text(String(year)) }
                            if let rating = title.contentRating {
                                Text(rating).padding(.horizontal, 5).padding(.vertical, 1)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.4)))
                            }
                            if title.kind == .show, !seasons.isEmpty { Text("\(seasons.count) \(seasons.count == 1 ? "season" : "seasons")") }
                            else if let runtime = title.runtimeLabel { Text(runtime) }
                            if let firstGenre = title.genres.first { Text(firstGenre.tag) }
                            if let quality = copy?.quality.label { Text(quality).bold() }
                        }.font(.subheadline).foregroundStyle(.white.opacity(0.82))
                    }.scrollIndicators(.hidden)
                }.padding(.horizontal, 20)
            }
            VStack(alignment: .leading, spacing: 14) {
                if let progress = target.progress {
                    HStack(spacing: 12) {
                        ProgressView(value: progress).tint(.ivory)
                        Text(target.remainingLabel ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 10) {
                    Button { router.play(target, copy: copy) } label: {
                        Label(playText, systemImage: "play.fill")
                            .font(.headline).lineLimit(1).minimumScaleFactor(0.76)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(Color.house).background(Color.ivory, in: .capsule)
                    }.buttonStyle(.plain)
                    if app.canUseWatchlist && (title.kind == .movie || title.kind == .show) {
                        Button { Task { await app.toggleWatchlist(title) } } label: {
                            Image(systemName: app.isWatchlisted(title) ? "bookmark.fill" : "bookmark")
                                .frame(width: 48, height: 48)
                        }.glassEffect().accessibilityLabel(app.isWatchlisted(title) ? "Remove from watchlist" : "Add to watchlist")
                    }
                    if let key = title.grandparentRatingKey, title.kind == .episode {
                        NavigationLink {
                            TitleDetail(item: MediaItem(ratingKey: key, kind: .show, title: title.displayTitle))
                        } label: {
                            Image(systemName: "list.bullet").frame(width: 48, height: 48)
                        }.glassEffect().accessibilityLabel("All episodes")
                    }
                }
                if versions.count > 1, let copy {
                    Button { selectingCopy = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.stack")
                            Text(copy.name.isEmpty ? "Choose version" : copy.name).lineLimit(1)
                            Spacer()
                            Text("\(versions.count) versions").foregroundStyle(.secondary)
                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                        }.font(.subheadline).frame(minHeight: 38).contentShape(.rect)
                    }.buttonStyle(.plain)
                }
                if let summary = title.summary, !summary.isEmpty {
                    Button { withAnimation { expanded.toggle() } } label: {
                        Text(summary).lineLimit(expanded ? nil : 4).multilineTextAlignment(.leading)
                            .lineSpacing(3).foregroundStyle(.white.opacity(0.84)).font(.subheadline)
                    }.buttonStyle(.plain).accessibilityHint(expanded ? "Collapse summary" : "Expand summary")
                }
                if title.kind == .show && seriesCopies.count > 1 {
                    Menu {
                        ForEach(seriesCopies) { series in
                            Button {
                                seasonKey = nil; episodes = []; detail = nil; seriesKey = series.ratingKey
                            } label: {
                                Text(app.libraryName(series) ?? "Library")
                                if let count = series.leafCount { Text("\(count) episodes") }
                                if series.ratingKey == title.ratingKey { Image(systemName: "checkmark") }
                            }
                        }
                    } label: {
                        Label(app.libraryName(title) ?? "Choose library", systemImage: "rectangle.stack")
                            .font(.subheadline).frame(minHeight: 40)
                    }
                }
            }.padding(.horizontal, 20)
        }
    }

    private var playText: String {
        let verb = target.progress == nil ? "Play" : "Resume"
        guard let code = target.episodeCode, title.kind == .show else { return verb }
        return "\(verb) \(code)"
    }

    @ViewBuilder private var episodeList: some View {
        HStack {
            Menu {
                ForEach(seasons) { season in
                    Button {
                        episodes = []
                        seasonKey = season.ratingKey
                    } label: {
                        Text(season.title)
                        if seasonKey == season.ratingKey { Image(systemName: "checkmark") }
                    }
                }
            } label: {
                HStack { Text(seasonsTitle).font(.title2.bold()); if seasons.count > 1 { Image(systemName: "chevron.down") } }
            }.disabled(seasons.count < 2)
            Spacer()
            if !episodes.isEmpty { Text("\(episodes.count) \(episodes.count == 1 ? "episode" : "episodes")").font(.subheadline).foregroundStyle(.secondary) }
        }.padding(.horizontal, 20)
            .task(id: "\(seasonKey ?? "")-\(revision)") { await loadEpisodes() }
        if loadingEpisodes {
            ProgressView().frame(maxWidth: .infinity)
        } else if let episodeError {
            retry(episodeError) { Task { await loadEpisodes() } }
        } else if episodes.isEmpty && !seasons.isEmpty {
            Text("No episodes in this season.").foregroundStyle(.secondary).padding(.horizontal, 20)
        }
        ForEach(episodes) { episode in
            Button { router.play(episode) } label: {
                HStack(spacing: 14) {
                    Color.house.frame(width: 126, height: 75)
                        .overlay { PhoneArtwork(path: episode.still, width: 440, height: 248) }.clipped()
                        .overlay(alignment: .bottom) {
                            if let progress = episode.progress { ProgressView(value: progress).tint(.ivory).padding(6) }
                        }.clipShape(.rect(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.index.map { "\($0). \(episode.title)" } ?? episode.title)
                            .font(.headline).lineLimit(2)
                        if let runtime = episode.remainingLabel ?? episode.runtimeLabel {
                            Text(runtime).font(.caption).foregroundStyle(.secondary)
                        }
                        if episode.isWatched { Label("Watched", systemImage: "checkmark").font(.caption2).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill").font(.caption)
                }.contentShape(.rect).multilineTextAlignment(.leading)
            }.buttonStyle(.plain).padding(.horizontal, 20)
                .contextMenu {
                    NavigationLink { TitleDetail(item: episode) } label: { Label("Episode details", systemImage: "info.circle") }
                    if episode.progress != nil {
                        Button("Start over", systemImage: "arrow.counterclockwise") { router.play(episode, restart: true) }
                    }
                    if app.personal != nil {
                        Button(episode.isWatched ? "Mark as unwatched" : "Mark as watched", systemImage: "checkmark.circle") { mark(episode) }
                        Button("Add to playlist", systemImage: "text.badge.plus") { playlistItem = episode }
                    }
                }
        }
    }

    private var cast: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cast").font(.title2.bold()).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(title.roles.prefix(30)) { role in
                        if app.personal != nil, let id = role.tagID {
                            NavigationLink { TitlePerson(person: role, key: id) } label: { portrait(role) }
                        } else { portrait(role) }
                    }
                }.padding(.horizontal, 20)
            }.scrollIndicators(.hidden).buttonStyle(.plain)
        }
    }

    private func portrait(_ role: Tag) -> some View {
        VStack(spacing: 7) {
            Color.white.opacity(0.08).frame(width: 79, height: 79)
                .overlay {
                    if let path = role.thumb { PhoneArtwork(path: path, width: 180, height: 180) }
                    else { Text(role.tag.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()).font(.headline) }
                }.clipShape(.circle)
            Text(role.tag).font(.caption.bold()).lineLimit(2)
            if let part = role.role { Text(part).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
        }.frame(width: 98)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !title.directors.isEmpty { line("Directed by", title.directors.map(\.tag).joined(separator: ", ")) }
            if !title.writers.isEmpty { line("Written by", title.writers.map(\.tag).joined(separator: ", ")) }
            if !title.genres.isEmpty { line("Genres", title.genres.map(\.tag).joined(separator: ", ")) }
            if let studio = title.studio { line("Studio", studio) }
            if let rating = title.rating ?? title.audienceRating { line("Rating", String(format: "%.1f / 10", rating)) }
            if let copy {
                line("Video", copy.media.summary)
                if !copy.detail.isEmpty { line("Source", copy.detail) }
                if let part = copy.media.parts.first {
                    let audio = part.streams(.audio).map(\.label).joined(separator: ", ")
                    let subtitles = part.streams(.subtitle).map(\.label).joined(separator: ", ")
                    if !audio.isEmpty { line("Audio", audio) }
                    if !subtitles.isEmpty { line("Subtitles", subtitles) }
                }
            }
        }.padding(.horizontal, 20)
    }

    private func line(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline)
        }
    }

    private func retry(_ message: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading) {
            Text(message).font(.subheadline).foregroundStyle(.secondary)
            Button("Try again", action: action)
        }.padding(.horizontal, 20)
    }

    private func mark(_ media: MediaItem) {
        Task { await app.setWatched(!media.isWatched, media); revision += 1 }
    }

    private func loadEpisodes() async {
        guard let seasonKey, let server = app.server else { return }
        loadingEpisodes = true
        episodeError = nil
        defer { if !Task.isCancelled { loadingEpisodes = false } }
        do {
            let list = try await server.children(seasonKey)
            guard !Task.isCancelled else { return }
            episodes = list
        } catch { if !Task.isCancelled { episodeError = "Couldn’t load episodes." } }
    }

    private func load() async {
        guard let server = app.server else { return }
        failure = nil
        do {
            let full = try await server.item(seriesKey ?? item.ratingKey)
            try Task.checkCancellation()
            detail = full
            if full.isPlayable {
                let choices = try await app.copies(of: full)
                try Task.checkCancellation()
                versions = choices
            } else if full.kind == .show {
                let list = try await server.children(full.ratingKey)
                try Task.checkCancellation()
                seasons = list
                let previous = seasonKey.flatMap { key in list.first { $0.ratingKey == key } }
                let pending = full.onDeck?.items.first?.parentRatingKey
                let season = previous ?? list.first { $0.ratingKey == pending } ?? list.first { ($0.index ?? 0) > 0 } ?? list.first
                seasonKey = season?.ratingKey
            }
            let rows = (try? await server.related(full.ratingKey)) ?? []
            guard !Task.isCancelled else { return }
            related = app.tidy(rows)
        } catch { if !Task.isCancelled { failure = "Couldn’t load all details for this title." } }
    }
}

private struct TitlePerson: View {
    let person: Tag
    let key: String
    @Environment(AppModel.self) private var app
    @State private var works: [MediaItem]?
    @State private var failure = false
    var body: some View {
        ScrollView {
            if let works {
                if works.isEmpty { ContentUnavailableView("No titles in your library", systemImage: "film") }
                else { PosterGrid(items: works) }
            } else if failure { ContentUnavailableView("Couldn’t load titles", systemImage: "wifi.exclamationmark") }
            else { ProgressView() }
        }
        .navigationTitle(person.tag)
        .background(Color.house)
        .task {
            do { works = app.tidy(try await app.personal?.personItems(key) ?? []) }
            catch { failure = true }
        }
    }
}
