import FoyerKit
import SwiftUI

struct PhoneHome: View {
    @Environment(AppModel.self) private var app
    @Environment(PhoneRouter.self) private var router
    @Environment(Television.self) private var tv
    @State private var scrolled = false

    private var features: [MediaItem] {
        var seen = Set<String>()
        let choices = app.hubs.flatMap(\.items).filter {
            ($0.kind == .movie || $0.kind == .show) && !$0.isWatched && $0.art != nil && seen.insert($0.titleKey ?? $0.ratingKey).inserted
        }
        return Array(choices.sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }.prefix(6))
    }

    var body: some View {
        let highlights = features
        ScrollView {
            LazyVStack(alignment:.leading, spacing: 23) {
                if !highlights.isEmpty {
                    PhoneHero(items: highlights)
                } else {
                    Color.clear.frame(height: 91)
                }
                if app.isLoadingHome && app.hubs.isEmpty {
                    ProgressView().frame(maxWidth:.infinity).padding(.vertical,72)
                }
                StillRow(title:"Continue watching", items:app.continueWatching)
                channelShelf
                if tv.library != nil {
                    Button { router.tab = .live } label: {
                        HStack(spacing: 14) {
                            Image(systemName:"antenna.radiowaves.left.and.right").font(.title3)
                            VStack(alignment:.leading) {
                                Text("Live TV").font(.headline)
                                Text(tv.source.name).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !tv.favourites.isEmpty { Label(tv.favourites.count.formatted(),systemImage:"star.fill").font(.caption).foregroundStyle(.secondary) }
                            Image(systemName:"chevron.right").font(.caption)
                        }.padding(15).background(.white.opacity(0.065),in:.rect(cornerRadius: 16))
                    }.buttonStyle(.plain).padding(.horizontal,18)
                }
                if app.canUseWatchlist {
                    PosterRow(title: "On your watchlist", items: app.watchlistInLibrary)
                }
                HubRows(hubs: app.hubs)
                if !app.isLoadingHome && app.hubs.isEmpty && app.continueWatching.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing to show yet",systemImage:"film")
                    } description: {
                        Text("Check your connection or choose a different library.")
                    } actions: {
                        Button("Try again") { Task { await app.refreshHome() } }
                        Button("Choose library") { router.tab = .library }
                    }
                }
            }.padding(.bottom, 24)
        }
        .ignoresSafeArea(edges:.top)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 75 } action: { _, new in scrolled = new }
        .overlay(alignment:.top) {
            HStack {
                Text("FOYER").font(.billing(35)).shadow(color:.black.opacity(0.25),radius:6)
                Spacer()
                if app.isIndexing { ProgressView().controlSize(.small).accessibilityLabel("Updating library") }
                AccountButton().buttonStyle(.plain).glassEffect(in:.circle)
            }.padding(.horizontal,18).padding(.vertical,5)
                .background { if scrolled { Rectangle().fill(.ultraThinMaterial).ignoresSafeArea(edges:.top) } }
                .animation(.easeInOut(duration:0.2),value:scrolled)
        }
        .toolbar(.hidden, for:.navigationBar)
        .refreshable { await app.refreshHome() }
    }

    @ViewBuilder private var channelShelf: some View {
        let channels = app.channels.filter { app.server?.provider == .kino || app.contents[$0.id]?.ratingKeys.isEmpty == false }
        if !channels.isEmpty {
            VStack(alignment:.leading,spacing: 10) {
                Button { router.tab = .channels } label: { ShelfHeading(title:"Channels") }.buttonStyle(.plain)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(channels) { channel in
                            PhoneChannelTile(channel: channel).frame(width: 152, height: 90)
                        }
                    }.scrollTargetLayout()
                }.contentMargins(.horizontal,18,for:.scrollContent).scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

struct HubRows: View {
    let hubs: [Hub]
    var quality = false
    var body: some View {
        ForEach(Array(hubs.enumerated()), id: \.offset) { _, hub in
            if hub.items.first?.kind == .episode && !quality {
                StillRow(title: hub.title, items: hub.items)
            } else {
                PosterRow(title: hub.title, items: hub.items, quality: quality, keys: hub.more ? hub.keys : [])
            }
        }
    }
}

struct ShelfPage: View {
    @Environment(AppModel.self) private var app
    let title: String
    let items: [MediaItem]
    var keys: [String] = []
    var quality = false
    @State private var extra: [MediaItem]?
    var body: some View {
        ScrollView { PosterGrid(items: extra ?? items, quality: quality).padding(.vertical, 12) }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .background(Color.house)
            .task(id: keys) {
                guard !keys.isEmpty, let server = app.personal else { return }
                do {
                    let list = try await server.items(at: keys)
                    if !list.isEmpty && !Task.isCancelled { extra = app.tidy(list) }
                } catch { if !Task.isCancelled { app.report(error) } }
            }
    }
}

struct PhoneSearch: View {
    @Environment(AppModel.self) private var app
    @Environment(PhoneRouter.self) private var router
    @Environment(Television.self) private var tv
    @State private var query = ""
    @State private var results: [Hub] = []
    @State private var busy = false
    @State private var error: String?
    @State private var stations: [LiveStation] = []
    @State private var retry = 0
    private var text: String { query.trimmingCharacters(in:.whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading, spacing:22) {
                if text.isEmpty {
                    PosterRow(title:"Recently added", items: Array(app.tidy(app.hubs.flatMap(\.items).filter { $0.kind == .movie }).prefix(18)), quality:true)
                    if !app.continueWatching.isEmpty {
                        StillRow(title:"Continue watching", items:app.continueWatching)
                    }
                } else {
                    if busy { ProgressView("Searching…").frame(maxWidth:.infinity).padding(12) }
                    if let error {
                        ContentUnavailableView {
                            Label("Search unavailable",systemImage:"wifi.exclamationmark")
                        } description: { Text(error) } actions: { Button("Try again") { retry += 1 } }
                    }
                    HubRows(hubs: results, quality:true)
                    if !stations.isEmpty {
                        Text("Live TV").font(.title3.bold()).padding(.horizontal,18)
                        ForEach(stations) { station in
                            Button {
                                router.tab = .live
                                tv.playing = station
                            } label: {
                                HStack {
                                    Text(station.number).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width:55)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(station.displayName).font(.headline)
                                        Text([station.region,station.location,station.quality].compactMap { $0 }.joined(separator:" · "))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName:"play.fill")
                                }.padding(.horizontal,18).contentShape(.rect)
                            }.buttonStyle(.plain)
                        }
                    }
                    if !busy && results.isEmpty && error == nil && stations.isEmpty { ContentUnavailableView.search(text:text) }
                }
            }.padding(.vertical,12)
        }
        .navigationTitle("Search")
        .safeAreaInset(edge:.top,spacing:0) {
            HStack(spacing: 10) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Film, series or station", text:$query)
                    .accessibilityIdentifier("library-search")
                    .autocorrectionDisabled().submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 34, height: 42)
                    }.accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal,15).frame(minHeight:48)
            .background(.white.opacity(0.09),in:.capsule)
            .padding(.horizontal,18).padding(.vertical,8)
            .background(Color.house)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.house)
        .task(id: SearchKey(query:text, attempt:retry, revision:tv.revision)) { await search() }
    }

    private struct SearchKey: Hashable { let query:String; let attempt:Int; let revision: UUID }

    private func search() async {
        let target = text
        results = []; stations = []; error = nil; busy = false
        guard !target.isEmpty, let server = app.server else { return }
        busy = true
        do {
            try await Task.sleep(for:.milliseconds(280))
            async let remote = server.search(target)
            if let library = tv.library {
                let matches = try await library.matching(target, group: nil, favourites: nil)
                try Task.checkCancellation()
                stations = matches.prefix(12).map { library.stations[$0] }
            }
            let hubs = try await remote
            try Task.checkCancellation()
            results = app.tidy(hubs)
        } catch {
            if Task.isCancelled { return }
            self.error = error.localizedDescription
        }
        if !Task.isCancelled { busy = false }
    }
}
