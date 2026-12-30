import Foundation

public struct KinoTokens: Codable, Sendable {
    let access: String
    let refresh: String
    let expiry: Date
}

public struct KinoDevice: Decodable, Sendable {
    let code: String
    public let userCode: String
    let verificationUri: String?
    let interval: Int
    let expiresIn: Int
    public var activationURL: URL {
        if let verificationUri, let url = URL(string: verificationUri), url.scheme == "https",
           ["kino.watch", "kino.pub", "www.kino.watch", "www.kino.pub"].contains(url.host) { return url }
        return URL(string: "https://kino.watch/device")!
    }
}

public enum KinoError: LocalizedError {
    case expired, registration, unavailable, invalid, noVideo
    public var errorDescription: String? {
        switch self {
        case .expired: "Kino.watch sign-in expired. Sign in again."
        case .registration: "Check Foyer’s Kino.watch client ID and secret."
        case .unavailable: "Kino.watch couldn't complete the request. Check your connection and subscription."
        case .invalid: "Kino.watch returned an unexpected response."
        case .noVideo: "Kino.watch didn’t return a playable stream for this title."
        }
    }
}

/// A single OAuth device session. Parallel catalogue calls share a single token rotation.
public actor KinoClient {
    private let clientID: String
    private let secret: String
    private let session: URLSession
    private let save: @Sendable (KinoTokens) async -> Void
    private var tokens: KinoTokens?
    private var renewal: Task<KinoTokens, Error>?
    private let api = URL(string: "https://api.service-kp.com")!

    public init(clientID: String, secret: String, tokens: KinoTokens? = nil,
                session: URLSession = URLSession(configuration: .ephemeral),
                save: @escaping @Sendable (KinoTokens) async -> Void = { _ in }) {
        self.clientID = clientID; self.secret = secret; self.tokens = tokens; self.session = session; self.save = save
    }

    private struct Grant: Decodable {
        let accessToken: String?
        let refreshToken: String?
        let expiresIn: Int?
        let error: String?
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(type, from: data) } catch { throw KinoError.invalid }
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw KinoError.invalid }
            return (data, http.statusCode)
        } catch {
            try Task.checkCancellation()
            throw KinoError.unavailable
        }
    }

    private func oauth(_ grant: String, _ extra: [(String, String?)] = []) async throws -> Data {
        guard !clientID.isEmpty, !secret.isEmpty else { throw KinoError.registration }
        var request = URLRequest(url: api.appending(path: grant == "refresh_token" ? "oauth2/token" : "oauth2/device"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let query = api.adding([("client_id",clientID), ("client_secret",secret), ("grant_type",grant)] + extra)
        request.httpBody = Data((query.query(percentEncoded: true) ?? "").utf8)
        let (data, status) = try await send(request)
        let error = (try? decode(Grant.self, data))?.error
        if error == "authorization_pending" || error == "slow_down" { return data }
        if error == "invalid_client" { throw KinoError.registration }
        if status >= 500 { throw KinoError.unavailable }
        guard status == 200, error == nil else { throw grant == "device_code" ? KinoError.registration : KinoError.expired }
        return data
    }

    public func start() async throws -> KinoDevice {
        let data = try await oauth("device_code")
        return try decode(KinoDevice.self, data)
    }

    private func token(_ grant: Grant) throws -> KinoTokens {
        guard let access = grant.accessToken, !access.isEmpty, let refresh = grant.refreshToken ?? tokens?.refresh,
              !refresh.isEmpty, let ttl = grant.expiresIn, ttl > 0 else { throw KinoError.invalid }
        return KinoTokens(access: access, refresh: refresh, expiry: Date().addingTimeInterval(Double(ttl)))
    }

    public func approve(_ device: KinoDevice) async throws {
        let end = Date().addingTimeInterval(Double(device.expiresIn))
        var interval = max(1, device.interval)
        while Date() < end {
            try await Task.sleep(for: .seconds(interval))
            if Date() >= end { break }
            let data = try await oauth("device_token", [("code",device.code)])
            let grant = try decode(Grant.self, data)
            if grant.error == "authorization_pending" { continue }
            if grant.error == "slow_down" { interval += 5; continue }
            let value = try token(grant)
            try Task.checkCancellation()
            tokens = value
            await save(value)
            return
        }
        throw KinoError.expired
    }

    private func renew(_ previous: KinoTokens) async throws -> KinoTokens {
        let data = try await oauth("refresh_token", [("refresh_token",previous.refresh)])
        let value = try token(decode(Grant.self, data))
        tokens = value
        await save(value)
        return value
    }

    private func validToken(rejected: String? = nil) async throws -> KinoTokens {
        guard let tokens else { throw KinoError.expired }
        if tokens.access != rejected, tokens.expiry.timeIntervalSinceNow > 60 { return tokens }
        if let renewal { return try await renewal.value }
        let task = Task { try await renew(tokens) }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    func get(_ path: String, _ query: [(String, String?)] = []) async throws -> Data {
        var token = try await validToken()
        for attempt in 0...1 {
            let url = api.appending(path: "v1/" + path).adding(query + [("access_token",token.access)])
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, status) = try await send(request)
            if status == 401 && attempt == 0 { token = try await validToken(rejected: token.access); continue }
            guard status == 200 else { throw status == 401 ? KinoError.expired : KinoError.unavailable }
            return data
        }
        throw KinoError.expired
    }

    public func notifyDevice() async {
        guard let token = try? await validToken() else { return }
        var request = URLRequest(url: api.appending(path: "v1/device/notify").adding([("access_token",token.access)]))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        #if os(iOS)
        request.httpBody = Data("title=Foyer&hardware=iPhone&software=iOS".utf8)
        #else
        request.httpBody = Data("title=Foyer&hardware=Mac&software=macOS".utf8)
        #endif
        _ = try? await send(request)
    }
}
