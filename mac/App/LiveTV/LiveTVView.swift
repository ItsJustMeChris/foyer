import FoyerKit
import SwiftUI

struct LiveTVView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @State private var editing = false
    @State private var categories = false
    @State private var grid = false
    @State private var hovered: Int?
    @FocusState private var searching: Bool
    var standalone = false
    private var store: LiveTVStore { app.liveTV }

    var body: some View {
        GeometryReader { size in
            VStack(spacing: 0) {
                header
                if let error = store.error {
                    Text(error).foregroundStyle(.orange).padding(.horizontal, 16)
                }
                if let catalogue = store.catalogue {
                    filters(catalogue)
                    if store.matches.isEmpty {
                        ContentUnavailableView {
                            Label("No stations", systemImage: "antenna.radiowaves.left.and.right")
                        } description: {
                            Text(store.tab == .favourites && store.favourites.isEmpty ? "Star a station to keep it here." : "Try another search or category.")
                        } actions: {
                            if !store.query.isEmpty || store.group != nil {
                                Button("Clear filters") { store.query = ""; store.group = nil }
                            }
                        }
                    } else if let i = store.focused, catalogue.stations.indices.contains(i) {
                        let station = catalogue.stations[i]
                        if store.tab != .guide && store.query.isEmpty {
                            TVListing(station: station, guide: catalogue.guide) { shows, now in
                                let show = shows.first { $0.start <= now }
                                if show?.image != nil {
                                    hero(station, show, now)
                                        .frame(height: min(320, max(170, size.size.height * 0.32))).clipped()
                                } else {
                                    stationHeader(station, show: show, now: now)
                                }
                            }.id(store.revision)
                        }
                        if grid && store.tab != .guide { cards(catalogue) }
                        else { directory(catalogue, width: size.size.width) }
                    }
                } else if store.loading {
                    Spacer()
                    ProgressView("Loading stations…")
                    Spacer()
                } else {
                    ContentUnavailableView {
                        Label("Live TV", systemImage: "antenna.radiowaves.left.and.right")
                    } description: {
                        Text("Connect an Xtream Codes account or an M3U playlist to watch live TV.")
                    } actions: {
                        Button(store.source == nil ? "Add IPTV source" : "Edit source") { editing = true }.buttonStyle(.primaryAction)
                    }
                }
            }
            .foregroundStyle(Color.ivory)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.house.ignoresSafeArea())
        .navigationTitle("Live TV")
        .task { store.restore() }
        .sheet(isPresented: $editing) { SourceSheet(store: store) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            if standalone {
                Button { app.route = .home } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left")
                        Text("FOYER").font(.billing(26, .black))
                    }
                }.buttonStyle(.plain)
            }
            HStack(spacing: 2) {
                ForEach(LiveTVStore.Tab.allCases, id: \.self) { tab in
                    let active = store.tab == tab
                    Button { store.tab = tab } label: {
                        Text(tab.rawValue).font(.headline)
                            .foregroundStyle(active ? Color.house : Color.ivory)
                            .padding(.horizontal, 13).frame(height: 28)
                            .background(active ? Color.ivory : .clear, in: .capsule)
                            .contentShape(.capsule)
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                }
            }.padding(3).background(.white.opacity(0.09), in: .capsule)
            Spacer()
            if store.loading { ProgressView().controlSize(.small) }
            if store.source != nil {
                Button("Refresh", systemImage: "arrow.clockwise") { store.refresh() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).help("Refresh stations and schedule").disabled(store.loading)
            }
            Button("Sources", systemImage: "slider.horizontal.3") { editing = true }.buttonStyle(.quiet)
        }.padding(.horizontal, 22).padding(.vertical, 10)
    }

    private func stationHeader(_ station: LiveStation, show: LiveProgramme?, now: Date) -> some View {
        HStack(spacing: 16) {
            TVArt(url: station.logo, placeholder: String(station.displayName.prefix(2)))
                .padding(6).frame(width: 86, height: 68).background(.white.opacity(0.055), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Circle().fill(Color(hex: "FF735B")).frame(width: 7, height: 7)
                    Text("LIVE").bold().foregroundStyle(Color(hex: "FF927B"))
                    Text(station.number).monospacedDigit()
                    if let region = station.region { Text(region) }
                    if let quality = station.quality { RegionTag(text: quality) }
                }.font(.caption)
                Text(station.displayName).font(.billing(36, .black)).lineLimit(1).minimumScaleFactor(0.68)
                if let place = station.location { Text(place).font(.headline).lineLimit(1) }
                if let show {
                    Text("\(show.title)  ·  \(max(1, Int(ceil(show.end.timeIntervalSince(now) / 60)))) min left")
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button("Watch live", systemImage: "play.fill") { play(station) }.buttonStyle(.primaryAction)
            star(station).font(.title3)
        }.padding(.horizontal, 20).padding(.vertical, 14)
            .background(LinearGradient(colors: [Color(hex: "202630"), Color(hex: "16191E")], startPoint: .leading, endPoint: .trailing), in: .rect(cornerRadius: 16))
            .padding(.horizontal, 20).padding(.bottom, 12)
            .help(station.name)
    }

    private func filters(_ catalogue: LiveCatalogue) -> some View {
        @Bindable var store = store
        let section = store.group.flatMap { store.sectionByID[$0] }
        let label = [section?.region, section?.title].compactMap { $0 }.joined(separator: "  ·  ")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { categories.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                        Text(section == nil ? "All categories" : label).font(.headline).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption)
                    }.padding(.horizontal, 12).frame(height: 34).background(.white.opacity(0.08), in: .capsule)
                }.buttonStyle(.plain).help("Browse and pin categories")
                    .popover(isPresented: $categories, arrowEdge: .bottom) { CategoryBrowser(catalogue: catalogue, store: store) }
                if section != nil {
                    Button("Clear category", systemImage: "xmark.circle.fill") { store.group = nil }.labelStyle(.iconOnly).buttonStyle(.plain)
                }
                ViewThatFits(in: .horizontal) {
                    if store.rowIndices.count != store.matches.count {
                        Text("\(store.rowIndices.count.formatted()) stations  ·  \(store.matches.count.formatted()) feeds")
                    }
                    Text("\(store.rowIndices.count.formatted()) stations")
                    Text(store.rowIndices.count.formatted())
                }.font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    .help("\(store.matches.count.formatted()) matching feeds across \(catalogue.sections.count.formatted()) available categories")
                Spacer(minLength: 0)
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                    TextField("Station, city or number", text: $store.query).textFieldStyle(.plain).focused($searching)
                    if !store.query.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { store.query = "" }.labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }.padding(.horizontal, 12).frame(minWidth: 145, maxWidth: 280, minHeight: 34)
                    .background(.white.opacity(0.075), in: .capsule)
                Menu {
                    if store.tab != .guide {
                        Picker("Layout", selection: $grid) {
                            Label("List", systemImage: "list.bullet").tag(false)
                            Label("Grid", systemImage: "square.grid.2x2").tag(true)
                        }
                    }
                    Toggle("Show each feed separately", isOn: $store.separateFeeds)
                } label: { Image(systemName: "line.3.horizontal.decrease.circle").font(.title3) }
                    .menuStyle(.borderlessButton).fixedSize().help("Layout and feeds")
            }
            if !store.pinnedGroups.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        Image(systemName: "pin.fill").foregroundStyle(.secondary)
                        ForEach(store.pinnedGroups.sorted(), id: \.self) { id in
                            if let group = store.sectionByID[id] {
                                Button { store.group = store.group == id ? nil : id } label: {
                                    Text([group.region,group.title,group.quality].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption.bold()).lineLimit(1).padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(.white.opacity(store.group == id ? 0.2 : 0.07), in: .capsule)
                                }.buttonStyle(.plain).contextMenu { Button("Unpin") { store.pinGroup(id) } }
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
            }
        }.padding(.horizontal, 20).padding(.bottom, 12)
    }

    private func directory(_ catalogue: LiveCatalogue, width: CGFloat) -> some View {
        let expanded = store.tab == .guide
        let showNext = width >= 790
        let showLater = expanded && width > 990
        let stationWidth = min(345, max(215, width * (showNext ? 0.34 : 0.41)))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Station").frame(width: stationWidth, alignment: .leading)
                Text("Feed").frame(width: 92, alignment: .leading)
                Text("On now").frame(maxWidth: .infinity, alignment: .leading)
                if showNext { Text("Up next").frame(maxWidth: .infinity, alignment: .leading) }
                if showLater { Text("Later").frame(maxWidth: .infinity, alignment: .leading) }
            }.font(.subheadline.bold()).foregroundStyle(.secondary)
                .padding(.leading, 30).padding(.trailing, 105).padding(.vertical, 8)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(store.rowIndices, id: \.self) { leader in
                        let i = store.activeFeed(leader)
                        let station = catalogue.stations[i]
                        TVListing(station: station, guide: catalogue.guide) { shows, now in
                            stationRow(catalogue, leader: leader, index: i, station: station, shows: shows,
                                       now: now, width: stationWidth, next: showNext, later: showLater)
                        }
                    }
                }.padding(.horizontal, 18).padding(.bottom, 18)
            }.id(store.revision.uuidString + (store.group ?? "") + (store.matches.first?.description ?? "empty"))
        }
    }

    @ViewBuilder
    private func feedPicker(_ catalogue: LiveCatalogue, leader: Int, index: Int) -> some View {
        if !store.separateFeeds, let feeds = store.directory.feeds[leader] {
            Menu {
                ForEach(feeds, id: \.self) { i in
                    let item = catalogue.stations[i]
                    Button {
                        store.selectFeed(i, leader: leader)
                    } label: {
                        Text((i == index ? "✓  " : "") + (item.quality ?? "Source") + "  ·  " + item.number)
                    }
                }
            } label: {
                Text("\(catalogue.stations[index].quality ?? "Feed") +\(feeds.count - 1)")
                    .font(.caption.bold()).foregroundStyle(Color(hex: "F5D5A4"))
            }.menuStyle(.borderlessButton).fixedSize()
                .help("Choose from \(feeds.count) feeds for this station")
        } else if let q = catalogue.stations[index].quality { RegionTag(text: q) }
    }

    private func stationRow(_ catalogue: LiveCatalogue, leader: Int, index: Int, station: LiveStation,
                            shows: [LiveProgramme], now: Date, width: CGFloat, next: Bool, later: Bool) -> some View {
        let current = shows.first { $0.start <= now && now < $0.end }
        let future = shows.filter { $0.start > now }
        let active = store.focused == index
        return HStack(spacing: 12) {
            Button {
                store.selection = index
                if store.tab == .guide || !store.query.isEmpty { play(station) }
            } label: {
                HStack(spacing: 10) {
                    let logo = station.logo.map { !catalogue.sharedLogos.contains($0) } ?? false
                    Text(station.number).font(.caption.monospacedDigit().bold()).foregroundStyle(Color.ivory.opacity(0.78))
                        .frame(width: 52, height: 34).background(.white.opacity(logo ? 0 : 0.055), in: .rect(cornerRadius: 7))
                    StationIdentity(station: station, section: store.sectionByID[station.group], showLogo: logo && width >= 260)
                }.frame(width: width, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain).help(station.name)
            HStack { feedPicker(catalogue, leader: leader, index: index) }.frame(width: 92, alignment: .leading)
            if shows.isEmpty {
                HStack {
                    if store.tab == .guide {
                        Text("No listings").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Button("Watch live", systemImage: "play.fill") { play(station) }
                            .buttonStyle(.plain).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.frame(maxWidth: .infinity)
            } else {
                programmeCell(current, now: now)
                if next { programmeCell(future.first) }
                if later { programmeCell(future.dropFirst().first) }
            }
            star(station)
            Button { play(station) } label: {
                Image(systemName: "play.fill").frame(width: 28, height: 28)
                    .background(.white.opacity(active || hovered == index ? 0.16 : 0.055), in: .circle)
            }.buttonStyle(.plain).accessibilityLabel("Watch \(station.name)")
        }.padding(.horizontal, 12).frame(height: store.tab == .guide ? 72 : 62)
            .background(.white.opacity(active ? 0.105 : hovered == index ? 0.08 : 0.028), in: .rect(cornerRadius: 9))
            .onHover { flag in if flag { hovered = index } else if hovered == index { hovered = nil } }
            .contextMenu {
                Button("Watch live") { play(station) }
                Button(store.favourites.contains(station.id) ? "Remove favourite" : "Add favourite") { store.toggle(station) }
                Button("Open category") { store.group = station.group }
                Button(store.pinnedGroups.contains(station.group) ? "Unpin category" : "Pin category") { store.pinGroup(station.group) }
            }
    }

    private func programmeCell(_ item: LiveProgramme?, now: Date? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let item {
                Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                HStack(spacing: 8) {
                    Text(item.start, style: .time).font(.caption).foregroundStyle(.secondary)
                    if let now {
                        ProgressView(value: now.timeIntervalSince(item.start) / item.end.timeIntervalSince(item.start))
                            .controlSize(.mini).tint(.ivory).frame(maxWidth: 85)
                    }
                }
            } else { Text("—").foregroundStyle(.tertiary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cards(_ catalogue: LiveCatalogue) -> some View {
        let indices = store.rowIndices
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 14)], spacing: 22) {
                ForEach(indices, id: \.self) { leader in
                    let i = store.activeFeed(leader)
                    let station = catalogue.stations[i]
                    TVListing(station: station, guide: catalogue.guide) { programmes, now in
                        card(catalogue, leader, station, i, programmes.first { $0.start <= now }, now)
                    }
                }
            }.padding(.horizontal, 22).padding(.bottom, 12)
        }.id(store.revision)
    }

    private func play(_ station: LiveStation) {
        store.play(station)
        openWindow(id: "live-player")
    }

    private func star(_ station: LiveStation) -> some View {
        let favourite = store.favourites.contains(station.id)
        return Button(favourite ? "Remove favourite" : "Favourite", systemImage: favourite ? "star.fill" : "star") { store.toggle(station) }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(favourite ? Color.yellow : .secondary).frame(width: 28, height: 28)
    }

    private func hero(_ station: LiveStation, _ show: LiveProgramme?, _ now: Date) -> some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [Color.house, Color(hex: "182938")], startPoint: .leading, endPoint: .trailing)
            if let image = show?.image {
                TVArt(url: image, fill: true)
                    .mask(LinearGradient(colors: [.clear, .black, .black], startPoint: .leading, endPoint: .trailing))
                    .padding(.leading, 230)
            } else {
                TVArt(url: station.logo).padding(.vertical, 35).padding(.leading, 320)
            }
            LinearGradient(colors: [Color.house.opacity(0.85), Color.house.opacity(0.3), .clear], startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [.clear, .clear, .clear, Color.house], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text("LIVE").bold()
                    Text("\(station.number)    \(station.displayName)").lineLimit(1)
                }.font(.headline)
                Text((show?.title ?? station.name).uppercased()).font(.billing(64, .black))
                    .lineLimit(1).minimumScaleFactor(0.55)
                if let show {
                    Text("\(show.start.formatted(date: .omitted, time: .shortened)) – \(show.end.formatted(date: .omitted, time: .shortened))   ·   \(Int(ceil(show.end.timeIntervalSince(now) / 60))) min left")
                    ProgressView(value: now.timeIntervalSince(show.start) / show.end.timeIntervalSince(show.start)).tint(.ivory).frame(width: 230)
                }
                HStack(spacing: 16) {
                    Button("Watch live", systemImage: "play.fill") { play(station) }.buttonStyle(.primaryAction)
                    star(station).font(.title3)
                }
            }.padding(.horizontal, 24).frame(maxWidth: 590, alignment: .leading)
        }
    }

    private func card(_ catalogue: LiveCatalogue, _ leader: Int, _ station: LiveStation, _ index: Int, _ show: LiveProgramme?, _ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { play(station) } label: {
                Color(hex: "192028").aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        if let image = show?.image {
                            TVArt(url: image, fill: true)
                        } else {
                            TVArt(url: station.logo, placeholder: station.displayName).padding(.horizontal, 28).padding(.vertical, 24)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 4) {
                            Circle().fill(.red).frame(width: 6, height: 6)
                            Text("LIVE").font(.caption2.bold())
                        }.padding(.horizontal, 7).padding(.vertical, 4).background(.black.opacity(0.55), in: .capsule).padding(8)
                    }
                    .overlay(alignment: .bottomLeading) {
                        if let show {
                            ProgressView(value: now.timeIntervalSince(show.start) / show.end.timeIntervalSince(show.start))
                                .tint(.ivory).controlSize(.small).padding(9)
                        }
                    }
                    .clipShape(.rect(cornerRadius: 10))
            }.buttonStyle(.plain).help("Watch \(station.name)").accessibilityLabel("Watch \(station.name)")
            HStack {
                Button {
                    store.selection = index
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(station.displayName).font(.system(size: 15, weight: .semibold))
                        Text(station.location ?? show?.title ?? station.number).foregroundStyle(.secondary)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }.buttonStyle(.plain).help(station.name)
                feedPicker(catalogue, leader: leader, index: index)
                star(station)
            }
        }
    }

}
