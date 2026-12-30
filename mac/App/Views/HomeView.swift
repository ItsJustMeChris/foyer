import FoyerKit
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var featured: MediaItem?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 34) {
                if !candidates.isEmpty { Hero(items: candidates, current: $featured) }
                if !app.continueWatching.isEmpty {
                    Shelf(title: "Continue watching") { ForEach(app.continueWatching) { StillCard(item: $0, continuing: true) } }
                }
                if !tiles.isEmpty { Shelf(title: "Channels") { ForEach(tiles) { ChannelTile(channel: $0) } } }
                if !app.watchlistInLibrary.isEmpty { PosterShelf(title: "On your watchlist", items: app.watchlistInLibrary) }
                ForEach(app.hubs) { hub in PosterShelf(title: hub.title, items: hub.items, destination: hub.more && !hub.keys.isEmpty ? .hub(title: hub.title, keys: hub.keys) : nil) }
                if app.hubs.isEmpty, !app.isLoadingHome { EmptyState(title: "Nothing here yet", detail: "Add films or series to this server and they'll show up here.") }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .ambient(featured?.colors)
        .overlay { if app.isLoadingHome { ProgressView() } }
        .navigationTitle("Home")
    }

    /// Channels with nothing in them stay in the sidebar but off the home screen.
    private var tiles: [Channel] {
        app.server?.provider == .kino ? app.channels : app.channels.filter { app.contents[$0.id]?.ratingKeys.isEmpty == false }
    }

    /// Recent, unwatched and with a backdrop.
    private var candidates: [MediaItem] {
        var seen = Set<String>()
        return Array(app.hubs.flatMap(\.items).filter { ($0.kind == .movie || $0.kind == .show) && $0.art != nil && !$0.isWatched && seen.insert($0.titleKey ?? $0.ratingKey).inserted }
            .sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }.prefix(6))
    }
}

/// Full-width feature with artwork running under the sidebar.
struct Hero: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let items: [MediaItem]
    @Binding var current: MediaItem?
    @State private var paused = false

    var body: some View {
        let item = current.flatMap { c in items.first { $0.id == c.id } } ?? items[0]
        ZStack(alignment: .bottomLeading) {
            PageArt(path: item.backdrop, height: 540).id(item.id).transition(.opacity)
            VStack(alignment: .leading, spacing: 14) {
                TitleArt(item: item)
                BillingLine(item: item)
                if let summary = item.summary { Text(summary).font(.system(size: 14)).lineSpacing(3).foregroundStyle(.white.opacity(0.8)).lineLimit(3).frame(maxWidth: 520, alignment: .leading) }
                HStack(spacing: 10) {
                    PlayButton(item: item)
                    NavigationLink(value: Destination.item(item)) { Text("Details") }.buttonStyle(.quiet)
                    Spacer()
                    if items.count > 1 { dots(item) }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 32).padding(.bottom, 8)
        }
        .frame(height: 540)
        .onHover { paused = $0 }
        .task(id: item.id) {
            if current == nil { current = item }
            guard items.count > 1, !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(9))
            while paused, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled, let i = items.firstIndex(of: item) else { return }
            withAnimation(.easeInOut(duration: 0.9)) { current = items[(i + 1) % items.count] }
        }
    }

    private func dots(_ item: MediaItem) -> some View {
        HStack(spacing: 4) {
            ForEach(items) { option in
                Button { withAnimation(.easeInOut(duration: 0.5)) { current = option } } label: {
                    Capsule().fill(.white.opacity(option.id == item.id ? 0.95 : 0.3)).frame(width: option.id == item.id ? 22 : 8, height: 5).padding(.vertical, 9).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Show \(option.displayTitle)")
            }
        }
    }
}

/// Plays films directly. For a series, finds the episode the viewer is up to.
struct PlayButton: View {
    @Environment(AppModel.self) private var app
    let item: MediaItem
    var copy: Copy?
    @State private var busy = false

    var body: some View {
        Button(action: play) { Label(label, systemImage: "play.fill") }.buttonStyle(.primaryAction).disabled(busy)
    }

    private var label: String {
        if let deck = item.onDeck?.items.first { return "\(deck.progress == nil ? "Play" : "Resume") \(deck.episodeCode ?? "")" }
        return item.progress == nil ? "Play" : "Resume"
    }

    private func play() {
        guard let server = app.server else { return }
        if item.isPlayable { return PlayerModel.shared.play(item, on: server, app: app, copy: copy) }
        busy = true
        Task {
            defer { busy = false }
            do {
                var full = item
                if full.onDeck == nil { full = try await server.item(item.ratingKey) }
                if let next = full.onDeck?.items.first { return PlayerModel.shared.play(next, on: server, app: app) }
                // Fully watched: start again from the first proper season.
                let seasons = try await server.children(item.ratingKey)
                if let season = seasons.first(where: { ($0.index ?? 0) > 0 }) ?? seasons.first, let first = try await server.children(season.ratingKey).first {
                    PlayerModel.shared.play(first, on: server, app: app)
                }
            } catch { app.report(error) }
        }
    }
}
