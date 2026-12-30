import FoyerKit
import SwiftUI

/// Tile on the home screen. The best-ranked title's artwork, dipped in the channel's colour.
struct ChannelTile: View {
    @Environment(AppModel.self) private var app
    let channel: Channel
    var width: CGFloat = 232
    @State private var hovering = false

    var body: some View {
        let accent = Color(hex: channel.accent), ink = Color(hex: channel.ink)
        Button { app.route = .channel(channel.id) } label: {
            ZStack {
                ink
                Artwork(path: app.items(in: channel).first { $0.art != nil }?.art, width: width, height: width * 9 / 16)
                    .saturation(0).opacity(hovering ? 0.6 : 0.4).blendMode(.screen).scaleEffect(hovering ? 1.06 : 1)
                accent.blendMode(.multiply).opacity(0.85)
                LinearGradient(colors: [ink.opacity(0.15), ink.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                Text(channel.wordmark).font(.wordmark(channel.style, 32)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 16)
            }
            .frame(width: width, height: width * 9 / 16).clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(hovering ? accent : .white.opacity(0.1), lineWidth: hovering ? 2 : 1) }
            .shadow(color: accent.opacity(hovering ? 0.35 : 0), radius: 22, y: 8)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.animation(.easeOut(duration: 0.2), value: hovering)
        .accessibilityLabel("\(channel.name) channel")
    }
}

/// A channel is a small app inside the app: its own colour, wordmark, sections and rows.
struct ChannelView: View {
    enum Tab: String, CaseIterable { case home = "Home", films = "Films", series = "Series", new = "New" }

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("channelIntros") private var intros = true
    let channel: Channel
    let edit: () -> Void
    @State private var tab = Tab.home
    @State private var featured: MediaItem?
    @State private var introducing = false
    @State private var showsMissing = false

    private var accent: Color { Color(hex: channel.accent) }
    private var ink: Color { Color(hex: channel.ink) }

    var body: some View {
        let layout = ChannelLayout(channel: channel, items: app.items(in: channel), ranked: (app.contents[channel.id]?.ranked ?? []).compactMap { app.index[$0] }, continueWatching: app.continueWatching)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 34) {
                if app.contents[channel.id] == nil { ProgressView("Matching lists to your library").frame(maxWidth: .infinity).padding(.top, 260) }
                else if layout.items.isEmpty { empty }
                else {
                    switch tab {
                    case .home: home(layout)
                    case .films: grid(layout.films, "No films here")
                    case .series: grid(layout.series, "No series here")
                    case .new: grid(layout.newest, "Nothing new")
                    }
                    footer(layout)
                }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: tab == .home ? .top : [])
        .pageBackground { backdrop }
        .toolbar {
            // The opening has the window to itself.
            if !introducing {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 18) {
                        Text(channel.wordmark).font(.wordmark(channel.style, 20)).foregroundStyle(accent).fixedSize()
                        Picker("Section", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                    }
                    .padding(.horizontal, 12)
                }
                ToolbarItem { Button("Edit channel", systemImage: "slider.horizontal.3", action: edit) }
            }
        }
        .overlay { if introducing { ChannelOpening(channel: channel, clip: app.openingClip(for: channel)) { withAnimation(.easeOut(duration: 0.5)) { introducing = false } }.transition(.opacity) } }
        .environment(\.accent, accent)
        .tint(accent)
        .navigationTitle(channel.name)
        .sheet(isPresented: $showsMissing) { MissingTitles(channel: channel) }
        .task(id: channel.id) {
            if app.server?.provider == .kino { await app.loadKinoChannel(channel) }
        }
        .onAppear {
            guard intros, !reduceMotion, channel.playedOpening != .none, app.introducedChannels.insert(channel.id).inserted else { return }
            introducing = true
        }
    }

    private var backdrop: some View {
        ZStack {
            ink
            RadialGradient(colors: [accent.opacity(0.28), .clear], center: .topTrailing, startRadius: 0, endRadius: 900)
            RadialGradient(colors: [accent.opacity(0.12), .clear], center: .bottomLeading, startRadius: 0, endRadius: 700)
        }
        .ignoresSafeArea()
    }

    @ViewBuilder private func home(_ layout: ChannelLayout) -> some View {
        if !layout.featured.isEmpty { Hero(items: layout.featured, current: $featured) }
        if !layout.continueWatching.isEmpty { Shelf(title: "Continue watching") { ForEach(layout.continueWatching) { StillCard(item: $0, continuing: true) } } }
        if layout.top.count >= 5 {
            Shelf(title: "Top \(layout.top.count) \(app.personal == nil ? "on Kino.watch" : "in your library")") { ForEach(Array(layout.top.enumerated()), id: \.element.id) { i, item in RankedCard(rank: i + 1, item: item) } }
        }
        ForEach(layout.rows, id: \.title) { row in
            PosterShelf(title: row.title, items: Array(row.items.prefix(30)), destination: row.items.count > 30 ? .grid(title: row.title, items: row.items) : nil)
        }
    }

    @ViewBuilder private func grid(_ items: [MediaItem], _ none: String) -> some View {
        if items.isEmpty { EmptyState(title: none, detail: "No matching titles found in this part of the channel.") }
        else { PosterGrid(items: items).padding(.horizontal, 32).padding(.top, 24) }
    }

    private var empty: some View {
        VStack(spacing: 16) {
            EmptyState(title: "Nothing to show yet", detail: app.personal == nil ? "No titles from this channel's lists matched on Kino.watch." : "None of the titles on \(channel.name)'s lists are in your library.")
            ForEach(app.contents[channel.id]?.errors ?? [], id: \.self) { error in
                Text(error).font(.callout).foregroundStyle(.secondary)
            }
            Button("Edit channel", action: edit).buttonStyle(.primaryAction)
        }
        .frame(maxWidth: .infinity).padding(.top, 120)
    }

    @ViewBuilder private func footer(_ layout: ChannelLayout) -> some View {
        if let contents = app.contents[channel.id] {
            VStack(alignment: .leading, spacing: 6) {
                if !contents.missing.isEmpty {
                    Button("\(contents.missing.count) listed titles aren't in your library") { showsMissing = true }.buttonStyle(.plain).underline()
                }
                ForEach(contents.errors, id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
            }
            .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.55)).padding(.horizontal, 32)
        }
    }
}

/// Works out a channel's rows. Pure, so it's cheap to recompute.
struct ChannelLayout {
    struct Row { var title: String; var items: [MediaItem] }
    var items: [MediaItem]
    var films: [MediaItem]
    var series: [MediaItem]
    var newest: [MediaItem]
    var featured: [MediaItem]
    var top: [MediaItem]
    var continueWatching: [MediaItem]
    var rows: [Row] = []

    init(channel: Channel, items: [MediaItem], ranked: [MediaItem], continueWatching deck: [MediaItem]) {
        self.items = items
        films = items.filter { $0.kind == .movie }
        series = items.filter { $0.kind == .show }
        newest = items.sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }
        let keys = Set(items.map(\.ratingKey))
        continueWatching = deck.filter { keys.contains($0.grandparentRatingKey ?? $0.ratingKey) }
        featured = Array(items.filter { $0.art != nil && !$0.isWatched }.prefix(6))
        top = Array(ranked.prefix(10))
        if featured.isEmpty { featured = Array(items.filter { $0.art != nil }.prefix(3)) }

        if items.count > 12 { rows.append(Row(title: "New in your library", items: Array(newest.prefix(20)))) }
        let index = LibraryIndex(items)
        for shelf in channel.shelves {
            let matches = index.studios(shelf.studios)
            if !matches.isEmpty { rows.append(Row(title: shelf.title, items: matches)) }
        }
        if !series.isEmpty { rows.append(Row(title: "Series", items: series)) }
        if !films.isEmpty { rows.append(Row(title: "Films", items: films)) }
        let acclaimed = items.filter { ($0.score ?? 0) >= 8 }.sorted { ($0.score ?? 0) > ($1.score ?? 0) }
        if acclaimed.count >= 5, acclaimed.count < items.count { rows.append(Row(title: "Highly rated", items: acclaimed)) }
        // Genre rows need enough titles to be worth a row, and enough left out to mean something.
        let genres = Dictionary(grouping: items.flatMap { item in item.genres.map { ($0.tag, item) } }, by: \.0)
        rows += genres.filter { $0.value.count >= 5 && $0.value.count < items.count * 3 / 4 }
            .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(6)
            .map { Row(title: $0.key, items: $0.value.map(\.1)) }
    }
}

private struct RankedCard: View {
    @Environment(\.accent) private var accent
    let rank: Int
    let item: MediaItem
    var body: some View {
        HStack(alignment: .bottom, spacing: rank > 9 ? -26 : -16) {
            Text("\(rank)").font(.billing(190, .black)).tracking(-10).foregroundStyle(accent.opacity(0.85)).frame(height: 150, alignment: .bottom).offset(y: 14).accessibilityHidden(true)
            PosterCard(item: item, width: 126)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Number \(rank)")
    }
}

/// Plays once per launch when a channel is first opened. A click skips it.
private struct MissingTitles: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let channel: Channel

    var body: some View {
        let missing = app.contents[channel.id]?.missing ?? []
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Not in your library").font(.headline)
                Spacer()
                Button("Copy IMDb IDs") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(missing.compactMap(\.imdb).joined(separator: "\n"), forType: .string)
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
            List(missing, id: \.self) { entry in
                HStack {
                    Text(entry.title ?? entry.imdb ?? "Untitled")
                    Text(entry.year.map(String.init) ?? "").foregroundStyle(.secondary)
                    Spacer()
                    if let imdb = entry.imdb, let url = URL(string: "https://www.imdb.com/title/\(imdb)/") { Link("IMDb", destination: url) }
                }
            }
        }
        .frame(width: 520, height: 560)
    }
}
