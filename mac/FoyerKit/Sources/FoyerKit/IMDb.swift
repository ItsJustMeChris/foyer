import Foundation

/// Watcharr's guest feed includes both films and series. The setup preview is only a sample.
enum IMDb {
    private static let host = "https://watcharr.lunarwerx.com"
    private static let unavailable = FoyerError.list("Couldn't load the IMDb list. Check that it's public or import its CSV.")

    static func entries(for url: URL, session: URLSession) async throws -> [ListEntry] {
        struct Setup: Decodable { let combinedRoutePath: String; let status: String; let slug: String?; let syncing: Bool? }
        struct Progress: Decodable { let status: String; let syncing: Bool }
        func request(_ path: String, body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
            guard let endpoint = URL(string: host + path) else { throw unavailable }
            var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.httpShouldHandleCookies = false
            request.setValue("Foyer/0.1", forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if let body {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body
            }
            return try await HTTP.data(request, session: session, label: "Watcharr")
        }

        do {
            let body = try JSONEncoder().encode(["sourceUrl": url.absoluteString])
            let data = try await request("/api/create", body: body).0
            guard let feed = try? JSONDecoder().decode(Setup.self, from: data), feed.status != "error",
                  feed.combinedRoutePath.wholeMatch(of: /\/all\/(l\/ls[0-9]{1,16}|p\/(ur[0-9]{1,16}|p\.[a-zA-Z0-9_-]{1,64}))/) != nil
            else { throw unavailable }

            // A ready feed may still be refreshing. Give it a minute before caching the last snapshot.
            var syncing = feed.syncing == true
            for attempt in 0...12 {
                if attempt > 0 { try await Task.sleep(for: .seconds(10)) }
                if syncing, let slug = feed.slug, slug.wholeMatch(of: /[a-zA-Z0-9_-]{1,64}/) != nil,
                   attempt < (feed.status == "ready" ? 6 : 12) {
                    if attempt == 0 { continue }
                    let progress = try? await request("/api/feeds/" + slug).0
                    try Task.checkCancellation()
                    let state = progress.flatMap { try? JSONDecoder().decode(Progress.self, from: $0) }
                    if state?.status == "error" { throw unavailable }
                    syncing = state?.syncing == true
                    if syncing { continue }
                }
                let page: (Data, HTTPURLResponse)
                do { page = try await request(feed.combinedRoutePath) }
                catch FoyerError.http(503, _) { continue }
                if page.1.statusCode == 202 { continue }
                guard let doc = try? JSONSerialization.jsonObject(with: page.0) as? [String: Any],
                      let rows = doc["titles"] as? [[String: Any]] else { throw unavailable }
                let entries = titles(rows)
                if entries.isEmpty { throw FoyerError.list("No films or series found on this IMDb list.") }
                return entries
            }
            throw FoyerError.list("Watcharr is still preparing this IMDb list. Refresh lists in a few minutes.")
        } catch FoyerError.http { throw unavailable }
        catch FoyerError.unauthorized { throw unavailable }
    }

    static func titles(_ rows: [[String: Any]]) -> [ListEntry] {
        var seen = Set<String>()
        return rows.compactMap { row in
            guard let id = row["imdbId"] as? String, id.wholeMatch(of: /tt[0-9]{7,9}/) != nil,
                  let app = row["app"] as? String, app == "radarr" || app == "sonarr",
                  seen.insert(id).inserted, var entry = ListParser.entry(row) else { return nil }
            entry.kind = app == "sonarr" ? .show : .movie
            return entry
        }
    }
}
