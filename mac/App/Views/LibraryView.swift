import FoyerKit
import SwiftUI

struct LibraryView: View {
    enum Tab: String, CaseIterable { case browse = "Browse", all = "All", collections = "Collections" }

    @Environment(AppModel.self) private var app
    let section: LibrarySection
    /// Remembered for each library.
    @AppStorage private var tab: Tab
    @State private var items: [MediaItem] = []
    @State private var total: Int?
    @State private var collections: [MediaItem]?
    @State private var collectionsError: String?
    @State private var genres: [FilterValue] = []
    @State private var years: [FilterValue] = []
    @State private var genre: FilterValue?
    @State private var year: FilterValue?
    @State private var unwatched = false
    @State private var sort = Sort.added
    @State private var loading = false
    @State private var error: String?

    enum Sort: String, CaseIterable {
        case added = "Recently added", title = "Title", released = "Release date", rating = "Rating", viewed = "Last watched", random = "Shuffle"
        var key: String {
            switch self {
            case .added: "addedAt:desc"
            case .title: "titleSort"
            case .released: "originallyAvailableAt:desc"
            case .rating: "audienceRating:desc"
            case .viewed: "lastViewedAt:desc"
            case .random: "random"
            }
        }
    }

    init(section: LibrarySection) {
        self.section = section
        _tab = AppStorage(wrappedValue: .all, "libraryTab.\(section.uuid ?? section.key)")
    }

    private struct Query: Hashable { var genre: String?; var year: String?; var unwatched: Bool; var sort: Sort; var server: String? }
    private var query: Query { Query(genre: genre?.key, year: year?.key, unwatched: unwatched, sort: sort, server: app.server?.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(section.title).font(.billing(44, .bold)).foregroundStyle(.white)
                    if tab == .all, let total { Text(total.formatted()).font(.billing(24)).foregroundStyle(.white.opacity(0.5)) }
                    Spacer()
                    if tab == .all { filters }
                }
                .padding(.horizontal, 32)
                switch tab {
                case .all:
                    PosterGrid(items: items) { Task { await loadMore() } }.padding(.horizontal, 32)
                    if let error { EmptyState(title: "Couldn't load this library", detail: error) }
                    else if items.isEmpty, !loading { EmptyState(title: "Nothing matches", detail: "Clear a filter to see more.") }
                case .browse: BrowseRows(section: section)
                case .collections:
                    if let collections, collections.isEmpty { EmptyState(title: "No collections", detail: "Collections you make in Plex show up here.") }
                    else if let collections { PosterGrid(items: collections).padding(.horizontal, 32) }
                    else if let collectionsError { LoadFailure(detail: collectionsError) { Task { await loadCollections() } } }
                    else { ProgressView().frame(maxWidth: .infinity).padding(.top, 160) }
                }
            }
            .padding(.vertical, 20)
        }
        .ambient(nil)
        .overlay { if tab == .all, loading, items.isEmpty { ProgressView() } }
        .toolbar { ToolbarItem(placement: .principal) { Picker("View", selection: $tab) { ForEach(Tab.allCases.filter { app.personal != nil || $0 != .collections }, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented) } }
        .navigationTitle(section.title)
        .task(id: query) { await reload() }
        .task(id: tab) { if tab == .collections, collections == nil { await loadCollections() } }
        .task {
            guard let server = app.personal else { return }
            async let g = server.filterValues(section: section.key, filter: "genre", kind: section.kind)
            async let y = server.filterValues(section: section.key, filter: "year", kind: section.kind)
            (genres, years) = ((try? await g) ?? [], (try? await y) ?? [])
        }
    }

    private var filters: some View {
        HStack(spacing: 8) {
            if app.personal != nil {
                Toggle("Unwatched", isOn: $unwatched).toggleStyle(.button)
                filterMenu("Genre", genres, $genre)
                filterMenu("Year", years, $year)
            }
            Picker("Sort", selection: $sort) { ForEach(Sort.allCases.filter { app.personal != nil || ($0 != .viewed && $0 != .random) }, id: \.self) { Text($0.rawValue) } }.labelsHidden().fixedSize()
        }
        .controlSize(.regular)
    }

    private func filterMenu(_ name: String, _ values: [FilterValue], _ selection: Binding<FilterValue?>) -> some View {
        Menu(selection.wrappedValue?.title ?? name) {
            if selection.wrappedValue != nil { Button("Any \(name.lowercased())") { selection.wrappedValue = nil }; Divider() }
            ForEach(values) { value in Button(value.title) { selection.wrappedValue = value } }
        }
        .fixedSize()
    }

    private func page(from start: Int) async throws -> MediaPage {
        var filters: [(String, String)] = []
        if let genre { filters.append(("genre", genre.key)) }
        if let year { filters.append(("year", year.key)) }
        if unwatched { filters.append((section.kind == .show ? "unwatchedLeaves" : "unwatched", "1")) }
        guard let server = app.server else { throw CancellationError() }
        return try await server.items(section: section.key, kind: section.kind, sort: sort.key, filters: filters, start: start, size: 120, includeGuids: false)
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            let page = try await page(from: 0)
            try Task.checkCancellation()
            (items, total, error) = (page.items, page.total, nil)
        } catch is CancellationError {} catch { (items, total, self.error) = ([], nil, error.localizedDescription) }
    }

    private func loadMore() async {
        // A shuffled order changes with every request, so it can't be paged.
        guard !loading, sort != .random, let total, items.count < total else { return }
        loading = true
        defer { loading = false }
        let asked = query
        if let page = try? await page(from: items.count), asked == query {
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
        }
    }

    private func loadCollections() async {
        guard let server = app.server else { return }
        collectionsError = nil
        do { collections = try await server.personal?.collections(section: section.key) ?? [] }
        catch { if !Task.isCancelled { collectionsError = error.localizedDescription } }
    }
}

/// Foyer's own rows, from the saved index so they're there at once, then the ones Plex suggests.
private struct BrowseRows: View {
    @Environment(AppModel.self) private var app
    let section: LibrarySection
    @State private var rows: [BrowseRow]?
    @State private var hubs: [Hub]?
    @State private var problem: String?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 34) {
            if let rows { ForEach(rows) { PosterShelf(title: $0.title, items: $0.items, destination: $0.all.count > $0.items.count ? .grid(title: $0.title, items: $0.all) : nil) } }
            else { waiting(app.index.items.isEmpty ? "Reading your library for the first time" : "Choosing rows") }
            if let hubs {
                ForEach(hubs) { hub in PosterShelf(title: hub.title, items: hub.items, destination: hub.more && !hub.keys.isEmpty ? .hub(title: hub.title, keys: hub.keys) : nil) }
                if hubs.isEmpty, rows?.isEmpty == true { EmptyState(title: "Nothing to browse yet", detail: "Rows appear here once \(section.title) has a few more titles. Everything it has now is under All.") }
            } else if let problem {
                if rows?.isEmpty == false {
                    HStack(spacing: 12) {
                        Text("More rows couldn't load. \(problem)").foregroundStyle(.white.opacity(0.6))
                        Button("Try Again") { Task { await load() } }
                    }
                    .padding(.horizontal, 32)
                } else if rows != nil { LoadFailure(detail: problem) { Task { await load() } } }
            } else if rows != nil { waiting("Loading more") }
        }
        .task(id: app.indexVersion) {
            // An empty index means it's still being read, unless reading has finished.
            guard !app.index.items.isEmpty || !app.isIndexing else { return }
            let picked = await Self.pick(app.index, section.key)
            if !Task.isCancelled { rows = picked }
        }
        .onChange(of: app.isIndexing) { if !app.isIndexing, rows == nil { rows = [] } }
        .task { if hubs == nil { await load() } }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 10) { ProgressView().controlSize(.small); Text(text).foregroundStyle(.white.opacity(0.6)) }.padding(.horizontal, 32).padding(.vertical, 12)
    }

    @concurrent private static func pick(_ index: LibraryIndex, _ key: String) async -> [BrowseRow] {
        BrowseRow.rows(index.items(inSection: key), day: Calendar.current.dateComponents([.day], from: .distantPast, to: .now).day ?? 0)
    }

    private func load() async {
        guard let server = app.server else { return }
        problem = nil
        do { hubs = app.tidy(try await server.sectionHubs(section.key)) }
        catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

struct LoadFailure: View {
    let detail: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            EmptyState(title: "That didn't load", detail: detail)
            Button("Try Again", action: retry).buttonStyle(.primaryAction).padding(.top, -60)
        }
        .frame(maxWidth: .infinity)
    }
}

struct PosterGridPage: View {
    let title: String
    let items: [MediaItem]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(title).font(.billing(44, .bold)).foregroundStyle(.white)
                PosterGrid(items: items)
            }
            .padding(32).frame(maxWidth: .infinity, alignment: .leading)
        }
        .ambient(nil).navigationTitle(title)
    }
}

/// Loads once, then shows a grid. Covers "see all", people and collections.
struct LoadedGrid: View {
    @Environment(AppModel.self) private var app
    let title: String
    let load: (any PersonalLibrary) async throws -> [MediaItem]
    @State private var items: [MediaItem]?

    var body: some View {
        Group {
            if let items, items.isEmpty { EmptyState(title: title, detail: "Nothing from your library here.").frame(maxHeight: .infinity).ambient(nil) }
            else if let items { PosterGridPage(title: title, items: items) }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).ambient(nil) }
        }
        .task {
            guard items == nil, let server = app.personal else { return }
            do { items = app.tidy(try await load(server)) } catch { app.report(error); items = [] }
        }
    }
}

struct HubView: View {
    let title: String
    let keys: [String]
    var body: some View { LoadedGrid(title: title) { try await $0.items(at: keys) } }
}

struct PersonView: View {
    let person: Tag
    var body: some View { LoadedGrid(title: person.tag) { server in
        guard let id = person.tagID else { return [] }
        return try await server.personItems(id)
    } }
}

struct WatchlistView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("Watchlist").font(.billing(44, .bold)).foregroundStyle(.white)
                if app.watchlist.isEmpty { EmptyState(title: "Nothing saved", detail: "Right-click any film or series and choose Add to Watchlist.") }
                PosterGrid(items: app.watchlistInLibrary)
                if !app.watchlistElsewhere.isEmpty {
                    Text("Not in your library").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    ForEach(app.watchlistElsewhere) { item in
                        HStack {
                            Text(item.title).foregroundStyle(.white)
                            Text(item.year.map(String.init) ?? "").foregroundStyle(.white.opacity(0.5))
                            Spacer()
                            Button("Remove") { Task { await app.toggleWatchlist(item) } }
                        }
                    }
                }
            }
            .padding(32).frame(maxWidth: .infinity, alignment: .leading)
        }
        .ambient(nil).navigationTitle("Watchlist")
        .task { await app.refreshWatchlist() }
    }
}

struct PlaylistsView: View {
    var body: some View { LoadedGrid(title: "Playlists") { try await $0.playlists() } }
}

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var results: [Hub] = []
    @State private var searched = ""
    @State private var searching = false
    @State private var submissions = 0

    private struct Request: Hashable { var text: String; var submissions: Int }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                SearchField(prompt: "Search \(app.server?.name ?? "")", text: $text) { submissions += 1 }
                    .shimmer(searching).padding(.horizontal, 32).accessibilityValue(searching ? "Searching" : text)
                Group {
                    ForEach(results) { hub in
                        let items = app.tidy(hub.items)
                        if items.first?.kind == .episode { Shelf(title: hub.title) { ForEach(items) { StillCard(item: $0) } } }
                        else { PosterShelf(title: hub.title, items: items) }
                    }
                    if results.isEmpty, !searched.isEmpty, !searching { EmptyState(title: "No results", detail: "Nothing in your library matches “\(searched)”.") }
                }
                .environment(\.showsQuality, true)
                .opacity(searching ? 0.45 : 1)
            }
            .padding(.vertical, 28)
            .animation(.easeOut(duration: 0.2), value: searching)
        }
        .ambient(results.first?.items.first?.colors, strength: 0.35)
        .navigationTitle("Search")
        .onAppear {
            #if DEBUG
            if let query = app.testQuery { text = query }
            #endif
        }
        .task(id: Request(text: text, submissions: submissions)) { await search() }
    }

    private func search() async {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard query.count > 1, let server = app.server else { results = []; searched = ""; searching = false; return }
        searching = true
        // Wait for a pause in typing, unless Return was pressed.
        if submissions == 0 || query == searched { try? await Task.sleep(for: .milliseconds(250)) }
        guard !Task.isCancelled else { return }
        do {
            let found = try await server.search(query)
            if !Task.isCancelled { (results, searched, searching) = (found, query, false) }
        } catch {
            // A cancelled search means a newer one is running, and it owns the shimmer.
            if !Task.isCancelled { searching = false; app.report(error) }
        }
    }
}

/// A plain, large text field that keeps the caret where it is. The stock field selects all its text
/// on focus and again on Return, which reads as "about to be replaced" while results load.
private struct SearchField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    let submit: () -> Void

    final class Field: NSTextField {
        override func selectText(_ sender: Any?) {
            super.selectText(sender)
            currentEditor()?.selectedRange = NSRange(location: stringValue.utf16.count, length: 0)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The window hands focus to the sidebar as the page appears, so ask just after.
            DispatchQueue.main.async { [weak self] in guard let self else { return }; window?.makeFirstResponder(self) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField
        init(_ parent: SearchField) { self.parent = parent }
        func controlTextDidChange(_ note: Notification) { if let field = note.object as? NSTextField { parent.text = field.stringValue } }
        @objc func submit() { parent.submit() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(), font = NSFont.systemFont(ofSize: 52, weight: .bold, width: .compressed)
        field.font = font
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.textColor = .white
        field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.3)])
        field.usesSingleLineMode = true; field.cell?.isScrollable = true; field.cell?.sendsActionOnEndEditing = false
        field.delegate = context.coordinator
        field.target = context.coordinator; field.action = #selector(Coordinator.submit)
        field.setAccessibilityLabel("Search")
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        guard field.stringValue != text else { return }
        field.stringValue = text
        field.currentEditor()?.selectedRange = NSRange(location: text.utf16.count, length: 0)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Field, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 400, height: nsView.intrinsicContentSize.height)
    }
}

private struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let active: Bool

    func body(content: Content) -> some View {
        // Always masked, so switching on and off doesn't rebuild the text field and lose focus.
        content.mask {
            TimelineView(.animation(paused: !active)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.5) / 1.5
                if !active { Rectangle() }
                else if reduceMotion { Rectangle().opacity(0.55) }
                else {
                    LinearGradient(stops: [.init(color: .black.opacity(0.32), location: 0), .init(color: .black, location: 0.5), .init(color: .black.opacity(0.32), location: 1)],
                                   startPoint: .init(x: t * 1.8 - 0.6, y: 0.3), endPoint: .init(x: t * 1.8 - 0.1, y: 0.7))
                }
            }
        }
    }
}

extension View {
    /// Light sweeping across text while its results are on the way.
    func shimmer(_ active: Bool) -> some View { modifier(Shimmer(active: active)) }
}
