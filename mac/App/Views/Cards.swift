import FoyerKit
import SwiftUI

/// Everything you can do with an item, shared by cards, detail pages and context menus.
struct ItemActions: View {
    @Environment(AppModel.self) private var app
    let item: MediaItem
    var inContinueWatching = false

    var body: some View {
        if item.isPlayable, let server = app.server {
            Button(item.progress == nil ? "Play" : "Resume", systemImage: "play.fill") { PlayerModel.shared.play(item, on: server, app: app) }
            if item.progress != nil { Button("Play from Beginning", systemImage: "arrow.counterclockwise") { PlayerModel.shared.play(item, on: server, app: app, fromStart: true) } }
            Divider()
        }
        if app.personal != nil, item.kind != .collection, item.kind != .playlist {
            if item.isWatched { Button("Mark as Unwatched", systemImage: "eye.slash") { Task { await app.setWatched(false, item) } } }
            else { Button("Mark as Watched", systemImage: "eye") { Task { await app.setWatched(true, item) } } }
        }
        if app.personal != nil, inContinueWatching { Button("Remove from Continue Watching", systemImage: "xmark") { Task { await app.removeFromContinueWatching(item) } } }
        if app.canUseWatchlist, item.kind == .movie || item.kind == .show {
            Button(app.isWatchlisted(item) ? "Remove from Watchlist" : "Add to Watchlist", systemImage: "bookmark") { Task { await app.toggleWatchlist(item) } }
        }
        if app.personal != nil, item.isPlayable || item.kind == .show { PlaylistMenu(item: item) }
        if item.kind == .episode, let show = item.grandparentRatingKey {
            Divider()
            Button("Go to \(item.grandparentTitle ?? "Series")", systemImage: "tv") { app.path.append(.item(MediaItem(ratingKey: show, kind: .show, title: item.grandparentTitle ?? ""))) }
        }
    }
}

private struct PlaylistMenu: View {
    @Environment(AppModel.self) private var app
    let item: MediaItem
    @State private var playlists: [MediaItem] = []

    var body: some View {
        Menu("Add to Playlist", systemImage: "text.badge.plus") {
            ForEach(playlists) { list in Button(list.title) { run { try await $0.addToPlaylist(list.ratingKey, ratingKeys: [item.ratingKey]) } } }
            if !playlists.isEmpty { Divider() }
            Button("New Playlist from “\(item.title)”") { run { try await $0.createPlaylist(title: item.title, ratingKeys: [item.ratingKey]) } }
        }
        .task { playlists = (try? await app.personal?.playlists()) ?? [] }
    }

    private func run(_ action: @escaping (any PersonalLibrary) async throws -> Void) {
        guard let server = app.personal else { return }
        Task { do { try await action(server); app.show("Added to playlist") } catch { app.report(error) } }
    }
}

struct PosterCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accent) private var accent
    @Environment(\.showsQuality) private var showsQuality
    let item: MediaItem
    var width: CGFloat = 150
    @State private var hovering = false

    private var quality: Quality? {
        guard showsQuality || app.index.copies(of: item).count > 1, let quality = app.quality(of: item), quality.label != nil else { return nil }
        return quality
    }

    var body: some View {
        let quality = quality
        NavigationLink(value: Destination.item(item)) {
            VStack(alignment: .leading, spacing: 7) {
                Artwork(path: item.poster, width: width, height: width * 1.5)
                    .frame(width: width, height: width * 1.5)
                    .overlay(alignment: .top) { if let quality { QualityBanner(quality: quality, height: width * 0.147, isLit: hovering) } }
                    .overlay(alignment: .bottom) { if let p = item.progress { ProgressLine(value: p).padding(8) } }
                    .overlay(alignment: .topTrailing) { badge.padding(.top, quality == nil ? 0 : width * 0.147) }
                    .clipShape(.rect(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(hovering ? 0.5 : 0.08), lineWidth: 1) }
                    .shadow(color: .black.opacity(hovering ? 0.5 : 0.25), radius: hovering ? 16 : 6, y: hovering ? 10 : 3)
                    .scaleEffect(hovering ? 1.03 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayTitle).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                    Text(item.displaySubtitle).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                }
                .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.16), value: hovering)
        .contextMenu { ItemActions(item: item) }
        .accessibilityLabel([item.displayTitle, item.displaySubtitle, quality?.label].compactMap { $0 }.joined(separator: ", "))
    }

    @ViewBuilder private var badge: some View {
        if let left = item.unwatchedCount {
            Text("\(left)").font(.billing(13, .bold)).foregroundStyle(accent.legibleInk).padding(.horizontal, 7).frame(minWidth: 22, minHeight: 20)
                .background(accent, in: .capsule).padding(7).help("\(left) unwatched")
        } else if item.isWatched {
            Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white).frame(width: 20, height: 20)
                .background(.black.opacity(0.65), in: .circle).padding(7).help("Watched")
        }
    }
}

struct ProgressLine: View {
    @Environment(\.accent) private var accent
    let value: Double
    var body: some View {
        GeometryReader { geo in
            Capsule().fill(.black.opacity(0.55)).overlay(alignment: .leading) { Capsule().fill(accent).frame(width: max(4, geo.size.width * value)) }
        }
        .frame(height: 4)
        .accessibilityLabel("\(Int(value * 100)) percent watched")
    }
}

/// Landscape card that plays straight away: Continue Watching and episodes.
struct StillCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.showsQuality) private var showsQuality
    let item: MediaItem
    var width: CGFloat = 268
    var continuing = false
    @State private var hovering = false

    var body: some View {
        Button { if let server = app.server { PlayerModel.shared.play(item, on: server, app: app) } } label: {
            VStack(alignment: .leading, spacing: 7) {
                Artwork(path: item.still, width: width, height: width * 9 / 16)
                    .frame(width: width, height: width * 9 / 16)
                    .overlay { if hovering { ZStack { Color.black.opacity(0.35); Image(systemName: "play.fill").font(.system(size: 26)).foregroundStyle(.white) } } }
                    .overlay(alignment: .bottom) { if let p = item.progress { ProgressLine(value: p).padding(9) } }
                    .overlay(alignment: .top) { if showsQuality, let quality = app.quality(of: item), quality.label != nil { QualityBanner(quality: quality, isLit: hovering) } }
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(hovering ? 0.5 : 0.08), lineWidth: 1) }
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.displayTitle).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                        Text(item.displaySubtitle).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer(minLength: 8)
                    if let left = item.remainingLabel { Text(left).font(.billing(13)).foregroundStyle(.white.opacity(0.55)) }
                }
                .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .contextMenu {
            ItemActions(item: item, inContinueWatching: continuing)
            if item.kind == .movie { Button("Details", systemImage: "info.circle") { app.path.append(.item(item)) } }
        }
        .accessibilityLabel("Play \(item.displayTitle), \(item.displaySubtitle)")
    }
}

/// A titled row that scrolls sideways.
struct Shelf<Content: View>: View {
    let title: String
    var destination: Destination?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                if let destination {
                    NavigationLink(value: destination) { Text("See all").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.6)) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 32)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) { content }.scrollTargetLayout().padding(.vertical, 6)
            }
            .contentMargins(.horizontal, 32, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
            .scrollIndicators(.never)
            .scrollClipDisabled()
        }
    }
}

struct PosterShelf: View {
    let title: String
    let items: [MediaItem]
    var destination: Destination?
    var body: some View {
        if !items.isEmpty { Shelf(title: title, destination: destination) { ForEach(items) { PosterCard(item: $0) } } }
    }
}

struct PosterGrid: View {
    let items: [MediaItem]
    var onAppearLast: (() -> Void)?
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 150), spacing: 20, alignment: .top)], alignment: .leading, spacing: 26) {
            ForEach(items) { item in
                PosterCard(item: item).onAppear { if item.id == items.last?.id { onAppearLast?() } }
            }
        }
    }
}

/// Year, runtime, rating and formats, set like a poster's billing block.
struct BillingLine: View {
    @Environment(AppModel.self) private var app
    let item: MediaItem
    var quality: Quality?
    var body: some View {
        HStack(spacing: 10) {
            ForEach(facts, id: \.self) { Text($0) }
            if let rating = item.contentRating { Text(rating).padding(.horizontal, 5).padding(.vertical, 1).overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.45)) } }
            if let score = item.score { HStack(spacing: 3) { Image(systemName: "star.fill").font(.system(size: 10)); Text(String(format: "%.1f", score)) }.accessibilityLabel("Rated \(score.formatted()) out of 10") }
        }
        .font(.billing(16)).foregroundStyle(.white.opacity(0.78)).textCase(.uppercase).lineLimit(1)
    }

    private var facts: [String] {
        let quality = quality ?? app.quality(of: item)
        return [item.kind == .episode ? item.episodeCode : nil, item.year.map(String.init), item.kind == .show ? item.displaySubtitle : item.runtimeLabel,
                quality?.resolutionLabel, quality?.rangeLabel].compactMap { $0 }.filter { !$0.isEmpty }
    }
}

/// The film's own title artwork when Plex has it, otherwise poster-style type.
struct TitleArt: View {
    let item: MediaItem
    var maxWidth: CGFloat = 460
    var body: some View {
        if let logo = item.clearLogo {
            Artwork(path: logo, width: maxWidth, height: 150, fit: true).frame(maxWidth: maxWidth, maxHeight: 150, alignment: .bottomLeading).fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(false).accessibilityLabel(item.displayTitle)
        } else {
            Text(item.displayTitle.uppercased()).font(.billing(item.displayTitle.count > 26 ? 52 : 72, .black)).foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.6).frame(maxWidth: 640, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct EmptyState: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.billing(34, .bold)).foregroundStyle(.white)
            Text(detail).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 90)
    }
}
