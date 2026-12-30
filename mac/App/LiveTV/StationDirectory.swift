import FoyerKit
import SwiftUI

/// The raw provider string stays the key even when two categories clean up to
/// the same title. Pins are scoped to the current source.
struct CategoryBrowser: View {
    let catalogue: LiveCatalogue
    @Bindable var store: LiveTVStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var region: String?
    @FocusState private var focused: Bool
    @State private var pinnedOnly = false

    private var regions: [String] { Array(Set(catalogue.sections.compactMap(\.region))).sorted() }
    private var sections: [LiveSection] {
        catalogue.sections.filter {
            (!pinnedOnly || store.pinnedGroups.contains($0.id)) &&
            (region == nil || $0.region == region) && $0.matches(search)
        }
    }

    var body: some View {
        let results = sections
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a category or country code", text: $search)
                    .textFieldStyle(.plain).font(.body).focused($focused)
                    .onSubmit { if let first = results.first { choose(first.id) } }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        scope("All regions", icon: "globe", selected: region == nil && !pinnedOnly) { region = nil; pinnedOnly = false }
                        scope("Pinned", icon: "pin", selected: pinnedOnly) { region = nil; pinnedOnly = true }
                        Divider().padding(.vertical, 5)
                        ForEach(regions, id: \.self) { id in
                            let country = Locale.current.localizedString(forRegionCode: id)
                            scope(id, icon: nil, selected: region == id, detail: country) { region = id; pinnedOnly = false }
                        }
                    }.padding(8)
                }.frame(width: 176).background(.black.opacity(0.15))
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Button { choose(nil) } label: {
                        HStack {
                            Label("All stations", systemImage: "antenna.radiowaves.left.and.right").bold()
                            Spacer()
                            Text(catalogue.stations.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                            if store.group == nil { Image(systemName: "checkmark") }
                        }.padding(.horizontal, 12).frame(height: 36).contentShape(.rect)
                    }.buttonStyle(.plain)
                    Divider()
                    if results.isEmpty {
                        ContentUnavailableView(pinnedOnly ? "No pinned categories" : "No matching categories",
                                               systemImage: pinnedOnly ? "pin" : "magnifyingglass",
                                               description: Text(pinnedOnly ? "Pin a group to keep it handy." : "Try another name or region."))
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(results) { item in
                                    let pinned = store.pinnedGroups.contains(item.id)
                                    HStack(spacing: 4) {
                                        Button { choose(item.id) } label: {
                                            HStack(spacing: 8) {
                                                if let code = item.region { RegionTag(text: code) }
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.title).font(.headline).lineLimit(2)
                                                    if let quality = item.quality { Text(quality).font(.caption).foregroundStyle(.secondary) }
                                                }
                                                Spacer()
                                                Text(item.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                                            }.padding(.leading, 10).frame(minHeight: 40).contentShape(.rect)
                                        }.buttonStyle(.plain).help(item.id)
                                        Button { store.pinGroup(item.id) } label: {
                                            Image(systemName: pinned ? "pin.fill" : "pin")
                                                .foregroundStyle(pinned ? Color.yellow : Color.secondary)
                                                .frame(width: 29, height: 34).contentShape(.rect)
                                        }.buttonStyle(.plain).help(pinned ? "Unpin category" : "Pin category")
                                    }.padding(.vertical, 2)
                                        .background(.white.opacity(store.group == item.id ? 0.15 : 0.035), in: .rect(cornerRadius: 8))
                                }
                            }
                        }.id("\(pinnedOnly)-\(region ?? "")-\(search)")
                    }
                }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }.frame(width: 556, height: 430).onAppear { focused = true }
    }

    private func scope(_ title: String, icon: String?, selected: Bool, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon) }
                Text(title).font(.headline)
                if let detail { Text(detail).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
            }.padding(.horizontal, 9).frame(height: 32).contentShape(.rect)
                .background(.white.opacity(selected ? 0.14 : 0), in: .rect(cornerRadius: 7))
        }.buttonStyle(.plain)
    }

    private func choose(_ group: String?) {
        store.group = group
        dismiss()
    }
}

struct RegionTag: View {
    let text: String
    var body: some View {
        let tint = ["4K","UHD","8K"].contains(text) ? Color(hex: "F5D5A4") : Color(hex: "BCD3DD")
        Text(text).font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(tint).padding(.horizontal, 6).frame(minHeight: 19)
            .background(tint.opacity(0.09), in: .rect(cornerRadius: 4))
    }
}

struct StationIdentity: View {
    let station: LiveStation
    let section: LiveSection?
    let showLogo: Bool
    var body: some View {
        HStack(spacing: 10) {
            if showLogo {
                TVArt(url: station.logo, placeholder: String(station.displayName.prefix(2)))
                    .padding(4).frame(width: 52, height: 40)
                    .background(.white.opacity(0.05), in: .rect(cornerRadius: 7)).clipped()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(station.displayName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                HStack(spacing: 6) {
                    if let region = station.region ?? section?.region { Text(region).bold().foregroundStyle(Color(hex: "B0C8D9")) }
                    Text(station.location ?? section?.title ?? station.group).lineLimit(1)
                }.font(.caption).foregroundStyle(station.location == nil ? Color.secondary : Color.ivory.opacity(0.85))
            }
        }
    }
}
