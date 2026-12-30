import FoyerKit
import ImageIO
import SwiftUI

/// Artwork can include sign-in information in the URL. Use a bounded, in-memory
/// thumbnail cache and an ephemeral session instead of persistent URL caching.
struct PhoneArtwork: View {
    @Environment(AppModel.self) private var app
    let path: String?
    var width = 720
    var height = 405
    var fit = false
    @State private var picture: UIImage?
    @State private var failed = false
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 180
        cache.totalCostLimit = 75 << 20
        return cache
    }()
    private static let client: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 18
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()
    private var url: URL? { app.server?.imageURL(path, width: width, height: height, fit: fit) }
    var body: some View {
        let target = url
        let key = target.map { "\(width)x\(height) \($0.absoluteString)" }
        Color.clear.overlay {
            if let picture {
                Image(uiImage: picture).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
            } else if !fit {
                LinearGradient(colors: [Color(hex: "292930"), Color(hex: "131318")], startPoint: .topLeading, endPoint: .bottomTrailing)
                if failed || target == nil { Image(systemName: "film").foregroundStyle(.tertiary).font(.title) }
            }
        }.clipped().accessibilityHidden(true)
            .task(id: key) {
                failed = false
                picture = nil
                guard let target, let key else { return }
                if let cached = Self.cache.object(forKey: key as NSString) { picture = cached; return }
                let client = Self.client
                do {
                    if width < 800 { try await Task.sleep(for: .milliseconds(60)) }
                    let loaded = try await Self.fetch(target, using: client, size: max(width,height))
                    try Task.checkCancellation()
                    let cost = loaded.cgImage.map { $0.bytesPerRow * $0.height } ?? width * height * 4
                    Self.cache.setObject(loaded, forKey: key as NSString, cost: cost)
                    picture = loaded
                } catch { if !Task.isCancelled { failed = true } }
            }
    }

    @concurrent private static func fetch(_ url: URL, using client: URLSession, size: Int) async throws -> UIImage {
        let (bytes, response) = try await client.data(from: url)
        try Task.checkCancellation()
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true]
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              bytes.count <= (20 << 20), let data = CGImageSourceCreateWithData(bytes as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(data, 0, options as CFDictionary) else { throw FoyerError.badResponse }
        return UIImage(cgImage: cg)
    }
}

struct PhoneHero: View {
    let items: [MediaItem]
    var accent: Color = .ivory
    @Environment(AppModel.self) private var app
    @Environment(PhoneRouter.self) private var router
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    @State private var selected = 0
    @State private var visible = false
    private var slides: [MediaItem] { Array(items.prefix(6)) }
    private var height: CGFloat { vertical == .compact ? 290 : 435 }

    var body: some View {
        let slides = slides
        if !slides.isEmpty {
            let index = min(max(0,selected),slides.count-1)
            let item = slides[index]
            ZStack(alignment: .bottom) {
                TabView(selection: $selected) {
                    ForEach(slides.indices, id: \.self) { i in
                        PhoneArtwork(path: slides[i].backdrop, width: 1100, height: 1050)
                            .tag(i)
                    }
                }.tabViewStyle(.page(indexDisplayMode: .never))
                LinearGradient(stops: [.init(color:.black.opacity(0.5), location:0),
                                       .init(color:.clear, location:0.26),
                                       .init(color:.black.opacity(0.15), location:0.46),
                                       .init(color:.house.opacity(0.94), location:0.9),
                                       .init(color:.house, location:1)],
                               startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
                VStack(spacing: 12) {
                    VStack(spacing: 9) {
                        Text(item.displayTitle.uppercased()).font(.billing(item.displayTitle.count > 18 ? 43 : 56))
                            .minimumScaleFactor(0.62).multilineTextAlignment(.center).lineLimit(2)
                            .shadow(color: .black.opacity(0.54),radius: 11)
                        let facts = [item.year.map(String.init), item.kind == .show ? item.displaySubtitle : item.runtimeLabel,
                                     item.genres.first?.tag, app.quality(of: item)?.resolutionLabel]
                            .compactMap { $0 }.filter { !$0.isEmpty }
                        if !facts.isEmpty {
                            Text(facts.joined(separator: "  ·  ")).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                        }
                    }.id(item.id).allowsHitTesting(false)
                    HStack(spacing: 11) {
                        Button { router.play(item) } label: {
                            Label(item.progress == nil ? "Play" : "Resume", systemImage: "play.fill")
                                .foregroundStyle(accent.buttonInk).frame(maxWidth: .infinity, minHeight: 46)
                                .background(accent, in: .capsule)
                        }
                        NavigationLink { ItemDestination(item: item) } label: {
                            Text("Details").frame(maxWidth: .infinity, minHeight: 46).glassEffect()
                        }
                    }.buttonStyle(.plain).font(.headline)
                    if slides.count > 1 {
                        HStack(spacing: 0) {
                            ForEach(slides.indices, id: \.self) { i in
                                Button { withAnimation { selected = i } } label: {
                                    Capsule().fill(index == i ? accent : .white.opacity(0.32))
                                        .frame(width: index == i ? 21 : 6, height: 5)
                                        .padding(.horizontal, 4).frame(height: 18).contentShape(.rect)
                                }.accessibilityLabel(slides[i].displayTitle)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 28).padding(.bottom, 10).frame(maxWidth: 540)
            }
            .frame(height: height).clipped()
            .onChange(of: slides.first?.id) { selected = 0 }
            .onAppear { visible = true }.onDisappear { visible = false }
            .task(id: "\(selected)-\(slides.count)-\(visible)-\(phase)-\(router.playing != nil)-\(reduce)") {
                guard visible, slides.count > 1, phase == .active, !reduce, router.playing == nil else { return }
                do {
                    try await Task.sleep(for: .seconds(10))
                    withAnimation(.easeInOut(duration: 0.5)) { selected = (index+1) % slides.count }
                } catch {}
            }
        }
    }
}

extension Color {
    var buttonInk: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299*r + 0.587*g + 0.114*b > 0.59 ? .house : .white
    }
}

struct PhonePoster: View {
    @Environment(AppModel.self) private var app
    let item: MediaItem
    var quality = false
    var body: some View {
        let format = quality || app.index.copies(of: item).count > 1 ? app.quality(of: item) : nil
        NavigationLink { ItemDestination(item: item) } label: {
            VStack(alignment: .leading, spacing: 7) {
                PhoneArtwork(path: item.poster, width: 360, height: 540)
                    .aspectRatio(2/3, contentMode: .fit)
                    .overlay(alignment: .top) {
                        if let format, let label = format.label {
                            Text(label.uppercased()).font(.billing(14)).tracking(0.5)
                                .foregroundStyle(format.range == .hdr ? Color(hex:"FFD895") : .white)
                                .frame(maxWidth: .infinity, minHeight: 19)
                                .background(format.lines >= 2160 ? Color(hex:"0B0B10") : Color(hex:"24508E"))
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        Group {
                            if let count = item.unwatchedCount {
                                Text(count.formatted()).font(.caption2.bold()).padding(5)
                                    .background(.ultraThinMaterial,in:.capsule)
                            } else if item.isWatched {
                                Image(systemName:"checkmark.circle.fill").font(.body).shadow(radius:5)
                            }
                        }.padding(6).padding(.top, format?.label == nil ? 0 : 19)
                    }
                    .overlay(alignment:.bottom) { MediaProgress(item: item) }
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.09)) }
                VStack(alignment:.leading, spacing: 2) {
                    Text(item.displayTitle).font(.subheadline.weight(.semibold))
                    Text(item.displaySubtitle.isEmpty ? " " : item.displaySubtitle).font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1)
            }.contentShape(.rect)
        }.buttonStyle(.plain)
            .modifier(MediaActions(item: item))
    }
}

private struct MediaProgress: View {
    let item: MediaItem
    var body: some View {
        if let progress = item.progress {
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(.black.opacity(0.54))
                    Capsule().fill(Color.ivory).frame(width: space.size.width * progress)
                }
            }.frame(height: 4).padding(8)
        }
    }
}

private struct MediaActions: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(PhoneRouter.self) private var router
    @State private var playlist = false
    let item: MediaItem
    func body(content: Content) -> some View {
        content.contextMenu {
            if item.isPlayable || item.kind == .show {
                Button(item.progress == nil ? "Play" : "Resume", systemImage:"play.fill") { router.play(item) }
                if item.progress != nil {
                    Button("Start over", systemImage:"arrow.counterclockwise") { router.play(item, restart: true) }
                }
            }
            if app.canUseWatchlist && (item.kind == .movie || item.kind == .show) {
                Button(app.isWatchlisted(item) ? "Remove from Watchlist" : "Add to Watchlist",systemImage:"bookmark") {
                    Task { await app.toggleWatchlist(item) }
                }
            }
            if app.personal != nil && (item.isPlayable || item.kind == .show) {
                Button(item.isWatched ? "Mark as unwatched" : "Mark as watched",systemImage:"checkmark.circle") {
                    Task { await app.setWatched(!item.isWatched,item) }
                }
                if item.isPlayable {
                    Button("Add to playlist",systemImage:"text.badge.plus") { playlist = true }
                }
                if app.continueWatching.contains(where: { $0.ratingKey == item.ratingKey }) {
                    Button("Remove from Continue Watching",systemImage:"minus.circle") {
                        Task { await app.removeFromContinueWatching(item) }
                    }
                }
            }
        }.sheet(isPresented: $playlist) { PlaylistPicker(item: item) }
    }
}

struct ShelfHeading: View {
    let title: String
    var body: some View {
        HStack(spacing: 7) {
            Text(title).font(.title3.bold()).foregroundStyle(Color.ivory).lineLimit(2)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            Spacer()
        }.padding(.horizontal,18).contentShape(.rect)
    }
}

struct PosterGrid: View {
    let items: [MediaItem]
    var quality = false

    var body: some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum: 102, maximum: 175), spacing: 12, alignment: .top)], spacing: 20) {
            ForEach(items) { item in PhonePoster(item: item, quality: quality) }
        }.padding(.horizontal, 18)
    }
}

struct PosterRow: View {
    let title: String
    let items: [MediaItem]
    var quality = false
    var all: [MediaItem]? = nil
    var keys: [String] = []

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                NavigationLink { ShelfPage(title: title, items: all ?? items, keys: keys, quality: quality) } label: {
                    ShelfHeading(title: title)
                }.buttonStyle(.plain)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items) { item in PhonePoster(item: item, quality: quality).frame(width: 122) }
                    }.scrollTargetLayout()
                }.scrollIndicators(.hidden).contentMargins(.horizontal,18,for:.scrollContent)
                    .scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

struct StillRow: View {
    @Environment(PhoneRouter.self) private var router
    let title: String
    let items: [MediaItem]

    var body: some View {
        if !items.isEmpty {
            VStack(alignment:.leading, spacing: 10) {
                NavigationLink { ShelfPage(title: title, items: items) } label: { ShelfHeading(title: title) }.buttonStyle(.plain)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(items) { item in
                            Button { router.play(item) } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    PhoneArtwork(path: item.still).aspectRatio(16/9,contentMode:.fit)
                                        .overlay(alignment:.bottom) { MediaProgress(item:item) }
                                        .overlay { Image(systemName:"play.fill").font(.subheadline).padding(9).background(.black.opacity(0.45),in:.circle) }
                                        .clipShape(.rect(cornerRadius: 10))
                                    Text(item.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text([item.episodeCode,item.remainingLabel ?? item.displaySubtitle].compactMap { $0 }.joined(separator:" · "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }.frame(width:186,alignment:.leading).contentShape(.rect)
                            }.buttonStyle(.plain).modifier(MediaActions(item:item))
                        }
                    }.scrollTargetLayout()
                }.contentMargins(.horizontal,18,for:.scrollContent).scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
            }
        }
    }
}
