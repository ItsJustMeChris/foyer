import Foundation

/// How Foyer introduces itself to Plex. The client identifier must stay the same across
/// launches or every start shows up as a new device in the user's account.
public struct ClientIdentity: Sendable, Hashable {
    public var clientID: String
    public var product: String
    public var version: String
    public var platform: String
    public var platformVersion: String
    public var deviceName: String

    public init(clientID: String, product: String = "Foyer", version: String = "0.1.0",
                platform: String = "macOS", platformVersion: String, deviceName: String) {
        self.clientID = clientID
        self.product = product
        self.version = version
        self.platform = platform
        self.platformVersion = platformVersion
        self.deviceName = deviceName
    }

    public var headers: [String: String] {
        [
            "Accept": "application/json",
            "X-Plex-Client-Identifier": clientID,
            "X-Plex-Product": product,
            "X-Plex-Version": version,
            "X-Plex-Platform": platform,
            "X-Plex-Platform-Version": platformVersion,
            "X-Plex-Device": platform == "iOS" ? "iPhone" : "Mac",
            "X-Plex-Device-Name": deviceName,
            "X-Plex-Features": "external-media,indirect-media,hub-style-list",
        ]
    }
}

public enum FoyerError: LocalizedError, Sendable, Equatable {
    case http(Int, String?)
    case unauthorized
    case unreachable(String)
    case maintenance(String)
    case badResponse
    case playback(String)
    case list(String)

    public var errorDescription: String? {
        switch self {
        case .http(let code, let detail): detail.map { "\($0) (HTTP \(code))" } ?? "The server answered with HTTP \(code)."
        case .unauthorized: "Your Plex sign-in is no longer valid. Sign in again."
        case .unreachable(let name): "Can't reach \(name). Check that it's running and online."
        case .maintenance(let status): status
        case .badResponse: "The server sent a reply Foyer couldn't read."
        case .playback(let why): why
        case .list(let why): why
        }
    }
}

enum HTTP {
    /// Performs a request and maps failures onto `FoyerError`.
    static func data(_ request: URLRequest, session: URLSession, label: String) async throws -> (Data, HTTPURLResponse) {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .appTransportSecurityRequiresSecureConnection {
            throw FoyerError.list("The system blocked this connection. Try \(label) with https in place of http.")
        } catch is URLError {
            throw FoyerError.unreachable(label)
        }
        guard let http = response as? HTTPURLResponse else { throw FoyerError.badResponse }
        switch http.statusCode {
        case 200..<300: return (data, http)
        case 401: throw FoyerError.unauthorized
        case 503:
            struct Wrapper: Decodable { struct Body: Decodable { var title: String?; var status: String? }; var Response: Body }
            if let body = try? JSONDecoder().decode(Wrapper.self, from: data).Response, body.title == "Maintenance" {
                throw FoyerError.maintenance(body.status ?? "\(label) is starting up.")
            }
            throw FoyerError.http(503, nil)
        default: throw FoyerError.http(http.statusCode, nil)
        }
    }
}

extension URL {
    /// Appends query items, escaping `+` too: Plex reads a bare `+` as a space.
    func adding(_ query: [(String, String?)]) -> URL {
        guard var parts = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        let extra = query.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        parts.queryItems = (parts.queryItems ?? []) + extra
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        if parts.queryItems?.isEmpty == true { parts.query = nil }
        return parts.url ?? self
    }
}
