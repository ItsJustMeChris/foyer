import FoyerKit
import SwiftUI

/// Loads, decodes off the main thread and remembers server artwork.
actor ImageStore {
    static let shared = ImageStore()
    private let memory = NSCache<NSURL, CGImage>()
    private var running: [URL: Task<CGImage?, Never>] = [:]
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 1 << 30)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: config)
        memory.totalCostLimit = 400 << 20
    }

    func image(_ url: URL) async -> CGImage? {
        if let hit = memory.object(forKey: url as NSURL) { return hit }
        if let task = running[url] { return await task.value }
        let task = Task.detached { [session] () -> CGImage? in
            guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200,
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        running[url] = task
        let image = await task.value
        running[url] = nil
        if let image { memory.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height) }
        return image
    }
}

/// Artwork at a fixed request size. Fills its frame; the caller clips.
struct Artwork: View {
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale
    var path: String?
    var width: CGFloat
    var height: CGFloat
    var fit = false
    @State private var image: CGImage?
    @State private var loadedURL: URL?

    private var url: URL? {
        app.server?.imageURL(path, width: Int(width * scale), height: Int(height * scale), fit: fit)
    }

    var body: some View {
        ZStack {
            if !fit { Color.white.opacity(0.05) }
            if let image {
                Image(decorative: image, scale: scale).resizable().aspectRatio(contentMode: fit ? .fit : .fill).transition(.opacity)
            }
        }
        .task(id: url) {
            guard let url, url != loadedURL else { return }
            let next = await ImageStore.shared.image(url)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { image = next }
            loadedURL = url
        }
        .accessibilityHidden(true)
    }
}
