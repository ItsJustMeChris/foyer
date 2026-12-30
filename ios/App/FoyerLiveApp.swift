import FoyerKit
import SwiftUI
import Security

@main
struct FoyerLiveApp: App {
    @State private var tv = Television()
    @State private var library = AppModel()
    @State private var navigation = PhoneRouter()

    var body: some Scene {
        WindowGroup {
            FoyerPhone()
                .environment(tv)
                .environment(library)
                .environment(navigation)
                .preferredColorScheme(.dark)
                .tint(.ivory)
                .task {
                    await library.launch()
                    #if DEBUG
                    // A fixed local demo item lets the player run against a Plex
                    // fixture with its transcoder disabled, even as Home rotates.
                    let args = ProcessInfo.processInfo.arguments
                    if args.contains("--demo"), let i = args.firstIndex(of: "--demo-play"),
                       args.indices.contains(i+1), let key = Int(args[i+1]),
                       let server = library.server, server.id == "foyer-demo",
                       let item = try? await server.item(String(key)) {
                        navigation.play(item, restart: true)
                    }
                    #endif
                }
                .task { await tv.restore() }
        }
    }
}

struct LiveTab: View {
    @Environment(Television.self) private var tv
    // AVKit may temporarily hide Player when it presents the video fullscreen.
    // Only dismissing the station's own cover should end the live session.
    @State private var playback = LivePlayback()

    var body: some View {
        @Bindable var tv = tv
        Group {
            if let library = tv.library {
                Browser(library: library)
                    .id(tv.revision)
                    .fullScreenCover(item: $tv.playing, onDismiss: { playback.stop() }) { station in
                        Player(library: library, station: station, playback: playback)
                    }
            } else {
                Welcome()
            }
        }
        .background(Color.house.ignoresSafeArea())
        .sheet(isPresented: $tv.showSources) { SourceSheet(source: tv.source) }
    }
}

extension Color {
    init(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let value = UInt64(digits, radix: 16) ?? 0x0b0b0d
        self.init(.sRGB, red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
    static let house = Color(red: 0.043, green: 0.043, blue: 0.051)
    static let ivory = Color(red: 0.961, green: 0.945, blue: 0.914)
}
extension Font {
    static func billing(_ size: CGFloat) -> Font { .system(size: size, weight: .black).width(.compressed) }
}

@MainActor @Observable
final class Television {
    var library: LiveCatalogue?
    var sections: [String: LiveSection] = [:]
    var source = LiveSource()
    var revision = UUID()
    var favourites = Set<String>()
    var playing: LiveStation?
    var showSources = false
    var loading = false
    var error: String?
    private(set) var demo = false
    private var started = false

    private var favouriteKey: String { "favourites." + source.id.uuidString }

    func restore() async {
        guard !started else { return }
        started = true
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--live-demo") {
            demo = true
            let port = ProcessInfo.processInfo.environment["FOYER_LIVE_DEMO_PORT"].flatMap(UInt16.init) ?? 32500
            source.address = "http://127.0.0.1:\(port)"
            source.username = "demo"
            source.password = "demo"
            await connect(source, remember: false)
            if args.contains("--live-play") { playing = library?.stations.first }
            return
        }
        #endif
        if let saved = SourceStore.read() {
            source = saved
            await connect(saved, remember: false)
        }
    }

    func connect(_ input: LiveSource, remember: Bool) async {
        guard !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            var next = input
            if next.address != source.address || next.kind != source.kind || next.username != source.username {
                next.id = UUID()
            }
            let loaded = try await LiveCatalogue.load(next)
            try Task.checkCancellation()
            if remember && !demo {
                guard SourceStore.write(next) else {
                    error = "Unable to save the source in Keychain. Unlock your iPhone and try again."
                    return
                }
                if source.id != next.id { UserDefaults.standard.removeObject(forKey: favouriteKey) }
            }
            source = next
            sections = Dictionary(uniqueKeysWithValues: loaded.sections.map { ($0.id, $0) })
            favourites = Set(UserDefaults.standard.stringArray(forKey: favouriteKey) ?? [])
            library = loaded
            revision = UUID()
            showSources = false
        } catch {
            if !Task.isCancelled { self.error = (error as? LiveError ?? .network).localizedDescription }
        }
    }

    func remove() {
        guard demo || SourceStore.write(nil) else { error = "Unable to remove the source from Keychain."; return }
        UserDefaults.standard.removeObject(forKey: favouriteKey)
        source = LiveSource()
        favourites = []
        playing = nil
        library = nil
        sections = [:]
        showSources = false
        error = nil
    }

    func toggle(_ station: LiveStation) {
        if !favourites.insert(station.id).inserted { favourites.remove(station.id) }
        if !demo { UserDefaults.standard.set(Array(favourites), forKey: favouriteKey) }
    }
}

// Both playlist and guide URLs may contain credentials. Keep the entire source
// in a device-only Keychain item and store only station IDs in preferences.
enum SourceStore {
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.foyer.live", kSecAttrAccount: "source"]
    }
    static func read() -> LiveSource? {
        var request = query
        request[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(LiveSource.self, from: data)
    }
    static func write(_ source: LiveSource?) -> Bool {
        guard let source else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(source) else { return false }
        let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { return SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess }
        return status == errSecSuccess
    }
}

private struct Welcome: View {
    @Environment(Television.self) private var tv
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image("Doorway").resizable().frame(width: 90, height: 90).accessibilityHidden(true)
                Text("FOYER").font(.billing(66))
                if tv.loading {
                    ProgressView("Loading stations…")
                } else {
                    Text(tv.error ?? "Watch live TV with your own Xtream Codes account or M3U playlist.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(tv.source.address.isEmpty ? "Add IPTV source" : "Edit source") { tv.showSources = true }
                        .buttonStyle(.borderedProminent).controlSize(.large).foregroundStyle(Color.house)
                }
            }
            .foregroundStyle(Color.ivory)
            .padding(34)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical)
        }
        .background(RadialGradient(colors: [Color(red: 0.23, green: 0.09, blue: 0.11), .house],
                                   center: .top, startRadius: 0, endRadius: 560).ignoresSafeArea())
    }
}
