import FoyerKit
import SwiftUI

struct PhoneChannels: View {
    @Environment(AppModel.self) private var app
    @State private var editing: Channel?
    @State private var arranging = false

    var body: some View {
        ScrollView {
            if app.channels.isEmpty {
                ContentUnavailableView {
                    Label("No channels", systemImage: "square.grid.2x2")
                } description: {
                    Text("Build a channel from a list of films and series.")
                } actions: {
                    Button("Add channel") { editing = Channel(name: "") }.buttonStyle(.bordered)
                }
                .padding(.top, 64)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 230), spacing: 12)], spacing: 19) {
                    ForEach(app.channels) { channel in
                        VStack(alignment: .leading, spacing: 6) {
                            PhoneChannelTile(channel: channel)
                                .aspectRatio(1.36, contentMode: .fit)
                                .contextMenu {
                                    Button("Edit channel", systemImage: "pencil") { editing = channel }
                                }
                            HStack(spacing: 5) {
                                if let result = app.contents[channel.id] {
                                    Text(result.ratingKeys.count == 1 ? "1 title" : "\(result.ratingKeys.count.formatted()) titles")
                                    if !result.errors.isEmpty { Image(systemName: "exclamationmark.triangle").accessibilityLabel("Some sources failed") }
                                } else if app.server?.provider == .kino {
                                    Text(channel.blurb.isEmpty ? channel.name : channel.blurb)
                                } else {
                                    Text(app.isIndexing ? "Indexing library…" : app.index.items.isEmpty ? "No titles indexed" : "Matching lists…")
                                }
                                Spacer(minLength: 0)
                            }
                            .font(.caption).lineLimit(1).foregroundStyle(.secondary).padding(.horizontal, 2)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .background(Color.house.ignoresSafeArea())
        .navigationTitle("Channels")
        .refreshable { app.refreshChannels(refetch: true) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add channel", systemImage: "plus") { editing = Channel(name: "") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Reorder channels", systemImage: "arrow.up.arrow.down") { arranging = true }
                        .disabled(app.channels.count < 2)
                    Button("Refresh lists", systemImage: "arrow.clockwise") { app.refreshChannels(refetch: true) }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("Manage channels")
            }
        }
        .sheet(item: $editing) { PhoneChannelEditor(channel: $0) }
        .sheet(isPresented: $arranging) {
            NavigationStack {
                List {
                    ForEach(app.channels) { channel in
                        Label {
                            Text(channel.name)
                        } icon: {
                            RoundedRectangle(cornerRadius: 6).fill(Color(hex: channel.accent)).frame(width: 22, height: 22)
                        }
                    }
                    .onMove { app.channels.move(fromOffsets: $0, toOffset: $1) }
                }
                .environment(\.editMode, .constant(.active))
                .navigationTitle("Channel order").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { arranging = false } }
            }
        }
    }
}

struct PhoneChannelTile: View {
    @Environment(AppModel.self) private var app
    let channel: Channel

    private var art: String? {
        guard let result = app.contents[channel.id] else { return nil }
        for key in result.ratingKeys.prefix(30) {
            if let image = app.index[key]?.art { return image }
        }
        return nil
    }

    var body: some View {
        NavigationLink {
            PhoneChannelPage(channel: channel)
        } label: {
            ChannelFace(channel: channel, art: art)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(channel.name)
    }
}

struct ChannelFace: View {
    let channel: Channel
    let art: String?

    var body: some View {
        let accent = Color(hex: channel.accent), ink = Color(hex: channel.ink)
        ink.overlay {
            ZStack {
                if let art {
                    PhoneArtwork(path: art, width: 540, height: 380)
                        .saturation(0.2).opacity(0.75).blendMode(.screen)
                    accent.opacity(0.68).blendMode(.multiply)
                } else {
                    RadialGradient(colors: [accent.opacity(0.45), .clear], center: .bottom, startRadius: 0, endRadius: 160)
                }
                LinearGradient(colors: [ink.opacity(0.1), ink.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                Text(channel.wordmark.isEmpty ? channel.name : channel.wordmark)
                    .font(.wordmark(channel.style, 26)).foregroundStyle(accent.mix(with: .white, by: 0.26))
                    .shadow(color: .black.opacity(0.62), radius: 5, y: 2)
                    .lineLimit(1).minimumScaleFactor(0.45).padding(.horizontal, 12)
            }
        }
        .clipShape(.rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.12), lineWidth: 0.6) }
    }
}

struct PhoneChannelPage: View {
    private enum Tab: String, CaseIterable { case home = "Home", films = "Films", series = "Series", recent = "New" }

    let channel: Channel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("channelIntros") private var intros = true
    @State private var tab = Tab.home
    @State private var opening = false
    @State private var edit = false
    @State private var missing = false
    @State private var layout: ChannelLayout?
    @State private var slow = false

    private var current: Channel { app.channels.first { $0.id == channel.id } ?? channel }
    private var contents: ChannelContents? { app.contents[channel.id] }
    private var accent: Color { Color(hex: current.accent) }
    private var ink: Color { Color(hex: current.ink) }

    var body: some View {
        ZStack {
            ink.ignoresSafeArea()
            LinearGradient(colors: [accent.opacity(0.18), .clear], startPoint: .top, endPoint: .center).ignoresSafeArea()
            VStack(spacing: 0) {
                tabs
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        if let layout, contents != nil {
                            if layout.items.isEmpty {
                                ContentUnavailableView {
                                    Label("No matches yet", systemImage: "film.stack")
                                } description: {
                                    Text("Check this channel’s sources or refresh your library.")
                                } actions: {
                                    Button("Edit channel") { edit = true }
                                }
                            } else {
                                switch tab {
                                case .home: home(layout)
                                case .films: grid(layout.films, message: "No films in this channel")
                                case .series: grid(layout.series, message: "No series in this channel")
                                case .recent: grid(layout.newest, message: "No new titles")
                                }
                            }
                            status
                        } else if app.personal != nil && !app.isIndexing && app.index.items.isEmpty {
                            ContentUnavailableView {
                                Label("No titles indexed", systemImage: "film")
                            } description: {
                                Text("Check your library connection and refresh the index.")
                            } actions: {
                                Button("Refresh library") { app.refreshIndex() }
                            }
                        } else {
                            VStack(spacing: 16) {
                                ProgressView(app.isIndexing ? "Indexing library…" : "Matching channel lists…")
                                if slow {
                                    Text("Still waiting for a source to respond.").foregroundStyle(.secondary)
                                    Button("Refresh") { reload() }
                                }
                            }
                            .padding(.top, 100).frame(maxWidth: .infinity)
                        }
                    }.padding(.bottom, 32)
                }
                .id(tab)
                .refreshable { reload() }
            }
        }
        .navigationTitle(current.name)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(current.wordmark.isEmpty ? current.name : current.wordmark)
                    .font(.wordmark(current.style, 23)).lineLimit(1).minimumScaleFactor(0.55).foregroundStyle(accent)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Edit channel", systemImage: "slider.horizontal.3") { edit = true }
                    Button("Refresh lists", systemImage: "arrow.clockwise", action: reload)
                    if current.playedOpening != .none && !current.wordmark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Play opening", systemImage: "play.rectangle") { opening = true }
                    }
                    if !(contents?.missing.isEmpty ?? true) {
                        Button("Missing titles", systemImage: "questionmark.folder") { missing = true }
                    }
                } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Channel options")
            }
        }
        .tint(accent)
        .sheet(isPresented: $edit, onDismiss: {
            if !app.channels.contains(where: { $0.id == channel.id }) { dismiss() }
        }) { PhoneChannelEditor(channel: current).tint(Color.ivory) }
        .sheet(isPresented: $missing) { MissingTitles(entries: contents?.missing ?? []) }
        .fullScreenCover(isPresented: $opening) {
            PhoneChannelOpening(channel: current, clip: app.openingClip(for: current)) {
                opening = false
            }.ignoresSafeArea()
        }
        .task(id: channel.id) {
            if app.server?.provider == .kino { await app.loadKinoChannel(current) }
        }
        .task(id: contents?.updatedAt) {
            slow = false
            guard let contents else {
                do { try await Task.sleep(for: .seconds(12)); slow = true } catch {}
                return
            }
            let built = await ChannelLayout.build(channel: current, contents: contents, index: app.index)
            if !Task.isCancelled { layout = built }
        }
        .onAppear {
            guard intros, !reduced, current.playedOpening != .none, !current.wordmark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  app.introducedChannels.insert(channel.id).inserted else { return }
            opening = true
        }
    }

    private func reload() {
        app.refreshChannels(refetch: true)
        if app.server?.provider == .kino { Task { await app.loadKinoChannel(current) } }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { choice in
                Button {
                    tab = choice
                } label: {
                    Text(choice.rawValue).font(.subheadline.weight(.semibold))
                        .foregroundStyle(tab == choice ? accent : Color.ivory.opacity(0.74))
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                        .overlay(alignment: .bottom) {
                            if tab == choice { Capsule().fill(accent).frame(width: 36, height: 3) }
                        }
                }.buttonStyle(.plain).accessibilityAddTraits(tab == choice ? .isSelected : [])
            }
        }.padding(.horizontal, 8).padding(.bottom, 4)
    }

    @ViewBuilder private func grid(_ items: [MediaItem], message: String) -> some View {
        if items.isEmpty { ContentUnavailableView(message, systemImage: "film") }
        else { PosterGrid(items: items).padding(.top, 12) }
    }

    @ViewBuilder private func home(_ layout: ChannelLayout) -> some View {
        if !layout.featured.isEmpty { PhoneHero(items: layout.featured, accent: accent) }
        let continuing = app.continueWatching.filter { layout.keys.contains($0.grandparentRatingKey ?? $0.ratingKey) }
        if !continuing.isEmpty { StillRow(title: "Continue watching", items: continuing) }
        if layout.top.count >= 5 {
            VStack(alignment: .leading, spacing: 10) {
                Text("Top \(layout.top.count) \(app.personal == nil ? "on Kino.watch" : "in your library")")
                    .font(.title3.bold()).padding(.horizontal, 18)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 16) {
                        ForEach(Array(layout.top.enumerated()), id: \.offset) { index, item in
                            HStack(alignment: .top, spacing: -9) {
                                Text("\(index + 1)").font(.billing(112)).tracking(-4)
                                    .foregroundStyle(accent.opacity(0.86)).padding(.top, 28).accessibilityHidden(true)
                                PhonePoster(item: item).frame(width: 104)
                            }.accessibilityElement(children: .contain).accessibilityLabel("Number \(index + 1)")
                        }
                    }.padding(.horizontal, 18)
                }.scrollIndicators(.hidden)
            }
        }
        ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
            PosterRow(title: row.title, items: Array(row.items.prefix(30)), all: row.items)
        }
    }

    @ViewBuilder private var status: some View {
        if let contents, !contents.errors.isEmpty || !contents.missing.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if !contents.missing.isEmpty {
                    Button("\(contents.missing.count.formatted()) unmatched titles", systemImage: "questionmark.folder") { missing = true }
                }
                ForEach(Array(contents.errors.enumerated()), id: \.offset) { _, error in
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
            }.font(.footnote).padding(.horizontal, 18)
        }
    }
}

/// Prepare large channel shelves off the main actor, once per resolver result.
private struct ChannelLayout: Sendable {
    struct Row: Sendable { let title: String; let items: [MediaItem] }
    let items: [MediaItem]
    let keys: Set<String>
    let films: [MediaItem]
    let series: [MediaItem]
    let newest: [MediaItem]
    let featured: [MediaItem]
    let top: [MediaItem]
    let rows: [Row]

    @concurrent static func build(channel: Channel, contents: ChannelContents, index: LibraryIndex) async -> Self {
        let items = contents.ratingKeys.compactMap { index[$0] }
        let films = items.filter { $0.kind == .movie }, series = items.filter { $0.kind == .show }
        let newest = items.sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }
        let top = contents.ranked.prefix(10).compactMap { index[$0] }
        let withArt = items.filter { $0.art != nil }
        var featured = Array(withArt.lazy.filter { !$0.isWatched }.prefix(6))
        if featured.isEmpty { featured = Array(withArt.prefix(3)) }
        var rows = [Row]()
        if items.count > 12 { rows.append(Row(title: "Recently added", items: Array(newest.prefix(20)))) }
        if !channel.shelves.isEmpty {
            let local = LibraryIndex(items)
            for shelf in channel.shelves {
                let matches = local.studios(shelf.studios)
                if !matches.isEmpty { rows.append(Row(title: shelf.title, items: matches)) }
            }
        }
        if !series.isEmpty { rows.append(Row(title: "Series", items: series)) }
        if !films.isEmpty { rows.append(Row(title: "Films", items: films)) }
        let acclaimed = items.filter { ($0.score ?? 0) >= 8 }.sorted { ($0.score ?? 0) > ($1.score ?? 0) }
        if acclaimed.count >= 5 && acclaimed.count < items.count { rows.append(Row(title: "Highly rated", items: acclaimed)) }
        let genres = Dictionary(grouping: items.flatMap { item in item.genres.map { ($0.tag, item) } }, by: \.0)
        for (name, grouped) in genres.sorted(by: { ($0.value.count, $1.key) > ($1.value.count, $0.key) }) {
            guard grouped.count >= 5 && grouped.count < items.count * 3 / 4 else { continue }
            rows.append(Row(title: name, items: grouped.map(\.1)))
            if rows.count >= 12 { break }
        }
        return Self(items: items, keys: Set(items.map(\.ratingKey)), films: films, series: series,
                    newest: newest, featured: featured, top: top, rows: rows)
    }
}

private struct MissingTitles: View {
    @Environment(\.dismiss) private var dismiss
    let entries: [ListEntry]
    @State private var query = ""

    var body: some View {
        let filtered = entries.filter { query.isEmpty || ($0.title ?? $0.imdb ?? "").localizedStandardContains(query) }
        let ids = filtered.compactMap(\.imdb)
        NavigationStack {
            List(Array(filtered.enumerated()), id: \.offset) { _, entry in
                HStack {
                    VStack(alignment: .leading) {
                        Text(entry.title ?? entry.imdb ?? "Untitled")
                        if let year = entry.year { Text(String(year)).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if let imdb = entry.imdb, let url = URL(string: "https://www.imdb.com/title/\(imdb)/") {
                        Link("IMDb", destination: url)
                    }
                }
            }
            .searchable(text: $query, prompt: "Search missing titles")
            .navigationTitle("Unmatched titles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Copy IMDb IDs") { UIPasteboard.general.string = ids.joined(separator: "\n") }.disabled(ids.isEmpty)
                }
            }
        }
    }
}
