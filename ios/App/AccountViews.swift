import FoyerKit
import SafariServices
import SwiftUI
import UniformTypeIdentifiers

/// The browser owns both sign-in flows. Credentials for the viewer never enter a Foyer field.
private struct ApprovalPage: UIViewControllerRepresentable {
    let address: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: address)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct ConnectLibrary: View {
    @Environment(AppModel.self) private var app
    @Environment(PhoneRouter.self) private var router
    @State private var settingUp = false
    @State private var approval = false
    @State private var startedHere = false

    private var activation: URL? {
        switch app.phase {
        case .waitingForBrowser(let url), .kinoApproval(_, let url): url
        default: nil
        }
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Spacer(minLength: geometry.size.height > 560 ? geometry.size.height * 0.22 : 18)
                    Text("FOYER").font(.billing(86)).minimumScaleFactor(0.55).lineLimit(1)
                        .accessibilityLabel("Foyer")
                    actions
                    Button {
                        router.account = false
                        router.tab = .live
                    } label: {
                        Label("Live TV", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(.plain)
                    #if DEBUG
                    if app.phase == .signedOut {
                        Button("Open demo library") { Task { await app.openDemo() } }
                            .font(.callout).frame(maxWidth: .infinity).foregroundStyle(.secondary)
                    }
                    #endif
                }
                .padding(.horizontal, 26).padding(.bottom, 30)
                .frame(maxWidth: 560, minHeight: geometry.size.height, alignment: .bottom)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(Color.ivory)
        .background {
            Color.house.overlay(alignment: .trailing) {
                Image("WelcomeLandscape").resizable().scaledToFill().frame(maxHeight: .infinity).opacity(0.9)
            }
            .clipped()
            .overlay(LinearGradient(stops: [.init(color: .clear, location: 0.16),
                                            .init(color: .house.opacity(0.84), location: 0.52),
                                            .init(color: .house, location: 0.88)],
                                    startPoint: .top, endPoint: .bottom))
            .ignoresSafeArea()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !router.account { AccountButton() }
            }
        }
        .sheet(isPresented: $settingUp) { RegistrationForm() }
        .sheet(isPresented: $approval) {
            if let activation { ApprovalPage(address: activation).ignoresSafeArea() }
        }
        .onChange(of: app.phase) { _, phase in
            if case .waitingForBrowser = phase, startedHere { approval = true }
            if activation == nil { approval = false }
            if phase == .signedOut { startedHere = false }
        }
    }

    @ViewBuilder private var actions: some View {
        switch app.phase {
        case .launching, .connecting, .ready:
            ProgressView("Connecting to your library…").frame(maxWidth: .infinity, minHeight: 70)
            if app.phase == .connecting { cancel }
        case .signedOut:
            Text("Connect your film and series library, or go straight to live TV.")
                .font(.title3.weight(.medium)).lineSpacing(2).padding(.bottom, 7)
            primary("Sign in with Plex", icon: "play.fill") { startedHere = true; app.signIn() }
            Button {
                if let (id, secret) = app.kinoConfig { app.signInKino(id: id, secret: secret) }
                else { settingUp = true }
            } label: {
                Label("Sign in with Kino.watch", systemImage: "film").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(.white.opacity(0.12), in: .capsule)
            }.buttonStyle(.plain)
        case .choosingUser:
            Text("Who’s watching?").font(.title2.bold())
            ProfilePicker()
            cancel
        case .waitingForBrowser:
            Text("Approve Foyer in Plex, then return here to finish signing in.").font(.headline)
            primary("Open Plex", icon: "safari") { approval = true }
            cancel
        case .kinoApproval(let code, _):
            Text("Enter this code on Kino.watch to connect your account.").font(.headline)
            HStack {
                Text(code).font(.largeTitle.monospaced().bold()).textSelection(.enabled)
                Spacer()
                Button("Copy code", systemImage: "doc.on.doc") {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": code]],
                                                   options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                    app.show("Code copied")
                }.labelStyle(.iconOnly).frame(width: 44, height: 44)
            }
            primary("Open Kino.watch", icon: "safari") { approval = true }
            cancel
        case .failed(let message):
            Text(message).font(.headline).fixedSize(horizontal: false, vertical: true)
            if app.canRetry {
                primary("Retry", icon: "arrow.clockwise") { Task { await app.openAccount() } }
            }
            if app.servers.count > 1 {
                Menu("Choose a server") {
                    ForEach(app.servers) { server in
                        Button(server.name) { Task { await app.connect(server) } }
                    }
                }
            }
            Button(app.canRetry ? "Sign out" : "Back") { app.cancelSignIn() }
        }
    }

    private func primary(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.ivory, in: .capsule).foregroundStyle(Color.house)
        }.buttonStyle(.plain)
    }

    private var cancel: some View {
        Button("Cancel") { app.cancelSignIn() }.frame(maxWidth: .infinity, minHeight: 40)
    }
}

private struct ProfilePicker: View {
    @Environment(AppModel.self) private var app
    @State private var pending: PlexUser?
    @State private var pin = ""
    @State private var errorMessage: String?
    @State private var working = false

    var body: some View {
        ForEach(app.homeUsers, id: \.uuid) { profile in
            Button {
                if profile.protected { pending = profile; pin = "" }
                else { select(profile, pin: nil) }
            } label: {
                HStack {
                    Image(systemName: "person.circle.fill").font(.title2)
                    Text(profile.title)
                    Spacer()
                    if profile.protected { Image(systemName: "lock.fill").font(.footnote) }
                    if app.user?.uuid == profile.uuid { Image(systemName: "checkmark") }
                }.frame(minHeight: 38).contentShape(.rect)
            }.disabled(working)
        }
        .alert("PIN for " + (pending?.title ?? ""), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { profile in
            SecureField("PIN", text: $pin).keyboardType(.numberPad)
            Button("Continue") { select(profile, pin: pin); pin = "" }
            Button("Cancel", role: .cancel) { pin = "" }
        }
        if working { ProgressView("Switching profiles…") }
        if let errorMessage { Text(errorMessage).foregroundStyle(.red).font(.callout) }
    }

    private func select(_ next: PlexUser, pin: String?) {
        working = true
        errorMessage = nil
        Task {
            defer { working = false }
            do { try await app.switchUser(next, pin: pin) }
            catch { if !(error is CancellationError) { errorMessage = error.localizedDescription } }
        }
    }
}

private struct RegistrationForm: View {
    @Environment(PhoneRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @State private var id = ""
    @State private var secret = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Client ID", text: $id)
                    SecureField("Client secret", text: $secret)
                } header: { Text("Kino.watch app registration") }
                footer: {
                    Text("Use an app registration issued to Foyer. Enter your viewer account details only on Kino.watch. The app registration is saved in Keychain after approval.")
                }
                Link("Request a registration", destination: URL(string: "https://kinoapi.com/authentication.html")!)
            }
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .navigationTitle("Kino.watch").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") {
                        dismiss()
                        if router.account {
                            router.account = false
                            router.tab = .home
                        }
                        app.signInKino(id: id.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret)
                    }.disabled(id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || secret.isEmpty)
                }
            }
        }
    }
}

struct PhoneAccount: View {
    @Environment(AppModel.self) private var app
    @Environment(PhoneRouter.self) private var router
    @AppStorage("quality") private var quality = PlaybackQuality.original.rawValue
    @AppStorage("preferMPV") private var preferMPV = false
    @AppStorage("useIntroDB") private var intro = true
    @AppStorage("autoPlayNext") private var autoplay = true
    @AppStorage("channelIntros") private var openings = true
    @State private var confirm = false
    @State private var registration = false

    var body: some View {
        @Bindable var app = app
        Form {
            Section("Connected library") {
                if let provider = app.server {
                    LabeledContent("Account", value: app.user?.title ?? provider.provider.rawValue)
                    if app.servers.count > 1 {
                        Menu {
                            ForEach(app.servers) { server in
                                Button(server.name) { Task { await app.connect(server) } }
                            }
                        } label: { LabeledContent("Server", value: provider.name) }
                    } else {
                        LabeledContent("Server", value: provider.name)
                    }
                    if app.homeUsers.count > 1 {
                        NavigationLink("Switch profile") { List { ProfilePicker() }.navigationTitle("Profiles") }
                    }
                    if app.personal != nil {
                        LabeledContent("Access", value: provider.isLocal ? "Local" : "Remote")
                        Button { app.refreshIndex() } label: {
                            HStack {
                                Text(app.isIndexing ? "Indexing library…" : "Refresh library")
                                Spacer()
                                if app.isIndexing { ProgressView() }
                                else { Text(app.index.items.count.formatted()).foregroundStyle(.secondary) }
                            }
                        }.disabled(app.isIndexing)
                    }
                    Button("Sign out", role: .destructive) { confirm = true }
                } else {
                    Button("Connect a library") { router.tab = .home; router.account = false }
                    if app.phase == .signedOut {
                        Button("Configure Kino.watch") { registration = true }
                    }
                }
            }
            Section("Playback") {
                Toggle("Merge duplicate titles", isOn: $app.mergesCopies)
                Picker("Preferred copy", selection: $app.preference) {
                    ForEach(VersionPreference.allCases) { Text($0.label).tag($0) }
                }.disabled(!app.mergesCopies)
                if app.personal != nil {
                    Picker("Plex quality", selection: $quality) {
                        ForEach(PlaybackQuality.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                }
                Toggle("Always use mpv for originals", isOn: $preferMPV)
                Text("Original quality plays directly. Foyer uses mpv for MKV and unsupported tracks. AVPlayer supports AirPlay and Picture in Picture for compatible files. A bitrate limit asks Plex to convert.")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("Play next episode", isOn: $autoplay)
                Toggle("Find missing intros", isOn: $intro)
                Text("When a Skip Intro marker is missing, Foyer can send the title ID, runtime and episode numbers to TheIntroDB to search for one.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Channels") {
                Toggle("Play channel openings", isOn: $openings)
                NavigationLink("List services") { ListServices() }
                NavigationLink("Channel packs") { ChannelPacks() }
            }
            Section {
                Button {
                    router.tab = .live
                    router.account = false
                } label: { Label("Open Live TV", systemImage: "antenna.radiowaves.left.and.right") }
            } footer: {
                Text("Live TV keeps its own connection and favourites when you sign out of a library.")
            }
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $registration) { RegistrationForm() }
        .confirmationDialog("Sign out of this library?", isPresented: $confirm) {
            Button("Sign out", role: .destructive) { app.signOut() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct ListServices: View {
    @Environment(AppModel.self) private var app
    @State private var draft = ListCredentials()

    var body: some View {
        Form {
            Section {
                SecureField("TMDB API key", text: $draft.tmdbKey)
                TextField("Region", text: $draft.region)
            } header: { Text("TMDB") }
            Section("Trakt") { SecureField("Trakt client ID", text: $draft.traktClientID) }
            Section("Radarr") {
                TextField("Server URL", text: $draft.radarrURL).keyboardType(.URL)
                SecureField("API key", text: $draft.radarrKey)
            }
            Section {
                Button("Save and refresh lists") {
                    draft.region = draft.region.uppercased()
                    app.updateCredentials(draft)
                }
            } footer: {
                Text("Optional keys stay in Keychain on this iPhone. The TMDB region uses a two-letter country code.")
            }
        }
        .autocorrectionDisabled().textInputAutocapitalization(.never)
        .navigationTitle("List services")
        .onAppear { draft = app.credentials }
    }
}

private struct ChannelPacks: View {
    @Environment(AppModel.self) private var app
    @State private var importing = false
    @State private var exporting = false
    @State private var resetting = false
    @State private var pending: [Channel] = []

    var body: some View {
        Form {
            Section {
                Button("Import channels…") { importing = true }
                Button("Export channels…") { exporting = true }
                Button("Restore defaults", role: .destructive) { resetting = true }
            } footer: {
                Text("A pack includes channel settings and list URLs. Check for private addresses before sharing. Keys entered in List services and opening clips stay on this device.")
            }
        }
        .navigationTitle("Channel packs")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                let channels = try JSONDecoder().decode(ChannelPack.self, from: data).channels
                guard !channels.isEmpty, channels.allSatisfy({ AppModel.validChannelID($0.id) }) else { throw FoyerError.badResponse }
                pending = channels
            } catch { app.show("Choose a valid Foyer channel pack.") }
        }
        .fileExporter(isPresented: $exporting, document: PackFile(channels: app.channels), contentType: .json, defaultFilename: "Foyer channels") { result in
            if case .failure(let error) = result { app.report(error) }
        }
        .confirmationDialog("Restore the built-in channels?", isPresented: $resetting) {
            Button("Restore defaults", role: .destructive) {
                app.channels = ChannelPack.presets
                app.contents = [:]
                app.introducedChannels = []
                app.refreshChannels(refetch: true)
            }
        } message: { Text("Export your channels first if you want to keep your edits.") }
        .confirmationDialog("Import \(pending.count) channels?", isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }), presenting: pending) { imported in
            Button("Import") {
                var merged = app.channels
                for channel in imported {
                    if let i = merged.firstIndex(where: { $0.id == channel.id }) { merged[i] = channel }
                    else { merged.append(channel) }
                    app.contents[channel.id] = nil
                    app.introducedChannels.remove(channel.id)
                }
                app.channels = merged
                app.refreshChannels()
            }
        } message: { _ in Text("Channels with matching IDs will be replaced. Imported lists may connect to external services.") }
    }
}

private struct PackFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let channels: [Channel]
    init(channels: [Channel]) { self.channels = channels }
    init(configuration: ReadConfiguration) throws {
        channels = try JSONDecoder().decode(ChannelPack.self, from: configuration.file.regularFileContents ?? Data()).channels
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try JSONEncoder().encode(ChannelPack(channels: channels)))
    }
}
