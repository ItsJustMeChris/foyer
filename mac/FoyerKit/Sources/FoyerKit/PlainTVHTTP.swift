#if os(macOS)
import Foundation
import LiveHTTP

/// The system HTTP client for explicitly unencrypted, user-supplied TV feeds.
/// Bound blocking downloads independently of the cooperative Swift executor.
enum PlainTVHTTP {
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "Foyer.LiveTV.HTTP"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 6
        return queue
    }()

    static func download(_ url: URL, maxMB: Int) async throws -> Data {
        guard url.scheme?.lowercased() == "http", url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { throw LiveError.address }
        let progress = Progress(totalUnitCount: 1)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    continuation.resume(with: Result { try read(url, maxMB: maxMB, progress: progress) })
                }
            }
        } onCancel: { progress.cancel() }
    }

    private static func read(_ url: URL, maxMB: Int, progress: Progress) throws -> Data {
        if progress.isCancelled { throw CancellationError() }
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let fd = Darwin.open(file.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw LiveError.network }
        defer {
            Darwin.close(fd)
            try? FileManager.default.removeItem(at: file)
        }
        var status = 0
        let result = TVHTTPGet(url.absoluteString, fd, maxMB << 20, { progress.isCancelled }, &status)
        if progress.isCancelled { throw CancellationError() }
        switch result {
        case TVHTTPDone: break
        case TVHTTPSize: throw LiveError.limit
        case TVHTTPTimeout: throw LiveError.timedOut
        case TVHTTPDNS: throw LiveError.hostUnavailable
        case TVHTTPTLS: throw LiveError.tls
        default: throw LiveError.network
        }
        if status == 401 || status == 403 { throw LiveError.account }
        guard (200..<300).contains(status) else { throw LiveError.response(status) }
        // Keep the same memory-mapped path as LiveNetwork's HTTPS downloads.
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw LiveError.network }
        return data
    }
}
#endif
