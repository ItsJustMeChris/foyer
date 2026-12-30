import Foundation

public enum ProviderKind: String, Sendable, CaseIterable, Identifiable {
    case plex = "Plex", kino = "Kino.watch", emby = "Emby", jellyfin = "Jellyfin"
    public var id: String { rawValue }
    public var available: Bool { self == .plex || self == .kino }
}

public struct MediaPage: Sendable { public var items: [MediaItem]; public var total: Int }
public enum PlaybackState: String, Sendable { case playing, paused, buffering, stopped }

/// One signed-in library. Provider credentials and the wire format stay behind this interface.
public protocol MediaProvider: Sendable {
    var provider: ProviderKind { get }
    var id: String { get }
    var name: String { get }
    var isLocal: Bool { get }
    func imageURL(_ path: String?, width: Int, height: Int, fit: Bool) -> URL?
    func sections() async throws -> [LibrarySection]
    func homeHubs() async throws -> [Hub]
    func continueWatching() async throws -> [MediaItem]
    func sectionHubs(_ key: String) async throws -> [Hub]
    func items(section: String, kind: MediaKind, sort: String, filters: [(String,String)], start: Int, size: Int, includeGuids: Bool) async throws -> MediaPage
    func item(_ key: String) async throws -> MediaItem
    func children(_ key: String) async throws -> [MediaItem]
    func related(_ key: String) async throws -> [Hub]
    func search(_ text: String) async throws -> [Hub]
    func playbackSource(for item: MediaItem, media: Int, part: Int, quality: PlaybackQuality) async throws -> PlaybackSource
    func reportTimeline(item: MediaItem, state: PlaybackState, time: Int, duration: Int, session: String) async throws
    func nextEpisode(after item: MediaItem) async throws -> MediaItem?
}

/// Features that need a personal media server, such as indexing the whole library for channels.
public protocol PersonalLibrary: MediaProvider {
    func allItems(in section: LibrarySection, pageSize: Int) async throws -> [MediaItem]
    func filterValues(section: String, filter: String, kind: MediaKind) async throws -> [FilterValue]
    func collections(section: String) async throws -> [MediaItem]
    func collectionItems(_ key: String) async throws -> [MediaItem]
    func personItems(_ id: String) async throws -> [MediaItem]
    func playlists() async throws -> [MediaItem]
    func playlistItems(_ key: String) async throws -> [MediaItem]
    func addToPlaylist(_ playlist: String, ratingKeys: [String]) async throws
    func createPlaylist(title: String, ratingKeys: [String]) async throws
    func setWatched(_ watched: Bool, ratingKey: String) async throws
    func removeFromContinueWatching(_ key: String) async throws
    func items(_ keys: [String]) async throws -> [MediaItem]
    func items(at keys: [String]) async throws -> [MediaItem]
    func sameTitle(_ guid: String, kind: MediaKind) async throws -> [MediaItem]
    func stopTranscode(session: String) async
    func selectStreams(part: Int, audio: Int?, subtitle: Int?) async throws
    func scrubThumbnailURL(part: MediaPart, at milliseconds: Int) -> URL?
}

extension PlexServer: PersonalLibrary {
    public var provider: ProviderKind { .plex }
}

public extension MediaProvider {
    var personal: (any PersonalLibrary)? { self as? any PersonalLibrary }
}
