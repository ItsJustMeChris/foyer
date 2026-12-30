import Foundation

/// Finds films and series in RSS and Atom feeds. The web app reads them the same way in feeds.ts;
/// both are checked against shared/fixtures/lists.json.
///
/// Feeds come from anywhere and are often not quite XML, so this looks for the few tags it needs
/// instead of parsing the document. That also means nothing in a feed can make the parser load or expand anything.
struct FeedParser {
    // Kept for a whole feed, because Swift prepares a pattern again each time it's written out.
    private let opening = /<(?:item|entry)[\s>]/.ignoresCase(), closing = /<\/(?:item|entry)\s*>/.ignoresCase()
    private let href = /<link\s[^>]*?href=["']([^"']+)/, imdb = /tt[0-9]{7,9}/, tmdbPage = /themoviedb\.org\/(movie|tv)\/([0-9]{1,9})/
    private let tmdb = /tmdb:\/\/([0-9]{1,9})/, tvdb = /tvdb:\/\/([0-9]{1,9})/, digits = /[0-9]{1,9}/
    private let episode = /^(.+?)[\s._\-]+S[0-9]{1,2}(E[0-9]{1,3})?([\s._\-]|$)/.ignoresCase()
    private let bracketedYear = /^(.+?)\s*[(\[]((?:19|20)[0-9]{2})([–\-][0-9]{0,4})?[)\]]/, anyYear = /[^0-9]((?:19|20)[0-9]{2})(?![0-9xp])/
    private let character = /&#(x[0-9a-f]{1,6}|[0-9]{1,7});/.ignoresCase()

    static func isFeed(_ text: String) -> Bool { text.contains(/<(rss|feed|rdf:RDF)[\s>]/.ignoresCase()) }

    static func entries(_ text: String) -> [ListEntry] { isFeed(text) ? FeedParser().read(text) : [] }

    private func read(_ text: String) -> [ListEntry] {
        let starts = text.matches(of: opening).map(\.range.lowerBound)
        return starts.indices.flatMap { n in
            let item = text[starts[n]..<(n + 1 < starts.count ? starts[n + 1] : text.endIndex)]
            return entries(item: String(item[..<(item.firstMatch(of: closing)?.range.lowerBound ?? item.endIndex)]))
        }
    }

    private func entries(item xml: String) -> [ListEntry] {
        var entry = ListEntry()
        for category in tags("category", in: xml) where entry.kind == nil { entry.kind = kind(category) }
        let addresses = ["guid", "id", "link"].flatMap { tags($0, in: xml) } + xml.matches(of: href).map { String($0.output.1) }
        // Members' diaries also announce their lists, such as "Oscars 2027".
        if addresses.contains(where: { $0.hasPrefix("letterboxd-list-") }) { return [] }
        entry.imdb = addresses.lazy.compactMap { $0.firstMatch(of: imdb) }.first.map { String($0.output) }
        if let id = tag("tmdb:movieId", in: xml).flatMap(number) { entry.tmdb = id; entry.kind = .movie }
        else if let id = tag("tmdb:tvId", in: xml).flatMap(number) { entry.tmdb = id; entry.kind = .show }
        else if let link = xml.firstMatch(of: tmdbPage) { entry.tmdb = Int(link.output.2); entry.kind = link.output.1 == "tv" ? .show : .movie }
        else if let id = xml.firstMatch(of: tmdb) { entry.tmdb = Int(id.output.1) }
        if let id = xml.firstMatch(of: tvdb) { entry.tvdb = Int(id.output.1) }
        if entry.imdb == nil, entry.tmdb == nil, entry.tvdb == nil {
            var mentioned: [String] = []
            for id in xml.matches(of: imdb).map({ String($0.output) }) where !mentioned.contains(id) { mentioned.append(id) }
            // A post about several films.
            if mentioned.count > 1 { return mentioned.map { ListEntry(imdb: $0) } }
            entry.imdb = mentioned.first
        }
        let heading = titleAndYear(tag("title", in: xml) ?? "")
        entry.title = tag("letterboxd:filmTitle", in: xml) ?? heading.title
        entry.year = tag("letterboxd:filmYear", in: xml).flatMap(number) ?? heading.year
        if heading.isSeries, entry.kind == nil { entry.kind = .show }
        // A title alone matches too much, and news items have one too.
        return entry.imdb != nil || entry.tmdb != nil || entry.tvdb != nil || (entry.title != nil && entry.year != nil) ? [entry] : []
    }

    private func number(_ text: String) -> Int? { text.wholeMatch(of: digits) == nil ? nil : Int(text) }

    private func kind(_ category: String) -> MediaKind? {
        switch category.lowercased() {
        case "movie", "movies", "film", "films": .movie
        case "show", "shows", "tv", "series", "tv show", "tv shows": .show
        default: nil
        }
    }

    /// "Dune (2021)", "Dune, 2021 - ★★★★" and "Blade.Runner.2049.2017.1080p" all name a film and its year.
    private func titleAndYear(_ text: String) -> (title: String?, year: Int?, isSeries: Bool) {
        var text = String(text.prefix(300)), isSeries = false
        if let episode = text.firstMatch(of: episode) { text = String(episode.output.1); isSeries = true }
        var title = text, year: Int?
        if let match = text.firstMatch(of: bracketedYear) { title = String(match.output.1); year = Int(match.output.2) }
        else {
            // Some titles have a year in them, so the last one that isn't in the future is the film's.
            let latest = Calendar(identifier: .gregorian).component(.year, from: .now) + 2
            if let match = text.matches(of: anyYear).last(where: { Int($0.output.1)! <= latest }) { title = String(text[..<match.range.lowerBound]); year = Int(match.output.1) }
        }
        if !title.contains(" ") { title = title.replacing(/[._]/, with: " ") }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ,._-–([\n\t"))
        return (title.isEmpty ? nil : title, year, isSeries)
    }

    private func tag(_ name: String, in xml: String) -> String? { tags(name, in: xml).first }

    private func tags(_ name: String, in xml: String) -> [String] {
        var found: [String] = [], rest = xml[...]
        while let open = rest.range(of: "<" + name) {
            rest = rest[open.upperBound...]
            guard let next = rest.first, next == ">" || next.isWhitespace, let end = rest.firstIndex(of: ">") else { continue }
            // <link href="…"/> has nothing inside.
            if rest[..<end].last == "/" { continue }
            rest = rest[rest.index(after: end)...]
            guard let close = rest.range(of: "</" + name) else { break }
            let text = plain(String(rest[..<close.lowerBound]))
            if !text.isEmpty { found.append(text) }
            rest = rest[close.upperBound...]
        }
        return found
    }

    private func plain(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<![CDATA["), text.hasSuffix("]]>") { text = String(text.dropFirst(9).dropLast(3)) }
        text = text.replacing(character) { match in
            let code = match.output.1, value = code.first?.lowercased() == "x" ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
            return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
        }
        for (name, plain) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")] { text = text.replacingOccurrences(of: name, with: plain) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Reads exported lists by their column names, such as IMDb's `Const` and Letterboxd's `Name`.
enum CSVParser {
    static func entries(_ text: String) -> [ListEntry] {
        let rows = rows(text)
        // Letterboxd puts a few lines about the list first.
        guard let start = rows.firstIndex(where: { row in
            let names = Set(row.map { $0.lowercased() })
            return !names.isDisjoint(with: ["title", "name"]) && !names.isDisjoint(with: ["const", "year", "imdb_id", "imdbid", "tmdb_id", "tmdbid"])
        }) else { return [] }
        let columns = rows[start].map { $0.lowercased() }
        return rows[(start + 1)...].compactMap { row in
            func value(_ names: String...) -> String? { names.lazy.compactMap { columns.firstIndex(of: $0) }.first.flatMap { $0 < row.count && !row[$0].isEmpty ? row[$0] : nil } }
            let type = value("title type")?.lowercased() ?? ""
            // Single episodes and games are never in a library as themselves.
            if type.contains("episode") || type.contains("game") { return nil }
            let entry = ListEntry(imdb: value("const", "imdb_id", "imdbid").flatMap { $0.wholeMatch(of: /tt[0-9]{7,9}/) == nil ? nil : $0 }, tmdb: value("tmdb_id", "tmdbid").flatMap { Int($0) },
                                  title: value("title", "name"), year: value("year").flatMap { Int($0) }, kind: type.contains("series") ? .show : type.isEmpty ? nil : .movie)
            return entry.imdb != nil || entry.tmdb != nil || (entry.title != nil && entry.year != nil) ? entry : nil
        }
    }

    private static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        func endRow() { row.append(field); field = ""; if row != [""] { rows.append(row) }; row = [] }
        var characters = text.drop { $0 == "\u{FEFF}" }.makeIterator(), next = characters.next()
        while let c = next {
            next = characters.next()
            if quoted {
                if c != "\"" { field.append(c) } else if next == "\"" { field.append(c); next = characters.next() } else { quoted = false }
            } else if c == "\"", field.isEmpty { quoted = true } else if c == "," { row.append(field); field = "" } else if ["\n", "\r", "\r\n"].contains(c) { endRow() } else { field.append(c) }
        }
        endRow()
        return rows
    }
}
