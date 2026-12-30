import FoyerKit
import SwiftUI
import ImageIO

/// Downsample before rendering. Keep provider URLs out of the persistent URL cache.
struct StationArt: View {
    let station: LiveStation
    let image: URL?
    var wide = false
    @State private var picture: UIImage?
    private var url: URL? { image ?? station.logo }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.24), Color(white: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let picture {
                if image == nil {
                    Image(uiImage: picture).resizable().scaledToFit().padding(wide ? 48 : 9)
                } else {
                    Color.clear.overlay(alignment: wide ? .trailing : .center) { Image(uiImage: picture).resizable().scaledToFill() }.clipped()
                }
            } else {
                Image(systemName: "antenna.radiowaves.left.and.right").font(.title2).foregroundStyle(.secondary)
            }
        }
        .task(id: url) {
            picture = nil
            guard let url else { return }
            let size = wide ? 1200 : 340
            let key = "\(size)\(url.absoluteString)" as NSString
            if let hit = Self.cache.object(forKey: key) { picture = hit; return }
            do {
                try await Task.sleep(for: .milliseconds(100))
                let loaded = try await Self.thumbnail(url, size: size)
                try Task.checkCancellation()
                Self.cache.setObject(loaded, forKey: key, cost: Int(loaded.size.width * loaded.size.height * 4))
                picture = loaded
            } catch { /* Retain the station glyph if artwork is missing. */ }
        }
        .accessibilityHidden(true)
    }

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 24 << 20
        cache.countLimit = 96
        return cache
    }()

    @concurrent private static func thumbnail(_ url: URL, size: Int) async throws -> UIImage {
        let bytes = try await LiveNetwork.read(url, maxMB: 6)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true]
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw LiveError.invalid }
        return UIImage(cgImage: image)
    }
}

struct Schedule {
    let date: Date
    let shows: [LiveProgramme]
    var now: LiveProgramme? { shows.first { $0.start <= date && $0.end > date } }
    var later: [LiveProgramme] { shows.filter { $0.start > date } }
    var remaining: String {
        guard let now else { return "" }
        let mins = Int(ceil(now.end.timeIntervalSince(date) / 60))
        return "\(now.start.formatted(date: .omitted, time: .shortened)) – \(now.end.formatted(date: .omitted, time: .shortened))  ·  \(mins) min left"
    }
}

// Only mounted rows request a short schedule. The shared guide actor deduplicates
// overlapping requests and limits provider concurrency across the list and player.
struct GuideData<Content: View>: View {
    let guide: LiveGuide
    let station: LiveStation
    @ViewBuilder let content: (Schedule) -> Content
    @State private var schedule = Schedule(date: .now, shows: [])

    var body: some View {
        content(schedule).task(id: station.id) {
            do {
                try await Task.sleep(for: .milliseconds(120))
                while !Task.isCancelled {
                    let shows = try await guide.programmes(for: station)
                    try Task.checkCancellation()
                    schedule = Schedule(date: .now, shows: shows)
                    try await Task.sleep(for: .seconds(60))
                }
            } catch { /* SwiftUI cancels off-screen rows. */ }
        }
    }
}

struct FavouriteButton: View {
    @Environment(Television.self) private var tv
    let station: LiveStation
    var body: some View {
        let saved = tv.favourites.contains(station.id)
        Button { tv.toggle(station) } label: {
            Image(systemName: saved ? "star.fill" : "star").frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved ? "Remove from favourites" : "Add to favourites")
    }
}
