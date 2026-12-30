import Foundation
import Network
import Testing
@testable import FoyerKit

/// Exercise the real HTTP transport without running the demo or contacting a provider.
@Test(.timeLimit(.minutes(1))) func httpProviderReads() async throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    let listener = try NWListener(using: parameters)
    defer { listener.cancel() }
    let (ports, ready) = AsyncThrowingStream<UInt16, Error>.makeStream()
    listener.stateUpdateHandler = { [weak listener] state in
        switch state {
        case .ready:
            if let port = listener?.port { ready.yield(port.rawValue) }
            ready.finish()
        case .failed(let error), .waiting(let error): ready.finish(throwing: error)
        default: break
        }
    }
    listener.newConnectionHandler = { connection in
        connection.start(queue: .global())
        // Twenty bytes include the full path for every fixture below.
        connection.receive(minimumIncompleteLength: 20, maximumLength: 8192) { data, _, _, _ in
            guard let data else { connection.cancel(); return }
            let path = String(decoding: data, as: UTF8.self).split(separator: " ").dropFirst().first
            var status = "200 OK", body = Data()
            switch path {
            case "/redirect": status = "302 Found\r\nLocation: /stations"
            case "/stations": body = Data("[1,2,3]".utf8)
            case "/large": body = Data(repeating: 65, count: (1 << 20) + 1)
            case "/denied": status = "403 Forbidden"
            default: status = "503 Service Unavailable"
            }
            let header = "HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
    listener.start(queue: .global())
    var iterator = ports.makeAsyncIterator()
    let boundPort = try await iterator.next()
    let port = try #require(boundPort)
    let server = try #require(URL(string: "http://127.0.0.1:\(port)"))
    func read(_ path: String) async throws -> Data {
        try await LiveNetwork.read(server.appending(path: path), maxMB: 1)
    }

    #expect(try await read("redirect") == Data("[1,2,3]".utf8))
    // Both reserved .localhost names resolve on this machine. Neither requires
    // a build-time exception or a change to the saved account.
    for host in ["first-provider.localhost", "another-provider.localhost"] {
        let url = try #require(URL(string: "http://\(host):\(port)/redirect"))
        #expect(try await LiveNetwork.read(url, maxMB: 1) == Data("[1,2,3]".utf8))
    }
    await #expect(throws: LiveError.account) { try await read("denied") }
    await #expect(throws: LiveError.response(503)) { try await read("unavailable") }
    await #expect(throws: LiveError.limit) { try await read("large") }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await LiveNetwork.read(server.appending(path: "stations"), maxMB: 1)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}
