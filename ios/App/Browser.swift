import SwiftUI

private enum SectionChoice: String, CaseIterable { case live = "On now", guide = "Guide", saved = "Favourites" }
private struct Selection: Equatable {
    var query: String
    var group: String?
    var favourites: Set<String>?
}

struct Browser: View {
    @Environment(Television.self) private var tv
    let library: LiveCatalogue
    @State private var tab = SectionChoice.live
    @State private var query = ""
    @State private var group: String?
    @State private var choosingGroup = false
    @State private var results: [Int]?
    @FocusState private var searching: Bool

    var body: some View {
        let filter = Selection(query: query, group: group, favourites: tab == .saved ? tv.favourites : nil)
        ScrollViewReader { scroll in
            List {
                header.id("top").listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                if let results {
                    if results.isEmpty {
                        ContentUnavailableView(tab == .saved ? "No matching favourites" : "No matching stations",
                            systemImage: tab == .saved ? "star" : "magnifyingglass",
                            description: Text(tab == .saved ? "Star a station or change your filters." : "Try another name, number or group."))
                            .listRowBackground(Color.clear)
                    }
                    // One top-level row per ID keeps List's lazy cell reuse effective on large imports.
                    ForEach(results.dropFirst(featured == nil ? 0 : 1), id: \.self) { i in
                        StationRow(station: library.stations[i], guide: library.guide, expanded: tab == .guide)
                            .listRowInsets(EdgeInsets(top: 5, leading: 18, bottom: 5, trailing: 8))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { searchBar }
            .task(id: filter) {
                do {
                    if !filter.query.isEmpty { try await Task.sleep(for: .milliseconds(180)) }
                    let found = try await library.matching(filter.query, group: filter.group, favourites: filter.favourites)
                    try Task.checkCancellation()
                    results = found
                    scroll.scrollTo("top", anchor: .top)
                } catch { /* Superseded by another search. */ }
            }
            .onChange(of: tab) { scroll.scrollTo("top", anchor: .top) }
            .sheet(isPresented: $choosingGroup) { GroupPicker(groups: library.groups, selected: $group) }
        }
        .foregroundStyle(Color.ivory)
    }

    private var featured: LiveStation? {
        guard tab == .live, query.isEmpty, let first = results?.first else { return nil }
        return library.stations[first]
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("LIVE TV").font(.billing(38))
                    Spacer()
                    Button { tv.error = nil; tv.showSources = true } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).glassEffect().accessibilityLabel("IPTV source")
                }.zIndex(1)
                HStack(spacing: 0) {
                    ForEach(SectionChoice.allCases, id: \.self) { section in
                        Button { tab = section } label: {
                            Text(section.rawValue).font(.subheadline.weight(.semibold))
                                .foregroundStyle(tab == section ? Color.house : Color.ivory)
                                .frame(maxWidth: .infinity, minHeight: 41)
                                .background(tab == section ? Color.ivory : Color.clear, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(tab == section ? .isSelected : [])
                    }
                }.padding(3).glassEffect().zIndex(1)
                if let station = featured {
                    GuideData(guide: library.guide, station: station) { schedule in
                        VStack(alignment: .leading, spacing: 7) {
                            Spacer(minLength: 116)
                            HStack {
                                Circle().fill(.red).frame(width: 8, height: 8)
                                Text("LIVE").bold()
                                Text(station.number)
                                Text(station.name.uppercased()).lineLimit(1)
                            }.font(.subheadline)
                            Text((schedule.now?.title ?? station.name).uppercased())
                                .font(.billing(46)).lineLimit(2).minimumScaleFactor(0.72)
                            Text(schedule.now == nil ? station.group : schedule.remaining).font(.subheadline)
                            HStack(spacing: 14) {
                                Button { tv.playing = station } label: {
                                    Label("Watch live", systemImage: "play.fill").font(.headline)
                                        .frame(maxWidth: .infinity, minHeight: 46).background(Color.ivory, in: Capsule())
                                        .foregroundStyle(Color.house)
                                }.buttonStyle(.plain)
                                FavouriteButton(station: station).glassEffect()
                            }.padding(.top, 8)
                        }
                        .background {
                            StationArt(station: station, image: schedule.now?.image, wide: true)
                                .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.52), location: 0),
                                    .init(color: .clear, location: 0.4), .init(color: .house, location: 0.94)],
                                    startPoint: .top, endPoint: .bottom))
                                .padding(.horizontal, -18).padding(.top, -130).allowsHitTesting(false)
                        }
                    }.id(station.id)
                }
            }.padding(.horizontal, 18)
            if let results, results.count > (featured == nil ? 0 : 1) {
                HStack {
                    Text(group ?? tab.rawValue).font(.title3.bold()).lineLimit(1)
                    Spacer()
                    Text("\(results.count.formatted()) stations").font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, 18)
            }
        }.padding(.top, 8).padding(.bottom, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Find a station", text: $query).focused($searching)
                    .autocorrectionDisabled().submitLabel(.search)
                if !query.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { query = "" }.labelStyle(.iconOnly)
                }
            }.frame(minHeight: 50).padding(.horizontal, 18).glassEffect()
            Button {
                searching = false
                choosingGroup = true
            } label: {
                Image(systemName: group == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    .font(.title2).frame(width: 50, height: 50)
            }.glassEffect().accessibilityLabel("Filter by group")
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background {
            LinearGradient(colors: [.clear, .house, .house], startPoint: .top, endPoint: .bottom)
                .padding(.top, -18).ignoresSafeArea(edges: .bottom)
        }
    }
}

private struct StationRow: View {
    @Environment(Television.self) private var tv
    let station: LiveStation
    let guide: LiveGuide
    let expanded: Bool
    var body: some View {
        GuideData(guide: guide, station: station) { schedule in
            HStack(spacing: 4) {
                Button {
                    tv.playing = station
                } label: {
                    HStack(spacing: 12) {
                        StationArt(station: station, image: schedule.now?.image)
                            .frame(width: expanded ? 82 : 130, height: expanded ? 55 : 74)
                            .overlay(alignment: .bottom) {
                                if let now = schedule.now {
                                    ProgressView(value: schedule.date.timeIntervalSince(now.start) / now.end.timeIntervalSince(now.start))
                                        .tint(.ivory).padding(7)
                                }
                            }
                            .clipShape(.rect(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(schedule.now?.title ?? station.name).font(.headline).lineLimit(2)
                            Text("\(station.number)   \(schedule.now == nil ? station.group : station.name)")
                                .foregroundStyle(.secondary).font(.subheadline).lineLimit(1)
                            if expanded {
                                if let next = schedule.later.first {
                                    Text("\(next.start, style: .time)   \(next.title)").lineLimit(2).font(.caption)
                                } else { Text("No upcoming listings").font(.caption).foregroundStyle(.secondary) }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                FavouriteButton(station: station)
            }
        }
    }
}

private struct GroupPicker: View {
    let groups: [String]
    @Binding var selected: String?
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List {
                choice(nil)
                ForEach(groups.filter { query.isEmpty || $0.localizedStandardContains(query) }, id: \.self) { choice($0) }
            }
            .navigationTitle("Station groups")
            .searchable(text: $query, prompt: "Find a group")
            .toolbar { Button("Cancel") { dismiss() } }
        }
    }
    private func choice(_ group: String?) -> some View {
        Button { selected = group; dismiss() } label: {
            HStack {
                Text(group ?? "All stations")
                Spacer()
                if group == selected { Image(systemName: "checkmark") }
            }
        }
    }
}
