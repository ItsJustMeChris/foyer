import FoyerKit
import SwiftUI

struct LiveTVView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @State private var editing = false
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
                    if store.tab != .guide, let i = store.selection ?? store.matches.first, catalogue.stations.indices.contains(i) {
                        let station = catalogue.stations[i]
                        TVListing(station: station, guide: catalogue.guide) { shows, now in
                            hero(station, shows.first(where: { $0.start <= now }), now)
                        }
                        .frame(height: min(390, max(210, size.size.height * 0.41))).clipped().id(store.revision)
                    }
                    filters(catalogue)
                    if store.matches.isEmpty {
                        ContentUnavailableView("No stations", systemImage: "antenna.radiowaves.left.and.right",
                                               description: Text(store.tab == .favourites && store.favourites.isEmpty ? "Star a station to keep it here." : "Try another search or category."))
                    } else if store.tab == .guide {
                        guide(catalogue)
                    } else {
                        cards(catalogue)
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

    private func filters(_ catalogue: LiveCatalogue) -> some View {
        @Bindable var store = store
        return HStack(spacing: 12) {
            Text(store.source?.name ?? "Live TV").font(.system(size: 19, weight: .bold)).lineLimit(1)
            Text(store.matches.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Picker("Category", selection: $store.group) {
                Text("All categories").tag(nil as String?)
                ForEach(catalogue.groups, id: \.self) { group in Text(group).tag(Optional(group)) }
            }.labelsHidden().frame(maxWidth: 185)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                TextField("Search stations", text: $store.query).textFieldStyle(.plain)
                if !store.query.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { store.query = "" }.labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }.padding(8).frame(maxWidth: 250).background(.white.opacity(0.07), in: .capsule)
        }.padding(.horizontal, 22).padding(.vertical, 14)
    }

    private func guide(_ catalogue: LiveCatalogue) -> some View {
        let indices = store.matches
        return VStack(spacing: 6) {
            HStack {
                Text("Station").frame(width: 208, alignment: .leading)
                ForEach(["Now", "Next", "Later"], id: \.self) { item in
                    Text(item).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(.leading, 22).padding(.trailing, 92).padding(.bottom, 4).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(indices, id: \.self) { i in
                        let station = catalogue.stations[i]
                        TVListing(station: station, guide: catalogue.guide) { programmes, now in
                            row(station, programmes, now)
                        }
                    }
                }.padding(.horizontal, 12)
            }.id(store.revision)
        }
    }

    private func cards(_ catalogue: LiveCatalogue) -> some View {
        let indices = store.matches
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 14)], spacing: 22) {
                ForEach(indices, id: \.self) { i in
                    let station = catalogue.stations[i]
                    TVListing(station: station, guide: catalogue.guide) { programmes, now in
                        card(station, i, programmes.first { $0.start <= now }, now)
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
                    Text("\(station.number)    \(station.name)").lineLimit(1)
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

    private func card(_ station: LiveStation, _ index: Int, _ show: LiveProgramme?, _ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { play(station) } label: {
                Color(hex: "192028").aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        if let image = show?.image {
                            TVArt(url: image, fill: true)
                        } else {
                            TVArt(url: station.logo, placeholder: station.name).padding(.horizontal, 28).padding(.vertical, 24)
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
                        Text(show?.title ?? station.name).font(.system(size: 15, weight: .semibold))
                        Text("\(station.number)   \(show == nil ? station.group : station.name)").foregroundStyle(.secondary)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }.buttonStyle(.plain).help("Show details")
                star(station)
            }
        }
    }

    private func row(_ station: LiveStation, _ programmes: [LiveProgramme], _ now: Date) -> some View {
        let current = programmes.first { $0.start <= now }
        let future = programmes.filter { $0.start > now }
        return HStack(spacing: 8) {
            Button { play(station) } label: {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Text(station.number).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                        TVArt(url: station.logo).frame(width: 38, height: 36)
                        Text(station.name).font(.headline).lineLimit(2)
                    }.frame(width: 208, alignment: .leading)
                    programmeCell(current)
                    programmeCell(future.first)
                    programmeCell(future.dropFirst().first)
                }.contentShape(.rect)
            }.buttonStyle(.plain)
            star(station)
            Button("Watch \(station.name)", systemImage: "play.fill") { play(station) }
                .labelStyle(.iconOnly).buttonStyle(.plain).frame(width: 28)
        }
        .padding(.horizontal, 10).frame(height: 60)
        .background(.white.opacity(0.05), in: .rect(cornerRadius: 8))
        .help(station.name)
    }

    private func programmeCell(_ item: LiveProgramme?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let item {
                Text(item.start, style: .time).font(.caption).foregroundStyle(.secondary)
                Text(item.title).lineLimit(2)
            } else { Text("—").foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
