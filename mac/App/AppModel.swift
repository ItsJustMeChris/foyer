import AppKit
import FoyerKit
import Observation
import SwiftUI

enum Route: Hashable {
    case home, search, watchlist, playlists, live
    case library(LibrarySection)
    case channel(String)
}

enum Destination: Hashable {
    case item(MediaItem)
    case person(Tag)
    case hub(title: String, keys: [String])
    case grid(title: String, items: [MediaItem])
}

@Observable
final class AppModel {
    enum Phase: Equatable { case launching, signedOut, waitingForBrowser(URL), kinoApproval(String, URL), choosingUser, connecting, ready, failed(String) }

    let liveTV = LiveTVStore()
    var phase = Phase.launching
    var identity: ClientIdentity
    var user: PlexUser?
    var homeUsers: [PlexUser] = []
    var servers: [PlexServerInfo] = []
    var server: (any MediaProvider)?
    var personal: (any PersonalLibrary)? { server?.personal }
    var sections: [LibrarySection] = []

    var route: Route? = .home { didSet { if route != oldValue { path = [] } } }
    var path: [Destination] = []

    var continueWatching: [MediaItem] = []
    var hubs: [Hub] = []
    /// As the server sent them, before copies are merged.
    @ObservationIgnored private var serverDeck: [MediaItem] = []
    @ObservationIgnored private var serverHubs: [Hub] = []

    /// Show a title once however many copies there are.
    var mergesCopies: Bool { didSet { if mergesCopies != oldValue { defaults.set(mergesCopies, forKey: "mergesCopies"); regroup() } } }
    var preference: VersionPreference { didSet { if preference != oldValue { defaults.set(preference.rawValue, forKey: "versionPreference"); regroup() } } }
    private var merging: VersionPreference? { mergesCopies ? preference : nil }
    var watchlist: [MediaItem] = []
    var isLoadingHome = false

    var index = LibraryIndex() { didSet { indexVersion += 1 } }
    @ObservationIgnored private var kinoChannelItems: [String: MediaItem] = [:]
    /// Changes with the index, which is too big to compare.
    private(set) var indexVersion = 0
    var isIndexing = false
    var channels: [Channel] = [] { didSet { if channels != oldValue { saveChannels() } } }
    var contents: [String: ChannelContents] = [:]
    var introducedChannels: Set<String> = []
    var credentials: ListCredentials { didSet { if credentials != oldValue { saveCredentials() } } }

    /// Short-lived message at the bottom of the window.
    var notice: String?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    @ObservationIgnored private var channelTask: Task<Void, Never>?
    @ObservationIgnored private let listCache: ListCache
    @ObservationIgnored private var accountToken: String?
    /// The signed-in account, before switching to a Home user.
    @ObservationIgnored private var ownerToken: String?

    private var kinoSession = UUID()
    private var kinoClient: KinoClient?
    private let defaults = UserDefaults.standard
    private static let support: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "Foyer", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    var plex: PlexTV { PlexTV(identity: identity) }

    init() {
        let clientID = defaults.string(forKey: "clientID") ?? UUID().uuidString.lowercased()
        defaults.set(clientID, forKey: "clientID")
        let os = ProcessInfo.processInfo.operatingSystemVersion
        identity = ClientIdentity(clientID: clientID, platformVersion: "\(os.majorVersion).\(os.minorVersion)", deviceName: Host.current().localizedName ?? "Mac")
        listCache = ListCache(file: Self.support.appending(path: "lists.json"))
        mergesCopies = defaults.object(forKey: "mergesCopies") as? Bool ?? true
        preference = defaults.string(forKey: "versionPreference").flatMap(VersionPreference.init) ?? .best

        var saved = ListCredentials()
        saved.traktClientID = Keychain.read("trakt") ?? ""
        saved.tmdbKey = Keychain.read("tmdb") ?? ""
        saved.radarrKey = Keychain.read("radarr") ?? ""
        saved.radarrURL = defaults.string(forKey: "radarrURL") ?? ""
        saved.region = defaults.string(forKey: "region") ?? Locale.current.region?.identifier ?? "US"
        credentials = saved

        let file = Self.support.appending(path: "channels.json")
        channels = (try? JSONDecoder().decode(ChannelPack.self, from: Data(contentsOf: file)))?.channels ?? ChannelPack.presets
        // Built-in channels gained lists after people had saved theirs. Add those once, so removing one sticks.
        if defaults.integer(forKey: "presetLists") < 2 {
            channels = ChannelPack.addingPresetLists(to: channels)
            defaults.set(2, forKey: "presetLists")
            saveChannels()
        }
    }

    // MARK: Sign-in

    func launch() async {
        guard phase == .launching else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--live-demo") {
            if ProcessInfo.processInfo.environment["FOYER_TOUR"] != nil { liveTV.player.volume = 0 }
            route = .live
            phase = .signedOut
            await Snapshot.tour(self)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--demo") { return await openDemo() }
        #endif
        if defaults.string(forKey: "activeProvider") == ProviderKind.kino.id,
           let saved = Keychain.read("kino.tokens"), let tokens = try? JSONDecoder().decode(KinoTokens.self, from: Data(saved.utf8)),
           let config = kinoConfig {
            let client = makeKinoClient(config.0, config.1, tokens: tokens)
            await openKino(client)
            return
        }
        guard let token = Keychain.read("plexToken") else { phase = .signedOut; return }
        ownerToken = Keychain.read("plexOwnerToken") ?? token
        accountToken = token
        await openAccount()
    }

    var kinoConfig: (String, String)? {
        let env = ProcessInfo.processInfo.environment
        guard let id = env["FOYER_KINO_CLIENT_ID"] ?? defaults.string(forKey: "kino.clientID"), !id.isEmpty,
              let secret = env["FOYER_KINO_CLIENT_SECRET"] ?? Keychain.read("kino.secret"), !secret.isEmpty else { return nil }
        return (id,secret)
    }

    private func makeKinoClient(_ id: String, _ secret: String, tokens: KinoTokens? = nil) -> KinoClient {
        let generation = UUID()
        kinoSession = generation
        let client = KinoClient(clientID: id, secret: secret, tokens: tokens) { @MainActor [weak self] tokens in
            guard self?.kinoSession == generation, let data = try? JSONEncoder().encode(tokens) else { return }
            Keychain.write("kino.tokens", String(decoding: data, as: UTF8.self))
        }
        kinoClient = client
        return client
    }

    func signInKino(id: String, secret: String) {
        signInTask?.cancel()
        let client = makeKinoClient(id,secret)
        phase = .connecting
        signInTask = Task {
            do {
                let device = try await client.start()
                try Task.checkCancellation()
                phase = .kinoApproval(device.userCode,device.activationURL)
                NSWorkspace.shared.open(device.activationURL)
                try await client.approve(device)
                try Task.checkCancellation()
                if ProcessInfo.processInfo.environment["FOYER_KINO_CLIENT_SECRET"] == nil {
                    defaults.set(id, forKey: "kino.clientID")
                    Keychain.write("kino.secret",secret)
                }
                NSApp.activate()
                await openKino(client)
            } catch is CancellationError {} catch {
                if !Task.isCancelled { kinoClient = nil; phase = .signedOut; show(error.localizedDescription) }
            }
        }
    }

    private func openKino(_ client: KinoClient) async {
        phase = .connecting
        let provider = KinoProvider(client: client)
        do {
            let sections = try await provider.sections()
            try Task.checkCancellation()
            defaults.set(ProviderKind.kino.id, forKey: "activeProvider")
            activate(provider, sections: sections)
            Task { await client.notifyDevice() }
            await refreshHome()
        } catch is CancellationError {} catch { phase = .failed(error.localizedDescription) }
    }

    func signIn() {
        cancelSignIn()
        signInTask = Task {
            do {
                let pin = try await plex.createPin()
                let url = plex.authURL(for: pin)
                phase = .waitingForBrowser(url)
                NSWorkspace.shared.open(url)
                let token = try await plex.waitForToken(pin)
                try Task.checkCancellation()
                NSApp.activate()
                ownerToken = token
                use(token: token)
                Keychain.write("plexOwnerToken", token)
                homeUsers = (try? await plex.homeUsers(token: token)) ?? []
                if homeUsers.count > 1 { phase = .choosingUser } else { await openAccount() }
            } catch is CancellationError {} catch { if !Task.isCancelled { phase = .failed(error.localizedDescription) } }
        }
    }

    func cancelSignIn() {
        signInTask?.cancel()
        kinoSession = UUID(); kinoClient = nil
        phase = .signedOut
    }

    private func use(token: String) { accountToken = token; Keychain.write("plexToken", token) }

    func switchUser(_ next: PlexUser, pin: String?) async throws {
        guard let ownerToken else { return }
        use(token: try await plex.switchUser(next, pin: pin, token: ownerToken))
        await openAccount()
    }

    func openAccount() async {
        if let kinoClient { await openKino(kinoClient); return }
        guard let accountToken else { phase = .signedOut; return }
        phase = .connecting
        do {
            async let user = plex.user(token: accountToken)
            async let servers = plex.servers(token: accountToken)
            (self.user, self.servers) = try await (user, servers)
            guard !self.servers.isEmpty else { phase = .failed("This account has no Plex servers yet."); return }
            if homeUsers.isEmpty, let ownerToken { homeUsers = (try? await plex.homeUsers(token: ownerToken)) ?? [] }
            let last = defaults.string(forKey: "serverID")
            let preferred = self.servers.first { $0.id == last } ?? self.servers.first { $0.owned && $0.presence } ?? self.servers[0]
            await connect(preferred)
        } catch FoyerError.unauthorized { signOut() }
        catch { phase = .failed(error.localizedDescription) }
    }

    func connect(_ info: PlexServerInfo) async {
        phase = .connecting
        do {
            let server = try await PlexServer.connect(to: info, identity: identity)
            let sections = try await server.sections()
            defaults.set(info.id, forKey: "serverID")
            defaults.set(ProviderKind.plex.id, forKey: "activeProvider")
            activate(server, sections: sections)
            await refreshHome()
        } catch { phase = .failed(error.localizedDescription) }
    }

    private func activate(_ provider: any MediaProvider, sections: [LibrarySection]) {
        indexTask?.cancel(); channelTask?.cancel()
        server = provider; self.sections = sections
        serverHubs = []; serverDeck = []; hubs = []; continueWatching = []; contents = [:]; watchlist = []; isIndexing = false
        kinoChannelItems = [:]
        index = LibraryIndex([], merging: merging)
        route = .home; path = []; phase = .ready
        refreshIndex()
    }

    func signOut() {
        liveTV.player.stop()
        if PlayerModel.shared.item != nil { PlayerChrome.shared.close() }
        defaults.removeObject(forKey: "activeProvider")
        kinoSession = UUID(); kinoClient = nil
        Keychain.write("kino.tokens", nil)
        [signInTask, indexTask, channelTask].forEach { $0?.cancel() }
        Keychain.write("plexToken", nil); Keychain.write("plexOwnerToken", nil)
        accountToken = nil; ownerToken = nil; server = nil; user = nil; servers = []; homeUsers = []
        sections = []; hubs = []; continueWatching = []; watchlist = []; contents = [:]; index = LibraryIndex()
        kinoChannelItems = [:]
        serverDeck = []; serverHubs = []; route = .home; path = []
        phase = .signedOut
    }

    #if DEBUG
    @ObservationIgnored var testQuery: String?

    /// Connects to `demo/server.mjs`.
    func openDemo() async {
        let info = PlexServerInfo(name: "Demo Library", clientIdentifier: "foyer-demo", accessToken: "demo",
                                  connections: [PlexConnection(uri: "http://127.0.0.1:32499")])
        servers = [info]
        await connect(info)
        let arguments = ProcessInfo.processInfo.arguments
        if let i = arguments.firstIndex(of: "--route"), i + 1 < arguments.count { openForTesting(arguments[i + 1]) }
        await Snapshot.tour(self)
    }

    /// Lets UI checks open a screen directly, e.g. `--route channel:disney`.
    func openForTesting(_ name: String) {
        let parts = name.split(separator: ":").map(String.init)
        path = []
        switch parts[0] {
        case "channel": route = .channel(parts[1])
        case "library": if let s = sections.first(where: { $0.key == parts[1] }) { route = .library(s) }
        case "search": route = .search; testQuery = parts.count > 1 ? parts[1] : nil
        case "item": Task { if let item = try? await server?.item(parts[1]) { path = [.item(item)] } }
        case "play": Task { if let item = try? await server?.item(parts[1]) { PlayerModel.shared.play(item, on: server!, app: self) } }
        case "home": route = .home
        case "live": route = .live
        case "live-guide": liveTV.tab = .guide
        case "live-search": liveTV.query = parts.dropFirst().first ?? ""
        case "play-live":
            if let index = liveTV.matches.first, let catalogue = liveTV.catalogue {
                liveTV.play(catalogue.stations[index])
                NotificationCenter.default.post(name: .openLivePlayerDemo, object: nil)
            }
        case "clip":
            // Expects a file at tmp/clip.mp4 in the app's container.
            if var channel = channels.first(where: { $0.id == parts[1] }) {
                channel.opening = .clip
                do { try Self.setClip(URL.temporaryDirectory.appending(path: "clip.mp4"), for: channel.id) } catch { print("CLIP", error) }
                save(channel); introducedChannels.remove(channel.id); route = .channel(channel.id)
            }
        case "unclip": if var channel = channels.first(where: { $0.id == parts[1] }) { channel.opening = nil; save(channel); try? Self.setClip(nil, for: channel.id) }
        case "stop": PlayerModel.shared.stop()
        case "unmerged": mergesCopies = false
        case "merged": mergesCopies = true
        case "watchlist": route = .watchlist
        case "playlists": route = .playlists
        default: break
        }
    }
    #endif

    // MARK: Home

    func refreshHome() async {
        guard let server else { return }
        isLoadingHome = hubs.isEmpty
        async let deck = server.continueWatching()
        async let rows = server.homeHubs()
        do {
            let fresh = try await rows
            guard server.id == self.server?.id else { return }
            serverHubs = fresh
            arrangeHome()
            isLoadingHome = false
            let continuing = try await deck
            guard server.id == self.server?.id else { return }
            serverDeck = continuing
            arrangeHome()
        } catch KinoError.expired {
            if server.id == self.server?.id { signOut(); show(KinoError.expired.localizedDescription) }
        } catch { report(error) }
        isLoadingHome = false
        await refreshWatchlist()
    }

    private func arrangeHome() {
        withAnimation {
            continueWatching = index.unique(serverDeck)
            hubs = mergesCopies ? Hub.merged(serverHubs, unique: index.unique) : serverHubs
        }
    }

    func refreshWatchlist() async {
        guard let accountToken else { return }
        if let items = try? await plex.watchlist(token: accountToken) { watchlist = items }
    }

    /// Watchlist entries come from plex.tv, so map them onto the server's copies to make them playable.
    var watchlistInLibrary: [MediaItem] {
        index.match(watchlist.map(listEntry))
    }

    var watchlistElsewhere: [MediaItem] { watchlist.filter { index.match([listEntry($0)]).isEmpty } }

    private func listEntry(_ item: MediaItem) -> ListEntry {
        func id(_ source: String) -> String? { item.guids.first { $0.id.hasPrefix(source + "://") }.map { String($0.id.dropFirst(source.count + 3)) } }
        return ListEntry(imdb: id("imdb"), tmdb: id("tmdb").flatMap { Int($0) }, tvdb: id("tvdb").flatMap { Int($0) }, title: item.title, year: item.year, kind: item.kind)
    }

    var canUseWatchlist: Bool { accountToken != nil }
    func isWatchlisted(_ item: MediaItem) -> Bool { item.guid.map { guid in watchlist.contains { $0.guid == guid } } ?? false }

    func toggleWatchlist(_ item: MediaItem) async {
        guard let accountToken, let guid = item.guid else { return }
        let adding = !isWatchlisted(item)
        do {
            try await plex.setWatchlisted(adding, guid: guid, token: accountToken)
            if adding { watchlist.insert(item, at: 0) } else { watchlist.removeAll { $0.guid == guid } }
            show(adding ? "Added to your watchlist" : "Removed from your watchlist")
        } catch { report(error) }
    }

    func setWatched(_ watched: Bool, _ item: MediaItem) async {
        guard let server = personal else { return }
        do {
            try await server.setWatched(watched, ratingKey: item.ratingKey)
            show(watched ? "Marked as watched" : "Marked as unwatched")
            await refreshHome()
        } catch { report(error) }
    }

    func removeFromContinueWatching(_ item: MediaItem) async {
        guard let server = personal else { return }
        do {
            try await server.removeFromContinueWatching(item.ratingKey)
            serverDeck.removeAll { $0.id == item.id || ($0.titleKey != nil && $0.titleKey == item.titleKey) }
            arrangeHome()
        } catch { report(error) }
    }

    // MARK: Library index and channels

    /// Repeats dropped, unless copies are listed apart.
    func tidy(_ items: [MediaItem]) -> [MediaItem] { index.unique(items) }
    func tidy(_ hubs: [Hub]) -> [Hub] { hubs.map { var hub = $0; hub.items = tidy(hub.items); return hub } }

    func quality(of item: MediaItem) -> Quality? {
        let own = item.versions.map { Quality($0, library: libraryName(item)) }.max { Quality.isBetter($1, than: $0) }
        guard let known = index.quality(of: item) else { return own }
        guard let own else { return known }
        return Quality.isBetter(known, than: own) && mergesCopies ? known : own
    }

    func libraryName(_ item: MediaItem) -> String? { sections.first { $0.key == item.librarySectionID }?.title }

    /// Every file of a film or episode, in every library, with the one to play first.
    func copies(of item: MediaItem) async throws -> [Copy] {
        guard let server else { return [] }
        guard let server = server.personal else {
            let full = try await server.item(item.ratingKey)
            return preference.sort(full.versions.indices.map { Copy(item: full, version: $0, library: nil) }, by: \.quality)
        }
        var keys = [item.ratingKey]
        if let guid = item.titleKey, guid.hasPrefix("plex://"), item.isPlayable {
            if item.kind == .movie, index.contains(item.ratingKey) { keys = index.copies(of: item).map(\.ratingKey) }
            // Episodes aren't indexed. Only series with several copies are worth asking about.
            else if item.kind == .movie || item.grandparentRatingKey.flatMap({ index[$0] }).map({ index.copies(of: $0).count > 1 }) ?? true {
                keys = (try? await server.sameTitle(guid, kind: item.kind))?.map(\.ratingKey) ?? keys
            }
            if !keys.contains(item.ratingKey) { keys.insert(item.ratingKey, at: 0) }
        }
        // Copies listed apart are chosen by hand, so stay with this one.
        if !mergesCopies { keys = [item.ratingKey] }
        var found = (try? await server.items(keys)) ?? []
        if found.isEmpty { found = [try await server.item(item.ratingKey)] }
        let copies = found.flatMap { item in item.versions.indices.map { Copy(item: item, version: $0, library: libraryName(item)) } }
        return preference.sort(copies, by: \.quality)
    }

    private func indexFile(_ server: any MediaProvider) -> URL { Self.support.appending(path: "index-\(server.id).json") }

    func refreshIndex() {
        guard let server = personal else { return }
        indexTask?.cancel()
        indexTask = Task {
            isIndexing = true
            defer { isIndexing = false }
            let file = indexFile(server)
            // Start from the last copy so channels are there at once, then replace it.
            if index.items.isEmpty, let cached = await Self.readIndex(file, merging: merging), !Task.isCancelled {
                index = cached
                arrangeHome()
                refreshChannels()
            }
            do {
                var all: [MediaItem] = []
                for section in sections { all += try await server.allItems(in: section, pageSize: 500) }
                try Task.checkCancellation()
                let loaded = await Self.buildIndex(all, saveTo: file, merging: merging)
                try Task.checkCancellation()
                index = loaded
                arrangeHome()
                refreshChannels()
            } catch is CancellationError {} catch { if index.items.isEmpty { report(error) } }
        }
    }

    /// Applies a change in how copies are shown.
    private func regroup() {
        let source = index.source, merging = merging
        arrangeHome()
        Task {
            let rebuilt = await Self.group(source, merging: merging)
            guard merging == self.merging, rebuilt.source.count == index.source.count else { return }
            index = rebuilt
            arrangeHome()
            refreshChannels()
        }
    }

    @concurrent private static func group(_ items: [MediaItem], merging: VersionPreference?) async -> LibraryIndex { LibraryIndex(items, merging: merging) }

    @concurrent private static func readIndex(_ file: URL, merging: VersionPreference?) async -> LibraryIndex? {
        guard let data = try? Data(contentsOf: file), let items = try? JSONDecoder().decode([MediaItem].self, from: data) else { return nil }
        return LibraryIndex(items, merging: merging)
    }

    @concurrent private static func buildIndex(_ items: [MediaItem], saveTo file: URL, merging: VersionPreference?) async -> LibraryIndex {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: file, options: .atomic) }
        return LibraryIndex(items, merging: merging)
    }

    private var resolver: ChannelResolver? {
        guard let server = personal else { return nil }
        return ChannelResolver(fetcher: ListFetcher(credentials: credentials), cache: listCache, collection: { try await server.collectionItems($0) })
    }

    func refreshChannels(refetch: Bool = false) {
        if server?.provider == .kino {
            if refetch { contents = [:]; kinoChannelItems = [:]; index = LibraryIndex() }
            if case .channel(let id) = route, let channel = channels.first(where: { $0.id == id }) {
                Task { await loadKinoChannel(channel) }
            }
            return
        }
        channelTask?.cancel()
        channelTask = Task {
            guard let resolver, !index.items.isEmpty else { return }
            if refetch { await listCache.expire() }
            let index = index
            await withTaskGroup(of: (String, ChannelContents).self) { group in
                for channel in channels { group.addTask { (channel.id, await resolver.resolve(channel, in: index)) } }
                for await (id, result) in group where !Task.isCancelled { withAnimation { contents[id] = result } }
            }
        }
    }

    func loadKinoChannel(_ channel: Channel) async {
        guard contents[channel.id] == nil, let provider = server as? KinoProvider else { return }
        let result = await KinoChannelResolver(provider: provider, fetcher: ListFetcher(credentials: credentials)).resolve(channel)
        guard !Task.isCancelled, server?.provider == .kino else { return }
        for item in result.items { kinoChannelItems[item.ratingKey] = item }
        index = LibraryIndex(Array(kinoChannelItems.values), merging: merging)
        contents[channel.id] = result.contents
    }

    /// Runs a draft through the matcher without saving it, for the editor's preview.
    func preview(_ channel: Channel) async -> ChannelContents? { await resolver?.resolve(channel, in: index) }

    /// Where a channel's own opening clip is kept, if there is one.
    func openingClip(for channel: Channel) -> URL? { channel.playedOpening == .clip ? Self.clip(channel.id) : nil }

    static func clip(_ id: String) -> URL? {
        let folder = support.appending(path: "Openings")
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.first { $0.deletingPathExtension().lastPathComponent == id }
    }

    /// Copies a clip in, replacing the channel's last one. Passing nil removes it.
    static func setClip(_ file: URL?, for id: String) throws {
        let folder = support.appending(path: "Openings"), old = clip(id)
        if let file {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let old { try FileManager.default.removeItem(at: old) }
            try FileManager.default.copyItem(at: file, to: folder.appending(path: id).appendingPathExtension(file.pathExtension))
        } else if let old { try FileManager.default.removeItem(at: old) }
    }

    func save(_ channel: Channel) {
        if let i = channels.firstIndex(where: { $0.id == channel.id }) { channels[i] = channel } else { channels.append(channel) }
        contents[channel.id] = nil
        if server?.provider == .kino { Task { await loadKinoChannel(channel) } }
        else { Task { if let result = await preview(channel) { contents[channel.id] = result } } }
    }

    func delete(_ channel: Channel) {
        if route == .channel(channel.id) { route = .home }
        channels.removeAll { $0.id == channel.id }
        try? Self.setClip(nil, for: channel.id)
        contents[channel.id] = nil
    }

    func items(in channel: Channel) -> [MediaItem] { (contents[channel.id]?.ratingKeys ?? []).compactMap { index[$0] } }

    private func saveChannels() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(ChannelPack(channels: channels)).write(to: Self.support.appending(path: "channels.json"), options: .atomic)
    }

    private func saveCredentials() {
        Keychain.write("trakt", credentials.traktClientID)
        Keychain.write("tmdb", credentials.tmdbKey)
        Keychain.write("radarr", credentials.radarrKey)
        defaults.set(credentials.radarrURL, forKey: "radarrURL")
        defaults.set(credentials.region, forKey: "region")
    }

    // MARK: Messages

    func show(_ text: String) {
        noticeTask?.cancel()
        withAnimation { notice = text }
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { withAnimation { notice = nil } }
        }
    }

    func report(_ error: Error) {
        if error is CancellationError { return }
        show(error.localizedDescription)
    }
}
