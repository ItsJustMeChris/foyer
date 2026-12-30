import Foundation

/// MPVKit's GnuTLS needs a PEM file. iOS doesn't expose its root certificate
/// list, so use the public Mozilla roots shipped inside the signed app.
/// Refresh VideoRoots.pem and its notice together from curl.se at release time.
@MainActor enum VideoTrust {
    static let pemFile: String? = Bundle.main.url(forResource: "VideoRoots", withExtension: "pem")?.path(percentEncoded: false)
}
