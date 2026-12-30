import FoyerKit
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
                        let station = library.stations[i]
                        GuideData(guide: library.guide, station: station) { schedule in
                            StationRow(station: station, schedule: schedule, expanded: tab == .guide)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 4, trailing: 8))
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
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
            .onChange(of: group) { query = "" }
            .sheet(isPresented: $choosingGroup) {
                GroupPicker(groups: library.sections, count: library.stations.count, selected: $group)
            }
        }
        .foregroundStyle(Color.ivory)
    }

    private var featured: LiveStation? {
        guard tab == .live, query.isEmpty, let first = results?.first else { return nil }
        return library.stations[first]
    }

    private func chooseGroup() {
        searching = false
        choosingGroup = true
    }

    private var header: some View {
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
                    if let show = schedule.now, let image = show.image, image != station.logo {
                        Feature(station: station, show: show, image: image, remaining: schedule.remaining)
                        scope
                    } else {
                        scope
                        StationRow(station: station, schedule: schedule, expanded: false)
                            .padding(.trailing, -10)
                    }
                }.id(station.id)
            } else { scope }
        }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 4)
    }

    private var scope: some View {
        HStack(spacing: 8) {
            Button(action: chooseGroup) {
                HStack(spacing: 6) {
                    if let group, let section = tv.sections[group] {
                        if let region = section.region { Text(region).font(.caption.bold()).foregroundStyle(.secondary) }
                        Text(section.title)
                        if let quality = section.quality { QualityLabel(text: quality) }
                    } else {
                        Text("All groups")
                    }
                    Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                }.font(.headline).lineLimit(1).frame(minHeight: 36)
            }.buttonStyle(.plain)
            Spacer(minLength: 0)
            if let results {
                Text(results.count == 1 ? "1 station" : "\(results.count.formatted()) stations")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Search stations", text: $query).focused($searching)
                    .autocorrectionDisabled().submitLabel(.search)
                if !query.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { query = "" }.labelStyle(.iconOnly)
                }
            }.frame(minHeight: 50).padding(.horizontal, 16).glassEffect()
            Button(action: chooseGroup) {
                HStack(spacing: 6) {
                    Image(systemName: group == nil ? "square.grid.2x2" : "square.grid.2x2.fill")
                    Text("Groups").font(.subheadline.weight(.semibold))
                }.frame(minHeight: 50).padding(.horizontal, 14)
            }.glassEffect()
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background {
            LinearGradient(colors: [.clear, .house, .house], startPoint: .top, endPoint: .bottom)
                .padding(.top, -18).ignoresSafeArea(edges: .bottom)
        }
    }
}

private struct Feature: View {
    @Environment(Television.self) private var tv
    let station: LiveStation
    let show: LiveProgramme
    let image: URL
    let remaining: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Spacer(minLength: 112)
            HStack {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("LIVE").bold()
                Text(station.number)
                Text(station.displayName.uppercased()).lineLimit(2)
                if let quality = station.quality { QualityLabel(text: quality) }
            }.font(.subheadline)
            if let place = station.place { Text(place).font(.caption.bold()) }
            Text(show.title.uppercased()).font(.billing(46)).lineLimit(2).minimumScaleFactor(0.72)
            Text(remaining).font(.subheadline)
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
            StationArt(station: station, image: image, wide: true)
                .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.52), location: 0),
                    .init(color: .clear, location: 0.4), .init(color: .house, location: 0.94)],
                    startPoint: .top, endPoint: .bottom))
                .padding(.horizontal, -18).padding(.top, -130).allowsHitTesting(false)
        }
    }
}

extension LiveStation {
    var place: String? {
        let place = [region, location].compactMap { $0 }.joined(separator: " · ")
        return place.isEmpty ? nil : place
    }
}

private struct QualityLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.caption2.weight(.bold)).lineLimit(1)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.35)))
    }
}

private struct StationRow: View {
    @Environment(Television.self) private var tv
    let station: LiveStation
    let schedule: Schedule
    let expanded: Bool

    var body: some View {
        HStack(spacing: 4) {
            Button { tv.playing = station } label: {
                HStack(spacing: 12) {
                    if let image = schedule.now?.image, image != station.logo {
                        StationArt(station: station, image: image)
                            .frame(width: expanded ? 82 : 112, height: expanded ? 55 : 66)
                            .overlay(alignment: .bottom) {
                                if let now = schedule.now {
                                    ProgressView(value: schedule.date.timeIntervalSince(now.start) / now.end.timeIntervalSince(now.start))
                                        .tint(.ivory).padding(7)
                                }
                            }
                            .clipShape(.rect(cornerRadius: 10))
                    } else {
                        // Large provider packages often reuse a single network logo for every affiliate.
                        // Number and region stay distinct, even without an EPG or station artwork.
                        VStack(spacing: 3) {
                            if let region = station.region { Text(region).font(.caption.bold()) }
                            Text(station.number).font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                        }.lineLimit(1).minimumScaleFactor(0.6).frame(width: 56, height: 50)
                            .background(.white.opacity(0.07), in: .rect(cornerRadius: 9))
                    }
                    details
                }.frame(minHeight: 54).contentShape(Rectangle())
            }.buttonStyle(.plain)
            FavouriteButton(station: station)
        }
    }

    private var details: some View {
        let art = schedule.now?.image != nil && schedule.now?.image != station.logo
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(station.displayName).font(.headline).lineLimit(2)
                if let quality = station.quality { QualityLabel(text: quality).layoutPriority(1) }
            }
            if art {
                Text([station.number, station.place].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else if let location = station.location {
                Text(location).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            if let now = schedule.now {
                Text(now.title).font(.subheadline).lineLimit(2)
            } else if !expanded, station.location == nil {
                Text(tv.sections[station.group]?.title ?? station.group).font(.subheadline)
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            if expanded {
                if let next = schedule.later.first {
                    Text("\(next.start, style: .time)   \(next.title)").lineLimit(2).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(schedule.now == nil ? "No guide available" : "No upcoming listings")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct GroupPicker: View {
    let groups: [LiveSection]
    let count: Int
    @Binding var selected: String?
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var region: String?

    private var regions: [String] {
        let totals = Dictionary(grouping: groups.compactMap(\.region), by: { $0 }).mapValues(\.count)
        return totals.keys.sorted {
            totals[$0] == totals[$1] ? $0 < $1 : totals[$0, default: 0] > totals[$1, default: 0]
        }
    }

    var body: some View {
        let matches = groups.filter { group in
            (region == nil || region == group.region) && (query.isEmpty || group.matches(query))
        }
        let countries = regions
        NavigationStack {
            VStack(spacing: 0) {
                if !countries.isEmpty {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 8) {
                            filter(nil)
                            ForEach(countries, id: \.self) { filter($0) }
                        }.padding(.horizontal, 18)
                    }
                    .scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                }
                List {
                    if query.isEmpty { choice(nil) }
                    Section(matches.count == 1 ? "1 group" : "\(matches.count.formatted()) groups") {
                        ForEach(matches) { group in choice(group) }
                    }
                    if matches.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollContentBackground(.hidden)
                .listStyle(.plain)
            }
            .background(Color.house.ignoresSafeArea())
            .navigationTitle("Station groups").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search names and regions")
            .toolbar { Button("Close") { dismiss() } }
        }
    }

    private func filter(_ code: String?) -> some View {
        Button { region = code } label: {
            Text(code ?? "All regions").font(.subheadline.bold()).lineLimit(1)
                .foregroundStyle(region == code ? Color.house : Color.ivory)
                .padding(.horizontal, 15).frame(minHeight: 38)
                .background(region == code ? Color.ivory : .white.opacity(0.09), in: Capsule())
        }.accessibilityAddTraits(region == code ? .isSelected : [])
    }

    private func choice(_ group: LiveSection?) -> some View {
        Button { selected = group?.id; dismiss() } label: {
            HStack(spacing: 12) {
                if let code = group?.region {
                    Text(code).font(.caption.bold()).frame(minWidth: 30)
                        .padding(.horizontal, 6).padding(.vertical, 5)
                        .background(.white.opacity(0.09), in: .rect(cornerRadius: 6))
                }
                Text(group?.title ?? "All stations").font(.headline).lineLimit(3)
                if let quality = group?.quality { QualityLabel(text: quality) }
                Spacer(minLength: 0)
                Text((group?.count ?? count).formatted()).font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary).fixedSize()
                if group?.id == selected { Image(systemName: "checkmark") }
            }.frame(minHeight: 38)
        }.listRowBackground(Color.clear)
    }
}
