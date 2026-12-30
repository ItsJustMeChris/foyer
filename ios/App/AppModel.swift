import FoyerKit
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class AppModel {
    enum Phase: Equatable {
        case launching, signedOut, waitingForBrowser(URL), kinoApproval(String, URL), choosingUser, connecting, ready, failed(String)
    }

    private(set) var phase = Phase.launching
    private(set) var sessionID = UUID()
    private(set) var server: (any MediaProvider)?
    private(set) var servers: [PlexServerInfo] = []
    private(set) var user: PlexUser?
    private(set) var homeUsers: [PlexUser] = []
    private(set) var sections: [LibrarySection] = []
    private(set) var continueWatching: [MediaItem] = []
    private(set) var hubs: [Hub] = []
    private(set) var watchlist: [MediaItem] = []
    private(set) var isLoadingHome = false
    private(set) var isIndexing = false
    private(set) var index = LibraryIndex() { didSet { indexVersion += 1 } }
    private(set) var indexVersion = 0
    var personal: (any PersonalLibrary)? { server?.personal }
    var notice: String?
    var channels: [Channel] = [] { didSet { if channels != oldValue { saveChannels() } } }
    var contents: [String: ChannelContents] = [:]
    var introducedChannels: Set<String> = []
    private(set) var credentials: ListCredentials
    func updateCredentials(_ draft: ListCredentials) {
        guard AccountVault.save(draft, as: "lists") else { show(keychainError); return }
        credentials = draft
        refreshChannels(refetch: true)
        show("List settings saved")
    }
    var mergesCopies: Bool {
        didSet { if mergesCopies != oldValue { defaults.set(mergesCopies, forKey: "mergesCopies"); regroup() } }
    }
    var preference: VersionPreference {
        didSet { if preference != oldValue { defaults.set(preference.rawValue, forKey: "versionPreference"); regroup() } }
    }
    private var merging: VersionPreference? { mergesCopies ? preference : nil }
    let identity: ClientIdentity
    private let keychainError = "Unable to save your changes in Keychain. Unlock your iPhone and try again."
    private let defaults = UserDefaults.standard
    private let listCache: ListCache
    private var plex: PlexTV { PlexTV(identity: identity) }
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    @ObservationIgnored private var channelTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var ownerToken: String?
    @ObservationIgnored private var accountToken: String?
    @ObservationIgnored private var kinoClient: KinoClient?
    @ObservationIgnored private var kinoGeneration = UUID()
    @ObservationIgnored private var connection = UUID()
    @ObservationIgnored private var homeRequest = UUID()
    @ObservationIgnored private var indexRequest = UUID()
    @ObservationIgnored private var serverDeck: [MediaItem] = []
    @ObservationIgnored private var serverHubs: [Hub] = []
    @ObservationIgnored private var kinoChannelItems: [String: MediaItem] = [:]
    private static let support = directory(.applicationSupportDirectory)
    private static let caches = directory(.cachesDirectory)
    private static func directory(_ base: URL) -> URL {
        let url = base.appending(path: "FoyerLibrary", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    init() {
        let clientID = defaults.string(forKey: "library.clientID") ?? UUID().uuidString.lowercased()
        defaults.set(clientID, forKey: "library.clientID")
        identity = ClientIdentity(clientID: clientID, version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
                                  platform: "iOS", platformVersion: UIDevice.current.systemVersion, deviceName: "iPhone")
        listCache = ListCache(file: Self.caches.appending(path: "lists.json"))
        mergesCopies = defaults.object(forKey: "mergesCopies") as? Bool ?? true
        preference = defaults.string(forKey: "versionPreference").flatMap(VersionPreference.init) ?? .best
        var saved = ListCredentials()
        saved.region = Locale.current.region?.identifier ?? "US"
        credentials = AccountVault.read("lists") ?? saved
        let file = Self.support.appending(path: "channels.json")
        channels = (try? JSONDecoder().decode(ChannelPack.self, from: Data(contentsOf: file)))?.channels ?? ChannelPack.presets
    }

    // MARK: Connecting

    func launch() async {
        guard phase == .launching else { return }
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--demo") { return await openDemo() }
        if arguments.contains("--live-demo") { phase = .signedOut; return }
        #endif
        let saved: AccountVault.Login? = AccountVault.read("login")
        switch saved {
        case .plex(let owner, let current):
            ownerToken = owner
            accountToken = current
            await openAccount()
        case .kino(let tokens):
            guard let (id, key) = kinoConfig else { phase = .signedOut; return }
            await openKino(makeKinoClient(id, key, tokens: tokens))
        case nil: phase = .signedOut
        }
    }

    var kinoConfig: (String, String)? {
        guard let registration: AccountVault.Registration = AccountVault.read("kino.client") else { return nil }
        return (registration.id, registration.secret)
    }

    private func makeKinoClient(_ id: String, _ secret: String, tokens: KinoTokens? = nil) -> KinoClient {
        let generation = UUID()
        kinoGeneration = generation
        let client = KinoClient(clientID: id, secret: secret, tokens: tokens) { @MainActor [weak self] fresh in
            guard let self, self.kinoGeneration == generation else { return }
            let registration = AccountVault.Registration(id: id, secret: secret)
            if !AccountVault.save(registration, as: "kino.client") || !AccountVault.save(AccountVault.Login.kino(fresh), as: "login") {
                self.show(self.keychainError)
            }
        }
        kinoClient = client
        return client
    }

    func signInKino(id: String, secret: String) {
        signInTask?.cancel()
        let client = makeKinoClient(id, secret)
        phase = .connecting
        signInTask = Task {
            do {
                let device = try await client.start()
                try Task.checkCancellation()
                phase = .kinoApproval(device.userCode, device.activationURL)
                try await client.approve(device)
                try Task.checkCancellation()
                await openKino(client)
            } catch {
                if !Task.isCancelled { kinoClient = nil; phase = .failed(error.localizedDescription) }
            }
        }
    }

    private func openKino(_ client: KinoClient) async {
        let generation = kinoGeneration
        phase = .connecting
        let provider = KinoProvider(client: client)
        do {
            let fresh = try await provider.sections()
            guard generation == kinoGeneration, !Task.isCancelled else { return }
            activate(provider, sections: fresh)
            Task { await client.notifyDevice() }
            await refreshHome()
        } catch {
            guard generation == kinoGeneration, !Task.isCancelled else { return }
            if case KinoError.expired = error { signOut(); show(error.localizedDescription) }
            else { phase = .failed(error.localizedDescription) }
        }
    }

    func signIn() {
        signInTask?.cancel()
        phase = .connecting
        signInTask = Task {
            do {
                let pin = try await plex.createPin()
                try Task.checkCancellation()
                phase = .waitingForBrowser(plex.authURL(for: pin))
                let token = try await plex.waitForToken(pin)
                try Task.checkCancellation()
                phase = .connecting
                ownerToken = token
                let users = (try? await plex.homeUsers(token: token)) ?? []
                try Task.checkCancellation()
                homeUsers = users
                if users.count > 1 {
                    // Don't persist the owner as the active profile before the user chooses one.
                    phase = .choosingUser
                } else {
                    use(token: token)
                    await openAccount()
                }
            } catch { if !Task.isCancelled { phase = .failed(error.localizedDescription) } }
        }
    }

    var canRetry: Bool { kinoClient != nil || accountToken != nil || !servers.isEmpty }
    func cancelSignIn() { signOut() }

    private func use(token: String) {
        accountToken = token
        let grant = AccountVault.Login.plex(owner: ownerToken ?? token, current: token)
        if !AccountVault.save(grant, as: "login") { show(keychainError) }
    }

    func switchUser(_ next: PlexUser, pin: String?) async throws {
        guard let ownerToken else { return }
        let current = connection
        let token = try await plex.switchUser(next, pin: pin, token: ownerToken)
        guard current == connection, !Task.isCancelled else { throw CancellationError() }
        clearLibrary()
        servers = []
        user = nil
        use(token: token)
        await openAccount()
    }

    func openAccount() async {
        if let kinoClient { await openKino(kinoClient); return }
        guard let accountToken else {
            if let info = servers.first { await connect(info) }
            else { phase = .signedOut }
            return
        }
        let generation = UUID()
        connection = generation
        phase = .connecting
        do {
            async let profile = plex.user(token: accountToken)
            async let resources = plex.servers(token: accountToken)
            let (account, available) = try await (profile, resources)
            guard generation == connection, !Task.isCancelled else { return }
            user = account
            servers = available
            guard !available.isEmpty else { phase = .failed("This account has no Plex servers yet."); return }
            if homeUsers.isEmpty, let ownerToken {
                let users = (try? await plex.homeUsers(token: ownerToken)) ?? []
                guard generation == connection, !Task.isCancelled else { return }
                homeUsers = users
            }
            let last = defaults.string(forKey: "library.serverID")
            let preferred = available.first { $0.id == last } ?? available.first { $0.owned && $0.presence } ?? available[0]
            await connect(preferred)
        } catch {
            guard generation == connection, !Task.isCancelled else { return }
            if case FoyerError.unauthorized = error { signOut(); show(error.localizedDescription) }
            else { phase = .failed(error.localizedDescription) }
        }
    }

    func connect(_ info: PlexServerInfo) async {
        let generation = UUID()
        connection = generation
        phase = .connecting
        do {
            let fresh = try await PlexServer.connect(to: info, identity: identity)
            let libraries = try await fresh.sections()
            guard generation == connection, !Task.isCancelled else { return }
            if accountToken != nil { defaults.set(info.id, forKey: "library.serverID") }
            activate(fresh, sections: libraries)
            await refreshHome()
        } catch {
            guard generation == connection, !Task.isCancelled else { return }
            if server != nil { phase = .ready; show(error.localizedDescription) }
            else { phase = .failed(error.localizedDescription) }
        }
    }

    private func activate(_ provider: any MediaProvider, sections: [LibrarySection]) {
        clearLibrary()
        server = provider
        self.sections = sections
        phase = .ready
        refreshIndex()
    }

    private func clearLibrary() {
        indexTask?.cancel()
        channelTask?.cancel()
        sessionID = UUID()
        server = nil
        sections = []
        serverHubs = []
        serverDeck = []
        hubs = []
        continueWatching = []
        contents = [:]
        introducedChannels = []
        watchlist = []
        isIndexing = false
        isLoadingHome = false
        kinoChannelItems = [:]
        index = LibraryIndex([], merging: merging)
    }

    func signOut() {
        signInTask?.cancel()
        connection = UUID()
        kinoGeneration = UUID()
        kinoClient = nil
        ownerToken = nil
        accountToken = nil
        user = nil
        servers = []
        homeUsers = []
        clearLibrary()
        phase = .signedOut
        if !AccountVault.clear("login") { show("Couldn’t clear the saved login. Unlock your iPhone and sign out again.") }
    }

    #if DEBUG
    func openDemo() async {
        let info = PlexServerInfo(name: "Demo library", clientIdentifier: "foyer-demo", accessToken: "demo",
                                  connections: [PlexConnection(uri: "http://127.0.0.1:32499")])
        servers = [info]
        await connect(info)
    }
    #endif

    // MARK: Home

    func refreshHome() async {
        guard let server else { return }
        let request = UUID(), current = sessionID
        homeRequest = request
        isLoadingHome = hubs.isEmpty
        async let deck = server.continueWatching()
        async let rows = server.homeHubs()
        do {
            let fresh = try await rows
            guard current == sessionID, request == homeRequest else { return }
            serverHubs = fresh
            arrangeHome()
            isLoadingHome = false
            let continuing = try await deck
            guard current == sessionID, request == homeRequest else { return }
            serverDeck = continuing
            arrangeHome()
        } catch KinoError.expired {
            if current == sessionID { signOut(); show(KinoError.expired.localizedDescription) }
            return
        } catch { if current == sessionID && request == homeRequest { report(error) } }
        guard current == sessionID, request == homeRequest else { return }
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
        if let items = try? await plex.watchlist(token: accountToken), accountToken == self.accountToken { watchlist = items }
    }

    /// Watchlist entries come from plex.tv, so map them onto the server's copies to make them playable.
    var watchlistInLibrary: [MediaItem] {
        index.match(watchlist.map(listEntry))
    }

    var watchlistElsewhere: [MediaItem] { watchlist.filter { index.match([listEntry($0)]).isEmpty } }

    private nonisolated func listEntry(_ item: MediaItem) -> ListEntry {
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
            guard self.accountToken == accountToken else { return }
            if adding { watchlist.insert(item, at: 0) } else { watchlist.removeAll { $0.guid == guid } }
            show(adding ? "Added to your watchlist" : "Removed from your watchlist")
        } catch { report(error) }
    }

    func setWatched(_ watched: Bool, _ item: MediaItem) async {
        guard let server = personal else { return }
        let current = sessionID
        do {
            try await server.setWatched(watched, ratingKey: item.ratingKey)
            guard current == sessionID else { return }
            show(watched ? "Marked as watched" : "Marked as unwatched")
            await refreshHome()
        } catch { report(error) }
    }

    func removeFromContinueWatching(_ item: MediaItem) async {
        guard let server = personal else { return }
        let current = sessionID
        do {
            try await server.removeFromContinueWatching(item.ratingKey)
            guard current == sessionID else { return }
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

    // Scope the cached index by profile as well as server. A Plex Home profile can
    // have a different set of libraries even when the server ID is identical.
    private func indexFile(_ server: any MediaProvider) -> URL {
        let id = (user?.uuid ?? "demo") + "-" + server.id
        let safe = Data(id.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return Self.caches.appending(path: "index-" + safe + ".json")
    }

    func refreshIndex() {
        guard let server = personal else { return }
        indexTask?.cancel()
        let request = UUID()
        indexRequest = request
        indexTask = Task {
            guard !Task.isCancelled else { return }
            isIndexing = true
            defer { if indexRequest == request { isIndexing = false } }
            let file = indexFile(server)
            // Start from the last copy so channels are there at once, then replace it.
            if index.items.isEmpty, let cached = await Self.readIndex(file, merging: merging), !Task.isCancelled {
                index = cached
                arrangeHome()
                refreshChannels()
            }
            do {
                var all: [MediaItem] = []
                for section in sections {
                    try Task.checkCancellation()
                    all += try await server.allItems(in: section, pageSize: 500)
                }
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
        let source = index.source, merging = merging, current = sessionID
        arrangeHome()
        Task {
            let rebuilt = await Self.group(source, merging: merging)
            guard current == sessionID, merging == self.merging, rebuilt.source.count == index.source.count else { return }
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
            return
        }
        channelTask?.cancel()
        channelTask = Task {
            guard let resolver, !index.items.isEmpty else { return }
            if refetch { await listCache.expire() }
            let index = index
            await withTaskGroup(of: (String, ChannelContents).self) { group in
                var iterator = channels.map { matchingSources($0) }.makeIterator()
                for _ in 0..<3 {
                    if let channel = iterator.next() { group.addTask { (channel.id, await resolver.resolve(channel, in: index)) } }
                }
                for await (id, result) in group {
                    if Task.isCancelled { group.cancelAll(); break }
                    contents[id] = result
                    if let channel = iterator.next() { group.addTask { (channel.id, await resolver.resolve(channel, in: index)) } }
                }
            }
        }
    }

    func loadKinoChannel(_ channel: Channel) async {
        guard contents[channel.id] == nil, let provider = server as? KinoProvider else { return }
        let current = sessionID
        let result = await KinoChannelResolver(provider: provider, fetcher: ListFetcher(credentials: credentials)).resolve(channel)
        guard !Task.isCancelled, current == sessionID, channels.contains(channel) else { return }
        for item in result.items { kinoChannelItems[item.ratingKey] = item }
        index = LibraryIndex(Array(kinoChannelItems.values), merging: merging)
        contents[channel.id] = result.contents
    }

    private func matchingSources(_ source: Channel) -> Channel {
        #if DEBUG
        if server?.id == "foyer-demo" {
            // Keep the demo and its editor independent of remote list services.
            var channel = source
            channel.sources = channel.sources.filter {
                switch $0 { case .studio, .file, .collection: true; default: false }
            }
            if channel.id == "top250" || channel.id == "trending" {
                let ordered = channel.id == "top250" ? index.items : Array(index.items.reversed())
                channel.sources.append(.file(name: "Demo", entries: ordered.prefix(40).map(listEntry)))
            }
            return channel
        }
        #endif
        return source
    }

    /// Runs a draft through the matcher without saving it, for the editor's preview.
    func preview(_ channel: Channel) async -> ChannelContents? { await resolver?.resolve(matchingSources(channel), in: index) }

    /// Where a channel's own opening clip is kept, if there is one.
    func openingClip(for channel: Channel) -> URL? { channel.playedOpening == .clip ? Self.clip(channel.id) : nil }

    static func validChannelID(_ id: String) -> Bool {
        id.wholeMatch(of: /[a-zA-Z0-9_-]{1,128}/) != nil
    }

    static func clip(_ id: String) -> URL? {
        guard validChannelID(id) else { return nil }
        let folder = support.appending(path: "Openings")
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.first { $0.deletingPathExtension().lastPathComponent == id }
    }

    /// Copies a clip in, replacing the channel's last one. Passing nil removes it.
    static func setClip(_ file: URL?, for id: String) throws {
        guard validChannelID(id) else { throw FoyerError.badResponse }
        let folder = support.appending(path: "Openings"), old = clip(id)
        if let file {
            let destination = folder.appending(path: id).appendingPathExtension(file.pathExtension)
            guard destination != file else { return }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let staging = folder.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: file, to: staging)
            if old == destination { _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging) }
            else {
                try FileManager.default.moveItem(at: staging, to: destination)
                if let old { try FileManager.default.removeItem(at: old) }
            }
        } else if let old { try FileManager.default.removeItem(at: old) }
    }

    func save(_ channel: Channel) {
        if let i = channels.firstIndex(where: { $0.id == channel.id }) { channels[i] = channel } else { channels.append(channel) }
        contents[channel.id] = nil
        if server?.provider == .kino { Task { await loadKinoChannel(channel) } }
        else { refreshChannels() }
    }

    func delete(_ channel: Channel) {
        introducedChannels.remove(channel.id)
        channels.removeAll { $0.id == channel.id }
        try? Self.setClip(nil, for: channel.id)
        contents[channel.id] = nil
    }

    func items(in channel: Channel) -> [MediaItem] { (contents[channel.id]?.ratingKeys ?? []).compactMap { index[$0] } }

    private func saveChannels() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try encoder.encode(ChannelPack(channels: channels)).write(to: Self.support.appending(path: "channels.json"), options: [.atomic, .completeFileProtection]) }
        catch { report(error) }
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
