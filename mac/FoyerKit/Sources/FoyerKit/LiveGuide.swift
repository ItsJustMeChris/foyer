import Foundation

/// Per-source guide. Only visible rows ask for data, and while scrolling those
/// tasks can be cancelled before a network request is made. Cache misses too.
public actor LiveGuide {
    private let source: LiveSource
    private let session: URLSession
    private let listings: [String: [LiveProgramme]]
    private var cache: [String: (Date, [LiveProgramme])] = [:]
    private var pending = Set<String>()

    init(_ source: LiveSource, session: URLSession, listings: [String: [LiveProgramme]] = [:]) {
        self.source = source
        self.session = session
        self.listings = listings
    }

    public func programmes(for station: LiveStation) async throws -> [LiveProgramme] {
        if source.kind == .playlist { return listings[station.guideID ?? ""] ?? [] }
        let id = station.id
        while true {
            try Task.checkCancellation()
            if let (expires, result) = cache[id], expires > Date() { return result }
            if pending.count < 4 && !pending.contains(id) { break }
            try await Task.sleep(for: .milliseconds(60))
        }
        pending.insert(id)
        defer { pending.remove(id) }
        let result: [LiveProgramme]
        do {
            let endpoint = try source.endpoint("get_short_epg", station: id)
            let data = try await LiveNetwork.read(endpoint, session: session, maxMB: 2)
            result = Self.parse(data)
        } catch {
            try Task.checkCancellation()
            result = []
        }
        if cache.count >= 256, let first = cache.min(by: { $0.value.0 < $1.value.0 })?.key { cache[first] = nil }
        cache[id] = (Date().addingTimeInterval(result.isEmpty ? 120 : 300), result)
        return result
    }

    static func parse(_ data: Data) -> [LiveProgramme] {
        guard let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let listings = response["epg_listings"] as? [Any] else { return [] }
        var result: [LiveProgramme] = []
        for case let row as [String: Any] in listings {
            guard let raw = row["title"] as? String, !raw.isEmpty,
                  let start = scalar(row["start_timestamp"]).flatMap(Double.init),
                  let end = scalar(row["stop_timestamp"] ?? row["end_timestamp"]).flatMap(Double.init),
                  start > 0, start < end, end < 10_000_000_000 else { continue }
            let decoded = Data(base64Encoded: raw).flatMap { String(data: $0, encoding: .utf8) }
            let title = decoded.flatMap { $0.rangeOfCharacter(from: .controlCharacters) == nil ? $0 : nil } ?? raw
            result.append(.init(title: String(title.prefix(320)), start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end),
                                image: (row["image"] as? String).flatMap(LiveSource.webURL)))
            if result.count >= 24 { break }
        }
        return result.sorted { $0.start < $1.start }
    }
}

/// XMLTV is optional for M3U. Parse sequentially and retain a short window for
/// only the listed stations. Never expand entities or fetch external documents.
final class LiveXMLTV: NSObject, XMLParserDelegate {
    private let ids: Set<String>
    private let now: Date
    private var output: [String: [LiveProgramme]] = [:]
    private var current: (String, Date, Date)?
    private var collecting = false
    private var title = ""
    private var image: URL?
    private var dates: [String: Date] = [:]
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMddHHmmss Z"
        return f
    }()

    private init(ids: Set<String>, now: Date) { self.ids = ids; self.now = now }

    static func read(_ data: Data, ids: Set<String>, now: Date = .now) throws -> [String: [LiveProgramme]] {
        guard data.range(of: Data("<!ENTITY".utf8)) == nil else { throw LiveError.xml }
        let handler = LiveXMLTV(ids: ids, now: now)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = handler
        guard parser.parse() else { try Task.checkCancellation(); throw LiveError.xml }
        return handler.output.mapValues { $0.sorted { $0.start < $1.start } }
    }

    private func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        if let hit = dates[text] { return hit }
        let value = formatter.date(from: text.count == 14 ? text + " +0000" : text)
        if dates.count < 4096 { dates[text] = value }
        return value
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if elementName == "programme" {
            if Task.isCancelled { parser.abortParsing(); return }
            current = nil
            guard let id = attributes["channel"], ids.contains(id), (output[id]?.count ?? 0) < 16,
                  let start = date(attributes["start"]), start < now.addingTimeInterval(8 * 3600),
                  let end = date(attributes["stop"]), end > now, end > start else { return }
            current = (id, start, end)
            title = ""
            image = nil
        } else if current != nil {
            if elementName == "title" && title.isEmpty { collecting = true }
            if elementName == "icon" { image = attributes["src"].flatMap(LiveSource.webURL) }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) {
        if collecting, title.count < 320 { title += text.prefix(320 - title.count) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if elementName == "title" { collecting = false }
        if elementName == "programme", let (id, start, end) = current {
            defer { current = nil }
            title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { output[id, default: []].append(.init(title: title, start: start, end: end, image: image)) }
        }
    }
}
