import FoyerKit
import SwiftUI

struct PhoneLibrary: View {
    @Environment(AppModel.self) private var app
    @State private var filter = ""

    var body: some View {
        List {
            if app.personal != nil && filter.isEmpty {
                Section {
                    if app.canUseWatchlist {
                        NavigationLink { PhoneWatchlist() } label: { Label("Watchlist", systemImage:"bookmark") }
                    }
                    NavigationLink { PhonePlaylists() } label: { Label("Playlists", systemImage:"list.and.film") }
                }
            }
            let visible = app.sections.filter { filter.isEmpty || $0.title.localizedStandardContains(filter) }
            let films = visible.filter { $0.kind == .movie }, shows = visible.filter { $0.kind == .show }
            if !films.isEmpty { libraries("Films", items: films) }
            if !shows.isEmpty { libraries("Series", items: shows) }
            if visible.isEmpty { ContentUnavailableView.search(text:filter) }
            if app.isIndexing {
                HStack(spacing:12) { ProgressView(); Text("Updating library").font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Library")
        .searchable(text:$filter, placement:.navigationBarDrawer(displayMode:.automatic), prompt:"Filter libraries")
        .scrollContentBackground(.hidden).background(Color.house)
        .toolbar { ToolbarItem(placement:.topBarTrailing) { AccountButton() } }
        .refreshable { app.refreshIndex(); await app.refreshHome() }
    }

    private func libraries(_ title: String, items: [LibrarySection]) -> some View {
        Section(title) {
            ForEach(items) { section in
                NavigationLink { LibraryContents(section: section) } label: {
                    Label(section.title, systemImage: section.kind == .show ? "tv" : "film")
                        .padding(.vertical,6)
                }
            }
        }
    }
}

private enum SortOrder: String, CaseIterable {
    case recent = "Recently added", name = "Title", release = "Release date", top = "Rating", watched = "Last watched", random = "Shuffle"
    var key: String {
        switch self {
        case .recent: "addedAt:desc"
        case .name: "titleSort"
        case .release: "originallyAvailableAt:desc"
        case .top: "audienceRating:desc"
        case .watched: "lastViewedAt:desc"
        case .random: "random"
        }
    }
}

private struct LibraryContents: View {
    @Environment(AppModel.self) private var app
    enum Mode: String, CaseIterable { case all = "All", browse = "Browse", sets = "Collections" }
    let section: LibrarySection
    @State private var mode = Mode.all
    @State private var genre: FilterValue?
    @State private var year: FilterValue?
    @State private var unseen = false
    @State private var sort = SortOrder.recent
    @State private var genres: [FilterValue] = []
    @State private var years: [FilterValue] = []
    @State private var refresh = 0
    @State private var items: [MediaItem] = []
    @State private var offset = 0
    @State private var total = 0
    @State private var loading = false
    @State private var message: String?
    @State private var generation = UUID()
    private struct Query: Hashable {
        let mode: Mode, sort: SortOrder, unseen: Bool, genre: String?, year: String?, refresh: Int
    }
    private var query: Query { .init(mode: mode, sort: sort, unseen: unseen, genre: genre?.key, year: year?.key, refresh: refresh) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases.filter { app.personal != nil || $0 != .sets }, id: \.self) { tab in Text(tab.rawValue).tag(tab) }
                }.pickerStyle(.segmented).padding(.horizontal,18)
                if mode == .browse {
                    DiscoverRows(section: section).id(refresh)
                } else {
                    if mode == .all { filters }
                    if !items.isEmpty { PosterGrid(items: items) }
                    if let message {
                        InlineRetry(message: message) { Task { await fetch(more: !items.isEmpty) } }
                    } else if loading {
                        ProgressView().frame(maxWidth:.infinity).padding()
                    } else if items.isEmpty {
                        ContentUnavailableView(mode == .sets ? "No collections" : "No matching titles",
                                               systemImage:"film.stack", description: Text(mode == .sets ? "Collections in this library will appear here." : "Try clearing a filter."))
                    } else if mode == .all && offset < total && sort != .random {
                        ProgressView().frame(maxWidth:.infinity).padding()
                            .onAppear { Task { await fetch(more:true) } }
                    }
                }
            }.padding(.vertical,12)
        }.background(Color.house)
            .navigationTitle(section.title).navigationBarTitleDisplayMode(.inline)
            .refreshable { refresh += 1 }
            .task(id: query) {
                if mode != .browse { await fetch(more:false) }
            }
            .task {
                guard let server = app.personal else { return }
                async let g = server.filterValues(section: section.key, filter:"genre",kind:section.kind)
                async let y = server.filterValues(section: section.key, filter:"year",kind:section.kind)
                genres = (try? await g) ?? []
                years = (try? await y) ?? []
            }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing:9) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(SortOrder.allCases.filter { app.personal != nil || ($0 != .watched && $0 != .random) }, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: { Label(sort.rawValue, systemImage:"arrow.up.arrow.down") }
                if app.personal != nil {
                    filter("Genre", values:genres, binding:$genre)
                    filter("Year", values:years, binding:$year)
                    Toggle("Unwatched",isOn:$unseen).toggleStyle(.button)
                }
                if genre != nil || year != nil || unseen {
                    Button("Clear filters") { genre = nil; year = nil; unseen = false }
                }
                if total > 0 { Text(total.formatted()).monospacedDigit().foregroundStyle(.secondary) }
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline)
        }.contentMargins(.horizontal,18,for:.scrollContent).scrollIndicators(.hidden)
    }

    @ViewBuilder private func filter(_ title:String, values:[FilterValue], binding:Binding<FilterValue?>) -> some View {
        if !values.isEmpty {
            Menu {
                Picker(title, selection:binding) {
                    Text("Any " + title.lowercased()).tag(nil as FilterValue?)
                    ForEach(values) { Text($0.title).tag(Optional($0)) }
                }
            } label: { Label(binding.wrappedValue?.title ?? title, systemImage:"chevron.down") }
        }
    }

    private func fetch(more: Bool) async {
        guard let server = app.server, !more || !loading else { return }
        let requested = query, identity = UUID()
        generation = identity; loading = true; message = nil
        if !more { items = []; offset = 0; total = 0 }
        defer { if generation == identity { loading = false } }
        do {
            if requested.mode == .sets {
                let list = try await server.personal?.collections(section: section.key) ?? []
                if generation == identity && query == requested { items = list }
                return
            }
            var params: [(String,String)] = []
            if let key = requested.genre { params.append(("genre",key)) }
            if let key = requested.year { params.append(("year",key)) }
            if requested.unseen { params.append((section.kind == .show ? "unwatchedLeaves" : "unwatched","1")) }
            let page = try await server.items(section:section.key, kind:section.kind, sort:requested.sort.key,
                                              filters:params, start:offset, size:72, includeGuids:true)
            guard generation == identity, requested == query else { return }
            var known = Set(items.map(\.id))
            let batch = page.items.filter { known.insert($0.id).inserted }
            items += batch
            offset += page.items.count
            total = batch.isEmpty ? offset : page.total
        } catch { if !Task.isCancelled && generation == identity { message = error.localizedDescription } }
    }
}

private struct DiscoverRows: View {
    let section: LibrarySection
    @Environment(AppModel.self) private var app
    @State private var rows: [BrowseRow] = []
    @State private var hubs: [Hub]?
    @State private var message: String?
    @State private var reload = 0

    var body: some View {
        VStack(alignment:.leading,spacing:24) {
            ForEach(rows) { row in PosterRow(title:row.title,items:row.items,all:row.all) }
            if let hubs {
                HubRows(hubs:hubs)
                if hubs.isEmpty && rows.isEmpty && !app.isIndexing {
                    ContentUnavailableView("Nothing to browse yet", systemImage:"square.stack", description:Text("Choose All to see every title."))
                }
            } else if let message {
                InlineRetry(message:message) { reload += 1 }
            } else { ProgressView().frame(maxWidth:.infinity).padding() }
        }
        .task(id:reload) {
            guard let server = app.server else { return }
            message = nil
            do { hubs = app.tidy(try await server.sectionHubs(section.key)) }
            catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
        .task(id:app.indexVersion) {
            let fresh = await Self.browse(app.index, key:section.key)
            if !Task.isCancelled { rows = fresh }
        }
    }

    @concurrent private static func browse(_ index:LibraryIndex, key:String) async -> [BrowseRow] {
        BrowseRow.rows(index.items(inSection:key),day:Int(Date.now.timeIntervalSince1970 / 86400))
    }
}

struct ItemDestination: View {
    let item: MediaItem
    var body: some View {
        switch item.kind {
        case .playlist, .collection, .season, .person: MediaGroup(item:item)
        default: TitleDetail(item:item)
        }
    }
}

private struct MediaGroup: View {
    let item: MediaItem
    @Environment(AppModel.self) private var app
    @Environment(PhoneRouter.self) private var router
    @State private var items: [MediaItem] = []
    @State private var message: String?
    @State private var loaded = false
    @State private var retry = 0
    private var queue: [MediaItem] { items.filter(\.isPlayable) }
    var body: some View {
        ScrollView {
            LazyVStack(spacing:18) {
                if let message { InlineRetry(message:message) { retry += 1 } }
                else if !loaded { ProgressView().padding(48) }
                else if items.isEmpty { ContentUnavailableView("Nothing here yet",systemImage:"rectangle.stack") }
                else {
                    if !queue.isEmpty {
                        HStack {
                            Button { start(queue) } label: { Label("Play all",systemImage:"play.fill") }
                            Button { start(queue.shuffled()) } label: { Label("Shuffle",systemImage:"shuffle") }
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                    if item.kind == .playlist || item.kind == .season {
                        ForEach(items) { entry in
                            NavigationLink { ItemDestination(item:entry) } label: {
                                HStack(spacing:12) {
                                    PhoneArtwork(path:entry.still,width:420,height:236).frame(width:120,height:68).clipShape(.rect(cornerRadius:8))
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(entry.displayTitle).font(.headline).lineLimit(2)
                                        Text(entry.displaySubtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                    Spacer()
                                    Image(systemName:"chevron.right").font(.caption)
                                }.padding(.horizontal,18).contentShape(.rect)
                            }.buttonStyle(.plain)
                        }
                    } else { PosterGrid(items:items) }
                }
            }.padding(.vertical,16)
        }.navigationTitle(item.title).navigationBarTitleDisplayMode(.inline).background(Color.house)
            .task(id:retry) {
                guard let server = app.server else { return }
                message = nil
                do {
                    switch item.kind {
                    case .collection: items = try await server.personal?.collectionItems(item.ratingKey) ?? []
                    case .playlist: items = try await server.personal?.playlistItems(item.ratingKey) ?? []
                    case .person: items = try await server.personal?.personItems(item.ratingKey) ?? []
                    default: items = try await server.children(item.ratingKey)
                    }
                    loaded = true
                } catch { if !Task.isCancelled { message = error.localizedDescription } }
            }
    }
    private func start(_ queue:[MediaItem]) {
        if let first = queue.first { router.play(first, queue: Array(queue.dropFirst())) }
    }
}

struct InlineRetry: View {
    let message: String
    let action: () -> Void
    var body: some View {
        VStack(spacing:13) {
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Try again",action:action).buttonStyle(.bordered)
        }.frame(maxWidth:.infinity).padding()
    }
}

private struct PhoneWatchlist: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading, spacing:22) {
                let owned = app.watchlistInLibrary, missing = app.watchlistElsewhere
                if app.watchlist.isEmpty { ContentUnavailableView("Your watchlist is empty",systemImage:"bookmark",description:Text("Bookmark a film or series to add it here.")) }
                if !owned.isEmpty { PosterGrid(items:owned) }
                if !missing.isEmpty && !app.isIndexing {
                    Text("Not in your library").font(.headline).padding(.horizontal,18)
                    ForEach(missing) { item in
                        HStack {
                            Text(item.displayTitle).lineLimit(2)
                            Spacer()
                            Button("Remove",systemImage:"bookmark.slash") { Task { await app.toggleWatchlist(item) } }
                                .labelStyle(.iconOnly).frame(width:44,height:44)
                        }.padding(.horizontal,18)
                    }
                } else if app.isIndexing && owned.isEmpty { ProgressView("Matching your library").frame(maxWidth:.infinity) }
            }.padding(.vertical,16)
        }.navigationTitle("Watchlist").background(Color.house)
            .refreshable { await app.refreshWatchlist() }
    }
}

private struct PhonePlaylists: View {
    @Environment(AppModel.self) private var app
    @State private var playlists: [MediaItem]?
    @State private var error: String?
    var body: some View {
        ScrollView {
            if let playlists, !playlists.isEmpty { PosterGrid(items:playlists).padding(.vertical,16) }
            else if let error { InlineRetry(message:error) { Task { await load() } } }
            else if playlists == nil { ProgressView().padding(44) }
            else { ContentUnavailableView("No playlists",systemImage:"list.and.film", description:Text("Choose Add to playlist on a title to create one.")) }
        }.navigationTitle("Playlists").background(Color.house)
            .task { await load() }.refreshable { await load() }
    }
    private func load() async {
        error = nil
        do { playlists = try await app.personal?.playlists() ?? [] }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

struct PlaylistPicker: View {
    let item: MediaItem
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var lists: [MediaItem]?
    @State private var error: String?
    @State private var working = false
    var body: some View {
        NavigationStack {
            Form {
                Section("New playlist") {
                    TextField("Name",text:$title)
                    Button("Create and add") { Task { await add(nil) } }
                        .disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || working)
                }
                if let error { Text(error).foregroundStyle(.red) }
                if let lists, !lists.isEmpty {
                    Section("Add to an existing playlist") {
                        ForEach(lists) { list in
                            Button(list.title) { Task { await add(list) } }.disabled(working)
                        }
                    }
                } else if lists == nil && error == nil { ProgressView() }
            }.navigationTitle("Add to playlist").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
                .task {
                    do { lists = try await app.personal?.playlists() ?? [] }
                    catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                }
        }
    }
    private func add(_ list: MediaItem?) async {
        guard !working, let server = app.personal else { return }
        working = true
        defer { working = false }
        do {
            if let list { try await server.addToPlaylist(list.ratingKey, ratingKeys:[item.ratingKey]) }
            else { try await server.createPlaylist(title:title.trimmingCharacters(in:.whitespacesAndNewlines), ratingKeys:[item.ratingKey]) }
            dismiss()
            app.show("Added to " + (list?.title ?? title))
        } catch { self.error = error.localizedDescription }
    }
}
