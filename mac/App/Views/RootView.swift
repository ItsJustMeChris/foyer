import FoyerKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            switch app.phase {
            case .ready: BrowserView()
            case .launching: Color.house.ignoresSafeArea()
            default:
                if app.route == .live { LiveTVView(standalone: true) } else { SignInView() }
            }
        }
        .overlay(alignment: .bottom) {
            if let notice = app.notice {
                Text(notice).font(.system(size: 13, weight: .medium)).padding(.horizontal, 18).padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule).padding(.bottom, 24).frame(maxWidth: 560)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .openLivePlayerDemo)) { _ in openWindow(id: "live-player") }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .openPlayerWindow)) { _ in PlayerChrome.shared.present(app: app) }
    }
}

private struct BrowserView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: Channel?
    @State private var switchingTo: PlexUser?

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            List(selection: $app.route) {
                Section {
                    Label("Home", systemImage: "house").tag(Route.home)
                    Label("Search", systemImage: "magnifyingglass").tag(Route.search)
                    Label("Live TV", systemImage: "antenna.radiowaves.left.and.right").tag(Route.live)
                    if app.canUseWatchlist { Label("Watchlist", systemImage: "bookmark").tag(Route.watchlist) }
                }
                Section("Library") {
                    ForEach(app.sections) { section in
                        Label(section.title, systemImage: section.type == "show" ? "tv" : "film").tag(Route.library(section))
                    }
                    if app.personal != nil { Label("Playlists", systemImage: "list.and.film").tag(Route.playlists) }
                }
                if app.server != nil {
                    Section {
                        ForEach(app.channels) { channel in
                            ChannelRow(channel: channel).tag(Route.channel(channel.id))
                                .contextMenu {
                                    Button("Edit Channel…") { editing = channel }
                                    Divider()
                                    Button("Remove Channel", role: .destructive) { app.delete(channel) }
                                }
                        }
                        .onMove { app.channels.move(fromOffsets: $0, toOffset: $1) }
                        Button { editing = Channel(name: "") } label: { Label("Add Channel", systemImage: "plus") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    } header: {
                        HStack {
                            Text("Channels")
                            if app.isIndexing { ProgressView().controlSize(.mini).help("Matching lists to your library") }
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
            .safeAreaInset(edge: .bottom) { AccountMenu(switchingTo: $switchingTo) }
        } detail: {
            NavigationStack(path: $app.path) {
                RouteView(route: app.route ?? .home, edit: { editing = $0 })
                    .navigationDestination(for: Destination.self) { DestinationView(destination: $0) }
            }
        }
        .sheet(item: $editing) { ChannelEditor(channel: $0) }
        .sheet(item: $switchingTo) { user in PinSheet(user: user) }
    }
}

private struct ChannelRow: View {
    @Environment(AppModel.self) private var app
    let channel: Channel
    var body: some View {
        let count = app.contents[channel.id]?.ratingKeys.count
        Label {
            Text(channel.name)
        } icon: {
            RoundedRectangle(cornerRadius: 4).fill(Color(hex: channel.accent)).frame(width: 16, height: 16)
                .overlay { Text(channel.name.prefix(1)).font(.system(size: 10, weight: .heavy)).foregroundStyle(Color(hex: channel.accent).legibleInk) }
        }
        .badge(count.map { Text("\($0)") })
        .opacity(count == 0 ? 0.5 : 1)
    }
}

private struct RouteView: View {
    @Environment(AppModel.self) private var app
    let route: Route
    let edit: (Channel) -> Void

    var body: some View {
        switch route {
        case .home: HomeView()
        case .live: LiveTVView()
        case .search: SearchView()
        case .watchlist: WatchlistView()
        case .playlists: PlaylistsView()
        case .library(let section): LibraryView(section: section).id(section.id)
        case .channel(let id):
            if let channel = app.channels.first(where: { $0.id == id }) { ChannelView(channel: channel, edit: { edit(channel) }).id(id) }
        }
    }
}

private struct DestinationView: View {
    let destination: Destination
    var body: some View {
        switch destination {
        case .item(let item): ItemView(item: item).id(item.ratingKey)
        case .person(let person): PersonView(person: person)
        case .hub(let title, let keys): HubView(title: title, keys: keys)
        case .grid(let title, let items): PosterGridPage(title: title, items: items)
        }
    }
}

private struct AccountMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openSettings) private var openSettings
    @Binding var switchingTo: PlexUser?

    var body: some View {
        Menu {
            Section("Server") {
                ForEach(app.servers) { server in
                    Toggle(server.owned ? server.name : "\(server.name) (\(server.sourceTitle ?? "shared"))", isOn: Binding(
                        get: { server.id == app.server?.id },
                        set: { _ in if server.id != app.server?.id { Task { await app.connect(server) } } }))
                }
            }
            if app.homeUsers.count > 1 {
                Section("Switch user") {
                    ForEach(app.homeUsers.filter { $0.uuid != app.user?.uuid }) { user in
                        Button(user.title) {
                            if user.protected { switchingTo = user }
                            else { Task { do { try await app.switchUser(user, pin: nil) } catch { app.report(error) } } }
                        }
                    }
                }
            }
            Divider()
            Button("Settings…") { openSettings() }
            Button("Sign Out") { app.signOut() }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(app.user?.title ?? app.server?.provider.rawValue ?? "Guest").font(.system(size: 12, weight: .semibold))
                HStack(spacing: 4) {
                    Text(app.server?.name ?? "")
                    if app.server?.isLocal == false { Image(systemName: "globe").help("Connected remotely") }
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 12)
    }
}

private struct PinSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let user: PlexUser
    @State private var pin = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 14) {
            Text("PIN for \(user.title)").font(.headline)
            SecureField("4 digits", text: $pin).textFieldStyle(.roundedBorder).frame(width: 140).multilineTextAlignment(.center).onSubmit(submit)
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Switch", action: submit).keyboardShortcut(.defaultAction).disabled(pin.count < 4 || working)
            }
        }
        .padding(24)
    }

    private func submit() {
        working = true
        Task {
            do { try await app.switchUser(user, pin: pin); dismiss() } catch { self.error = error.localizedDescription; pin = "" }
            working = false
        }
    }
}

struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var pinUser: PlexUser?
    @State private var configuringKino = false
    @State private var kinoID = ""
    @State private var kinoSecret = ""

    var body: some View {
        ZStack {
            AmbientBackground(colors: UltraBlurColors.lobby, strength: 0.5)
            VStack(spacing: 22) {
                Text("FOYER").font(.billing(120, .black)).tracking(2).foregroundStyle(Color.ivory)
                switch app.phase {
                case .kinoApproval(let code, let url):
                    message("Activate Foyer on Kino.watch", "Enter this code in your browser to finish signing in.")
                    Text(code).font(.system(size: 32, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                    HStack {
                        Link("Open Kino.watch", destination: url)
                        Button("Cancel") { app.cancelSignIn() }.buttonStyle(.quiet)
                    }
                case .waitingForBrowser(let url):
                    message("Approve Foyer in your browser", "Sign in at app.plex.tv in the window that just opened. Foyer continues on its own once you've approved it.")
                    HStack {
                        Button("Open the page again") { NSWorkspace.shared.open(url) }.buttonStyle(.quiet)
                        Button("Cancel") { app.cancelSignIn() }.buttonStyle(.quiet)
                    }
                case .choosingUser:
                    message("Who's watching?", nil)
                    HStack(spacing: 12) {
                        ForEach(app.homeUsers) { user in
                            Button(user.title) {
                                if user.protected { pinUser = user }
                                else { Task { do { try await app.switchUser(user, pin: nil) } catch { app.report(error) } } }
                            }.buttonStyle(.quiet)
                        }
                    }
                case .connecting: ProgressView("Connecting to your server").tint(.white)
                case .failed(let why):
                    message("Couldn't connect", why)
                    HStack {
                        Button("Try again") { Task { await app.openAccount() } }.buttonStyle(.primaryAction)
                        ForEach(app.servers.prefix(4)) { server in Button(server.name) { Task { await app.connect(server) } }.buttonStyle(.quiet) }
                        Button("Sign out") { app.signOut() }.buttonStyle(.quiet)
                    }
                default:
                    message("Your films, series and live TV.", "Choose a provider or connect your own playlist.")
                    HStack {
                        Button("Sign in with Plex") { app.signIn() }.buttonStyle(.primaryAction)
                        Button("Sign in with Kino.watch") {
                            if let config = app.kinoConfig { app.signInKino(id: config.0, secret: config.1) }
                            else { configuringKino = true }
                        }.buttonStyle(.quiet)
                    }
                    HStack {
                        ForEach(ProviderKind.allCases.filter { !$0.available }) { provider in
                            Text(provider.rawValue + " · Coming soon").foregroundStyle(.secondary)
                        }
                    }
                    Button("Live TV", systemImage: "antenna.radiowaves.left.and.right") { app.route = .live }.buttonStyle(.quiet)
                    Button("Configure Kino.watch…") { configuringKino = true }.buttonStyle(.plain)
                    #if DEBUG
                    Button("Open the demo library") { Task { await app.openDemo() } }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.6))
                    #endif
                }
            }
            .padding(40)
        }
        .sheet(item: $pinUser) { PinSheet(user: $0) }
        .sheet(isPresented: $configuringKino, onDismiss: { kinoSecret = "" }) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Kino.watch").font(.title.bold())
                Text("Enter the OAuth credentials issued to Foyer. Your Kino.watch account sign-in happens in your browser.")
                Link("Kino developer registration", destination: URL(string: "https://kinoapi.com/authentication.html")!)
                TextField("Client ID", text: $kinoID)
                SecureField("Client secret", text: $kinoSecret)
                HStack {
                    Spacer()
                    Button("Cancel") { configuringKino = false }.keyboardShortcut(.cancelAction)
                    Button("Continue") { configuringKino = false; app.signInKino(id: kinoID, secret: kinoSecret) }
                        .disabled(kinoID.isEmpty || kinoSecret.isEmpty).keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 420)
        }
    }

    private func message(_ title: String, _ detail: String?) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
            if let detail { Text(detail).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).frame(maxWidth: 420) }
        }
    }
}

extension UltraBlurColors {
    /// Velvet and lamplight, for screens with no artwork of their own.
    static let lobby = UltraBlurColors(topLeft: "2B0E14", topRight: "5A1A1E", bottomRight: "8A4B22", bottomLeft: "14080C")
}
