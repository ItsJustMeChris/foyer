import Foundation

/// Live TV has its own station identity and lifecycle. It never indexes on-demand films
/// or writes a programme's viewing position to a Plex or Kino account.
public struct LiveSource: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case xtream, playlist }
    public var kind: Kind = .xtream
    public var name = "Home TV"
    public var address = ""
    public var username = ""
    public var password = ""
    public var guide = ""
    public var useTransportStream = false
    public var id = UUID()

    public init() {}

    static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), ["https", "http"].contains(url.scheme?.lowercased()),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }

    func base() throws -> URL {
        guard let url = Self.webURL(address.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw LiveError.address }
        if kind == .playlist {
            guard guide.isEmpty || Self.webURL(guide) != nil else { throw LiveError.address }
            return url
        }
        guard !username.isEmpty, !password.isEmpty, url.query == nil, url.fragment == nil else { throw LiveError.account }
        return url.lastPathComponent == "player_api.php" ? url.deletingLastPathComponent() : url
    }

    private func escape(_ string: String) -> String {
        string.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    func endpoint(_ action: String, station: String? = nil) throws -> URL {
        let url = try base().appending(path: "player_api.php")
        var query = "username=\(escape(username))&password=\(escape(password))&action=\(escape(action))"
        if let station { query += "&stream_id=\(escape(station))&limit=12" }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw LiveError.address }
        parts.percentEncodedQuery = query
        guard let result = parts.url else { throw LiveError.address }
        return result
    }

    public func stream(_ station: LiveStation, alternative: Bool = false) throws -> URL {
        if let url = station.playlistURL { return url }
        let base = try base().appending(path: "live")
        let ext = useTransportStream != alternative ? "ts" : "m3u8"
        let path = "/\(escape(username))/\(escape(password))/\(escape(station.id)).\(ext)"
        guard let result = URL(string: base.absoluteString + path) else { throw LiveError.address }
        return result
    }
}

public enum LiveError: Error, LocalizedError, Equatable {
    case address, account, invalid, empty, limit, network, xml
    case httpBlocked, hostUnavailable, timedOut, offline, tls, response(Int)

    public var errorDescription: String? {
        switch self {
        case .address: "Enter a valid HTTP or HTTPS address. Prefer HTTPS for private details."
        case .account: "Check your provider's server URL, username and password."
        case .invalid: "This response isn't a list of live stations. Check the source type."
        case .empty: "This account has no playable live stations."
        case .limit: "The provider response is too large. Try a smaller playlist or guide."
        case .network: "Couldn't reach the TV provider. Check the server address and port."
        case .httpBlocked: "The system blocked an insecure connection. Check the provider’s address and any redirects."
        case .hostUnavailable: "Couldn’t find the TV server. Check its hostname."
        case .timedOut: "The TV server took too long to respond. Check the address and port, then try again."
        case .offline: "You’re offline. Reconnect and try again."
        case .tls: "Couldn’t establish a secure connection. Check the provider’s address and certificate."
        case .response(let status): "The TV server returned HTTP \(status). Check the provider’s address and port."
        case .xml: "The XMLTV guide couldn't be read. Check its address and format."
        }
    }
}

public struct LiveStation: Identifiable, Sendable {
    public let id: String
    public let number: String
    public let name: String
    public let group: String
    public let logo: URL?
    let guideID: String?
    fileprivate let playlistURL: URL?
    fileprivate let key: String

    fileprivate init(id: String, number: String, name: String, group: String?, logo: String?, guideID: String? = nil, playlistURL: URL? = nil) {
        self.id = id
        self.number = number
        self.name = name
        self.group = group.flatMap { $0.isEmpty ? nil : $0 } ?? "Other"
        self.logo = logo.flatMap(LiveSource.webURL)
        self.guideID = guideID
        self.playlistURL = playlistURL
        self.key = "\(name) \(number) \(self.group)".lowercased()
    }
}

public struct LiveProgramme: Sendable, Equatable {
    public let title: String
    public let start: Date
    public let end: Date
    public let image: URL?
}

public struct LiveCatalogue: Sendable {
    public let stations: [LiveStation]
    public let groups: [String]
    public let guide: LiveGuide
    public let source: LiveSource

    init(stations: [LiveStation], source: LiveSource, guide: LiveGuide) throws {
        guard !stations.isEmpty else { throw LiveError.empty }
        self.stations = stations
        self.groups = Set(stations.map(\.group)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        self.guide = guide
        self.source = source
    }

    /// Return an inexpensive array of offsets, so SwiftUI never copies thousands of rows per keystroke.
    @concurrent public func matching(_ query: String, group: String?, favourites: Set<String>?) async throws -> [Int] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return try stations.indices.filter { i in
            if i.isMultiple(of: 512) { try Task.checkCancellation() }
            let s = stations[i]
            return (group == nil || s.group == group) && (favourites?.contains(s.id) ?? true) && words.allSatisfy { s.key.contains($0) }
        }
    }

    @concurrent public static func load(_ source: LiveSource, session: URLSession = LiveNetwork.session) async throws -> LiveCatalogue {
        let base = try source.base()
        switch source.kind {
        case .xtream:
            async let categories = try? LiveNetwork.read(source.endpoint("get_live_categories"), session: session, maxMB: 8)
            let data = try await LiveNetwork.read(source.endpoint("get_live_streams"), session: session, maxMB: 96)
            let stations = try Self.xtream(data, categories: await categories)
            return try .init(stations: stations, source: source, guide: .init(source, session: session))
        case .playlist:
            let data = try await LiveNetwork.read(base, session: session, maxMB: 64)
            let stations = try Self.playlist(data, base: base)
            guard !stations.isEmpty else { throw LiveError.empty }
            var listings: [String: [LiveProgramme]] = [:]
            if let url = LiveSource.webURL(source.guide) {
                let xml = try await LiveNetwork.read(url, session: session, maxMB: 192)
                listings = try LiveXMLTV.read(xml, ids: Set(stations.compactMap(\.guideID)))
            }
            return try .init(stations: stations, source: source, guide: .init(source, session: session, listings: listings))
        }
    }

    static func xtream(_ data: Data, categories: Data?) throws -> [LiveStation] {
        // Providers mix strings and integers within a single response. Discard invalid
        // entries, not the whole list. No VOD metadata or raw JSON retained.
        var groups: [String: String] = [:]
        if let categories, let rows = try? JSONSerialization.jsonObject(with: categories) as? [Any] {
            for case let row as [String: Any] in rows {
                if let id = scalar(row["category_id"]), let name = row["category_name"] as? String { groups[id] = name }
            }
        }
        var ids = Set<String>(), result: [LiveStation] = []
        try stationBatches(data) { rows in
            for case let row as [String: Any] in rows {
                guard let id = scalar(row["stream_id"]), UInt64(id) != nil, ids.insert(id).inserted else { continue }
                let group = scalar(row["category_id"]) ?? (row["category_ids"] as? [Any])?.first.flatMap(scalar)
                let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                result.append(.init(id: id, number: scalar(row["num"]) ?? id, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? "Station \(id)",
                                    group: group.map { groups[$0] ?? "Category \($0)" }, logo: row["stream_icon"] as? String))
            }
        }
        return result
    }

    /// Split only at top-level commas. Foundation validates and decodes each
    /// batch, releasing temporary objects before we touch the next file pages.
    private static func stationBatches(_ data: Data, consume: ([Any]) -> Void) throws {
        try Task.checkCancellation()
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let address = bytes.baseAddress else { throw LiveError.invalid }
            let open = UInt8(ascii: "["), close = UInt8(ascii: "]"), comma = UInt8(ascii: ",")
            let quote = UInt8(ascii: "\""), slash = UInt8(ascii: "\\")
            let brace = UInt8(ascii: "{"), endBrace = UInt8(ascii: "}")
            var start = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
            var end = bytes.count
            while start < end, bytes[start] <= 32 { start += 1 }
            while start < end, bytes[end - 1] <= 32 { end -= 1 }
            guard start < end, bytes[start] == open, bytes[end - 1] == close else {
                if data.count < 1 << 20, let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   envelope["user_info"] != nil { throw LiveError.account }
                throw LiveError.invalid
            }
            start += 1
            end -= 1
            var depth = 0, count = 0, i = start
            while i <= end {
                let b = address[i]
                // Jump over quoted fields, including long unused provider metadata.
                // Quotes preceded by an odd number of backslashes are escaped.
                if b == quote {
                    var escaped: Bool
                    repeat {
                        i += 1
                        guard let p = memchr(address + i, Int32(quote), min(4 << 20, end - i)) else { throw LiveError.invalid }
                        i = UnsafeRawPointer(address).distance(to: UnsafeRawPointer(p))
                        var j = i
                        while j > start, address[j - 1] == slash { j -= 1 }
                        escaped = !(i - j).isMultiple(of: 2)
                    } while escaped
                } else if i == end || (b == comma && depth == 0) {
                    count += 1
                    if i == end || count == 256 || i - start >= 256 << 10 {
                        try Task.checkCancellation()
                        try autoreleasepool {
                            var batch = Data(capacity: i - start + 2)
                            batch.append(open)
                            batch.append(address + start, count: i - start)
                            batch.append(close)
                            guard let rows = try? JSONSerialization.jsonObject(with: batch) as? [Any] else { throw LiveError.invalid }
                            consume(rows)
                        }
                        start = i + 1
                        count = 0
                    }
                } else if b == open || b == brace { depth += 1 }
                else if b == close || b == endBrace { depth -= 1 }
                if i - start > 4 << 20 { throw LiveError.limit }
                i += 1
            }
            guard depth == 0 else { throw LiveError.invalid }
        }
    }

    static func playlist(_ data: Data, base: URL) throws -> [LiveStation] {
        let text = String(decoding: data, as: UTF8.self)
        let attr = /([\w-]+)="([^"]*)"/
        var attributes: [String: String] = [:], title: String?, result: [LiveStation] = [], ids: Set<String> = []
        for raw in text.split(whereSeparator: \.isNewline) {
            if result.count.isMultiple(of: 512) { try Task.checkCancellation() }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTINF:") {
                attributes = [:]
                var last = line.startIndex
                for match in line.matches(of: attr) {
                    attributes[match.output.1.lowercased()] = String(match.output.2)
                    last = match.range.upperBound
                }
                title = line[last...].firstIndex(of: ",").map { line[line.index(after: $0)...].trimmingCharacters(in: .whitespaces) } ?? ""
            } else if let name = title, !line.hasPrefix("#"), !line.isEmpty {
                title = nil
                guard let candidate = URL(string: line, relativeTo: base)?.absoluteString, let url = LiveSource.webURL(candidate) else { continue }
                let number = attributes["tvg-chno"] ?? String(result.count + 1)
                let display = name.isEmpty ? (attributes["tvg-name"] ?? "Station \(number)") : name
                let guideID = attributes["tvg-id"].flatMap { $0.isEmpty ? nil : $0 } ?? display
                // Never use a playlist URL as the persisted favourite key.
                var id = "\(guideID)·\(display)"
                if !ids.insert(id).inserted { id += "·\(result.count)"; guard ids.insert(id).inserted else { continue } }
                result.append(.init(id: id, number: number, name: display, group: attributes["group-title"], logo: attributes["tvg-logo"],
                                    guideID: guideID, playlistURL: url))
            }
        }
        return result
    }
}

func scalar(_ value: Any?) -> String? {
    if let v = value as? String { return v.isEmpty ? nil : v }
    if let v = value as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID() { return v.stringValue }
    return nil
}

public enum LiveNetwork {
    public static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 120
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()

    static func failure(_ error: URLError) -> LiveError {
        switch error.code {
        case .appTransportSecurityRequiresSecureConnection: .httpBlocked
        case .cannotFindHost, .dnsLookupFailed: .hostUnavailable
        case .timedOut: .timedOut
        case .notConnectedToInternet: .offline
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: .tls
        default: .network
        }
    }

    /// Keep URLs with account details out of persistent caches, logs and user-facing errors.
    public static func read(_ url: URL, session: URLSession = session, maxMB: Int) async throws -> Data {
        try Task.checkCancellation()
        #if os(macOS)
        // Only an explicit Live TV HTTP URL takes this path. A failed HTTPS
        // request is never retried over an unencrypted connection.
        if url.scheme?.lowercased() == "http", session === Self.session {
            return try await PlainTVHTTP.download(url, maxMB: maxMB)
        }
        #endif
        do {
            let (file, response) = try await session.download(from: url)
            defer { try? FileManager.default.removeItem(at: file) }
            guard let code = (response as? HTTPURLResponse)?.statusCode else { throw LiveError.network }
            if code == 401 || code == 403 { throw LiveError.account }
            guard (200..<300).contains(code) else { throw LiveError.response(code) }
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= maxMB << 20 else { throw LiveError.limit }
            return try Data(contentsOf: file, options: .mappedIfSafe)
        } catch let error as LiveError { throw error }
        catch let error as URLError { try Task.checkCancellation(); throw failure(error) }
        catch { try Task.checkCancellation(); throw LiveError.network }
    }
}
