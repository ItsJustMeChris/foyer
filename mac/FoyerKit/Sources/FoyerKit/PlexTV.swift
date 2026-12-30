import Foundation

public struct PlexUser: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var uuid: String
    public var title: String
    public var thumb: String?
    public var protected: Bool
    public var admin: Bool
    public var restricted: Bool

    enum CodingKeys: String, CodingKey { case id, uuid, title, username, friendlyName, thumb, protected, admin, restricted }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id) ?? 0
        uuid = c.string(.uuid) ?? ""
        title = c.string(.friendlyName) ?? c.string(.title) ?? c.string(.username) ?? "Plex user"
        thumb = c.string(.thumb)
        protected = c.bool(.protected)
        admin = c.bool(.admin)
        restricted = c.bool(.restricted)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(uuid, forKey: .uuid)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(thumb, forKey: .thumb)
        try c.encode(protected, forKey: .protected)
        try c.encode(admin, forKey: .admin)
        try c.encode(restricted, forKey: .restricted)
    }
}

public struct PlexConnection: Codable, Hashable, Sendable {
    public var uri: String
    public var local: Bool
    public var relay: Bool

    enum CodingKeys: String, CodingKey { case uri, local, relay }
    public init(uri: String, local: Bool = true, relay: Bool = false) { self.uri = uri; self.local = local; self.relay = relay }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uri = c.string(.uri) ?? ""
        local = c.bool(.local)
        relay = c.bool(.relay)
    }
}

public struct PlexServerInfo: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var clientIdentifier: String
    public var provides: String
    public var owned: Bool
    public var presence: Bool
    public var accessToken: String?
    public var sourceTitle: String?
    public var connections: [PlexConnection]
    public var id: String { clientIdentifier }

    enum CodingKeys: String, CodingKey { case name, clientIdentifier, provides, owned, presence, accessToken, sourceTitle, connections }

    public init(name: String, clientIdentifier: String, accessToken: String?, connections: [PlexConnection]) {
        self.name = name; self.clientIdentifier = clientIdentifier; self.accessToken = accessToken
        self.connections = connections; provides = "server"; owned = true; presence = true
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.string(.name) ?? "Plex Media Server"
        clientIdentifier = c.string(.clientIdentifier) ?? ""
        provides = c.string(.provides) ?? ""
        owned = c.bool(.owned)
        presence = c.bool(.presence)
        accessToken = c.string(.accessToken)
        sourceTitle = c.string(.sourceTitle)
        connections = c.list(.connections)
    }
}

/// The plex.tv side: sign-in, servers, Home users and the watchlist.
public struct PlexTV: Sendable {
    public struct Pin: Decodable, Sendable { public var id: Int; public var code: String; public var authToken: String? }

    public var identity: ClientIdentity
    public var session: URLSession
    static let api = URL(string: "https://clients.plex.tv/api/v2")!
    static let discover = URL(string: "https://discover.provider.plex.tv")!

    public init(identity: ClientIdentity, session: URLSession = .shared) {
        self.identity = identity
        self.session = session
    }

    private func request(_ url: URL, method: String = "GET", token: String? = nil) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = method
        identity.headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        if let token { r.setValue(token, forHTTPHeaderField: "X-Plex-Token") }
        return r
    }

    private func fetch<T: Decodable>(_ url: URL, method: String = "GET", token: String? = nil) async throws -> T {
        let (data, _) = try await HTTP.data(request(url, method: method, token: token), session: session, label: "plex.tv")
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw FoyerError.badResponse }
    }

    // MARK: Sign-in

    public func createPin() async throws -> Pin {
        try await fetch(Self.api.appending(path: "pins").adding([("strong", "true")]), method: "POST")
    }

    /// The page on app.plex.tv where the user approves this device. Foyer never sees the password.
    public func authURL(for pin: Pin) -> URL {
        var fragment = URLComponents()
        fragment.queryItems = [
            URLQueryItem(name: "clientID", value: identity.clientID),
            URLQueryItem(name: "code", value: pin.code),
            URLQueryItem(name: "context[device][product]", value: identity.product),
        ]
        return URL(string: "https://app.plex.tv/auth#?\(fragment.percentEncodedQuery ?? "")")!
    }

    /// Polls until the user approves the PIN. Throws when it expires.
    public func waitForToken(_ pin: Pin, every interval: Duration = .seconds(2)) async throws -> String {
        while true {
            try await Task.sleep(for: interval)
            do {
                let current: Pin = try await fetch(Self.api.appending(path: "pins/\(pin.id)"))
                if let token = current.authToken, !token.isEmpty { return token }
            } catch FoyerError.http(404, _) {
                throw FoyerError.playback("That sign-in link expired. Try again.")
            } catch FoyerError.unreachable {
                continue // A brief network drop shouldn't cancel sign-in.
            }
        }
    }

    public func user(token: String) async throws -> PlexUser {
        try await fetch(Self.api.appending(path: "user"), token: token)
    }

    public func servers(token: String) async throws -> [PlexServerInfo] {
        let url = Self.api.appending(path: "resources").adding([("includeHttps", "1"), ("includeRelay", "1"), ("includeIPv6", "1")])
        let all: [PlexServerInfo] = try await fetch(url, token: token)
        return all.filter { $0.provides.contains("server") && $0.accessToken != nil }
    }

    // MARK: Plex Home

    public func homeUsers(token: String) async throws -> [PlexUser] {
        struct Home: Decodable { var users: [PlexUser] }
        let home: Home = try await fetch(Self.api.appending(path: "home/users"), token: token)
        return home.users
    }

    public func switchUser(_ user: PlexUser, pin: String?, token: String) async throws -> String {
        struct Switched: Decodable { var authToken: String }
        let url = Self.api.appending(path: "home/users/\(user.uuid)/switch").adding([("pin", pin)])
        do {
            let result: Switched = try await fetch(url, method: "POST", token: token)
            return result.authToken
        } catch FoyerError.unauthorized where user.protected {
            throw FoyerError.playback("That PIN isn't right.")
        }
    }

    // MARK: Watchlist

    public func watchlist(token: String) async throws -> [MediaItem] {
        let url = Self.discover.appending(path: "library/sections/watchlist/all").adding([
            ("includeGuids", "1"), ("sort", "watchlistedAt:desc"),
            ("X-Plex-Container-Start", "0"), ("X-Plex-Container-Size", "200"),
        ])
        let envelope: MediaContainer.Envelope = try await fetch(url, token: token)
        return envelope.MediaContainer.items
    }

    /// `guid` is the item's `plex://movie/…` id. Its last component is the id plex.tv uses.
    public func setWatchlisted(_ on: Bool, guid: String, token: String) async throws {
        guard guid.hasPrefix("plex://"), let id = guid.split(separator: "/").last else {
            throw FoyerError.playback("This title isn't matched on Plex, so it can't go on your watchlist.")
        }
        let action = on ? "addToWatchlist" : "removeFromWatchlist"
        let url = Self.discover.appending(path: "actions/\(action)").adding([("ratingKey", String(id))])
        _ = try await HTTP.data(request(url, method: "PUT", token: token), session: session, label: "plex.tv")
    }
}
