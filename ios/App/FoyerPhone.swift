import FoyerKit
import SwiftUI

struct CinemaRequest: Identifiable {
    let id = UUID()
    let item: MediaItem
    let copy: Copy?
    let restart: Bool
    let queue: [MediaItem]
}

@MainActor @Observable
final class PhoneRouter {
    enum Section: String, Hashable { case home, library, live, channels, search }

    var tab: Section {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "foyer.tab") }
    }
    var playing: CinemaRequest?
    var account = false

    init() {
        let last = UserDefaults.standard.string(forKey: "foyer.tab").flatMap(Section.init(rawValue:))
        // An upgrade from the Live TV build should still open on the user's stations.
        tab = last ?? (SourceStore.read() == nil ? .home : .live)
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--live-demo") { tab = .live }
        if args.contains("--demo") { tab = .home }
        if let i = args.firstIndex(of: "--phone-tab"), args.indices.contains(i+1),
           let section = Section(rawValue: args[i+1]) { tab = section }
        #endif
    }

    func play(_ item: MediaItem, copy: Copy? = nil, restart: Bool = false, queue: [MediaItem] = []) {
        playing = CinemaRequest(item: item, copy: copy, restart: restart, queue: queue)
    }
}

struct FoyerPhone: View {
    @Environment(PhoneRouter.self) private var router
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            Tab("Home", systemImage: "house.fill", value: PhoneRouter.Section.home) {
                libraryTab { PhoneHome() }
            }
            Tab("Library", systemImage: "books.vertical.fill", value: .library) {
                libraryTab { PhoneLibrary() }
            }
            Tab("Live TV", systemImage: "antenna.radiowaves.left.and.right", value: .live) {
                LiveTab()
            }
            Tab("Channels", systemImage: "square.grid.2x2.fill", value: .channels) {
                libraryTab { PhoneChannels() }
            }
            Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) {
                libraryTab { PhoneSearch() }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .background(Color.house.ignoresSafeArea())
        .sheet(isPresented: $router.account) {
            NavigationStack {
                PhoneAccount().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { router.account = false } }
                }
            }
            .overlay(alignment: .bottom) { notice }
        }
        .fullScreenCover(item: $router.playing, onDismiss: {
            Task { await app.refreshHome() }
        }) { request in CinemaPlayer(request: request) }
        .onChange(of: app.phase) { _, new in
            if new == .ready { router.account = false }
            if new == .signedOut && router.tab != .live {
                router.account = false
                router.tab = .home
            }
        }
        .overlay(alignment: .bottom) { if !router.account { notice.padding(.bottom, 76) } }
    }

    @ViewBuilder private func libraryTab<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            Group {
                if app.phase == .ready && app.server != nil { content() }
                else if app.phase == .launching { ProgressView("Opening Foyer…") }
                else { ConnectLibrary() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.house.ignoresSafeArea())
        }
        .id(app.sessionID)
    }

    @ViewBuilder private var notice: some View {
        if let message = app.notice {
            Text(message).font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center).padding(.horizontal, 22).padding(.vertical, 12)
                .background(.ultraThickMaterial, in: .rect(cornerRadius: 19)).padding()
                .allowsHitTesting(false)
        }
    }
}

struct AccountButton: View {
    @Environment(PhoneRouter.self) private var router
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { router.account = true } label: {
            if let initial = app.user?.title.prefix(1), !initial.isEmpty {
                Text(initial.uppercased()).font(.headline.bold()).frame(width: 40, height: 40)
            } else {
                Image(systemName: "person.crop.circle.fill").font(.title2).frame(width: 40, height: 40)
            }
        }.accessibilityLabel("Account and settings")
    }
}
