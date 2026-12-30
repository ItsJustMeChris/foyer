import FoyerKit
import SwiftUI
import UniformTypeIdentifiers

struct ChannelEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Channel
    @State private var address = ""
    @State private var studios = ""
    @State private var addressProblem: String?
    @State private var exportPage: URL?
    @State private var preview: ChannelContents?
    @State private var previewing = false
    @State private var importing = false
    @State private var radarrLists: [RadarrList] = []
    @State private var collections: [MediaItem] = []
    /// Chosen but not saved yet. A temporary copy, since access to the original ends with the file dialog.
    @State private var clip: URL?
    @State private var clipProblem: String?
    @State private var choosingClip = false
    @State private var playing: UUID?
    private let isNew: Bool

    init(channel: Channel) {
        _draft = State(initialValue: channel)
        isNew = channel.name.isEmpty && channel.sources.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                form
                Divider()
                sample.frame(width: 270).padding(20)
            }
            Divider()
            HStack {
                if !isNew { Button("Remove Channel", role: .destructive) { app.delete(draft); dismiss() } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Channel" : "Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty || draft.sources.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 820, height: 600)
        .task(id: draft.sources) {
            guard !draft.sources.isEmpty else { preview = nil; return }
            previewing = true
            let result = await app.preview(draft)
            if !Task.isCancelled { preview = result; previewing = false }
        }
        .task {
            if !app.credentials.radarrKey.isEmpty { radarrLists = (try? await ListFetcher(credentials: app.credentials).radarrLists()) ?? [] }
            guard let server = app.personal else { return }
            for section in app.sections { collections += (try? await server.collections(section: section.key)) ?? [] }
        }
        #if DEBUG
        .onAppear { if let test = UserDefaults.standard.string(forKey: "testAddress") { address = test; addAddress() } }
        #endif
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .commaSeparatedText, .plainText, .xml] + ["rss", "atom"].compactMap { UTType(filenameExtension: $0) }, onCompletion: importFile)
    }

    private var form: some View {
        Form {
            Section("Titles come from") {
                ForEach(draft.sources, id: \.self) { source in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(source.label).lineLimit(1)
                            Text(kind(source)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove", systemImage: "minus.circle") { draft.sources.removeAll { $0 == source } }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    TextField("List address", text: $address, prompt: Text("Paste a list link or RSS feed")).onSubmit(addAddress)
                    Button("Add", action: addAddress).disabled(address.isEmpty)
                }
                if let addressProblem { Text(addressProblem).font(.callout).foregroundStyle(.orange) }
                if let exportPage {
                    HStack {
                        Link("Open the List", destination: exportPage)
                        Button("Import the File…") { importing = true }
                    }
                }
                HStack {
                    TextField("Studios", text: $studios, prompt: Text("A24, Neon")).onSubmit(addStudios)
                    Button("Add", action: addStudios).disabled(studios.isEmpty)
                }
                Text("Public IMDb lists and watchlists via Watcharr, MDBList, Trakt, TMDB, Letterboxd diaries, Plex watchlist feeds and other JSON or RSS lists.").font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Import a File…") { importing = true }
                    if !collections.isEmpty {
                        Menu("Plex Collection") { ForEach(collections) { c in Button(c.title) { add(.collection(ratingKey: c.ratingKey, title: c.title)) } } }.fixedSize()
                    }
                    if !radarrLists.isEmpty {
                        Menu("Radarr List") { ForEach(radarrLists) { l in Button(l.name) { add(.radarr(listID: l.id, name: l.name)) } } }.fixedSize()
                    }
                }
            }
            Section("Look") {
                TextField("Name", text: $draft.name).onChange(of: draft.name) { old, new in if draft.wordmark == old || draft.wordmark.isEmpty { draft.wordmark = new } }
                TextField("Wordmark", text: $draft.wordmark)
                Picker("Lettering", selection: $draft.style) { ForEach(Channel.Style.allCases, id: \.self) { Text($0.rawValue.capitalized) } }
                ColorPicker("Colour", selection: color(\.accent), supportsOpacity: false)
                ColorPicker("Background", selection: color(\.ink), supportsOpacity: false)
            }
            Section("Opening") {
                Picker("Plays on entering", selection: Binding(get: { draft.playedOpening }, set: choose)) {
                    ForEach(Opening.allCases.filter { $0 != .clip && $0 != .none }) { Text($0.label).tag($0) }
                    Divider()
                    Text(Opening.clip.label).tag(Opening.clip)
                    Text(Opening.none.label).tag(Opening.none)
                }
                if draft.playedOpening == .clip {
                    HStack {
                        Text(clip != nil || AppModel.clip(draft.id) != nil ? "Your clip is set" : "No clip chosen yet").foregroundStyle(.secondary)
                        Spacer()
                        Button("Choose a Clip…") { choosingClip = true }
                    }
                }
                if let clipProblem { Text(clipProblem).font(.callout).foregroundStyle(.orange) }
                Text("An MP4 or MOV of your own plays in full, with its sound. It stays on this Mac and isn't part of exported packs.").font(.callout).foregroundStyle(.secondary)
            }
            // Its own view: one view can only present one file dialog.
            .fileImporter(isPresented: $choosingClip, allowedContentTypes: [.mpeg4Movie, .quickTimeMovie, .movie], onCompletion: importClip)
        }
        .formStyle(.grouped)
    }

    private var sample: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                Color(hex: draft.ink)
                RadialGradient(colors: [Color(hex: draft.accent).opacity(0.7), .clear], center: .bottom, startRadius: 0, endRadius: 170)
                Text(draft.wordmark.isEmpty ? "Your channel" : draft.wordmark).font(.wordmark(draft.style, 34)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.4).padding(14)
            }
            .overlay { if let playing { OpeningCanvas(channel: draft) { withAnimation(.easeOut(duration: 0.4)) { self.playing = nil } }.id(playing).transition(.opacity) } }
            .frame(width: 270, height: 152).clipShape(.rect(cornerRadius: 12))
            if ![.clip, .none].contains(draft.playedOpening) { Button("Play Opening", systemImage: "play.fill") { playing = UUID() } }
            if previewing { ProgressView("Checking your library").controlSize(.small) }
            else if let preview {
                Text("\(preview.ratingKeys.count) in your library").font(.system(size: 15, weight: .semibold))
                if !preview.missing.isEmpty { Text("\(preview.missing.count) listed titles you don't have").foregroundStyle(.secondary) }
                ForEach(preview.errors, id: \.self) { Text($0).font(.callout).foregroundStyle(.orange) }
                HStack(spacing: 8) { ForEach(preview.ratingKeys.prefix(3).compactMap { app.index[$0] }) { Artwork(path: $0.poster, width: 82, height: 123).frame(width: 82, height: 123).clipShape(.rect(cornerRadius: 6)) } }
            } else if app.server?.provider == .kino {
                Text("Save to find matching titles on Kino.watch. Channels with only a studio source need a title list.").foregroundStyle(.secondary)
            } else { Text("Add a list, a studio or a file to see what matches.").foregroundStyle(.secondary) }
            Spacer()
        }
    }

    private func color(_ path: WritableKeyPath<Channel, String>) -> Binding<Color> {
        Binding(get: { Color(hex: draft[keyPath: path]) }, set: { draft[keyPath: path] = $0.hex })
    }

    private func kind(_ source: ChannelSource) -> String {
        switch source {
        case .list(let url): ListLocation(url).map { ["imdb": "IMDb via Watcharr", "mdblist": "MDBList", "trakt": "Trakt", "tmdb": "TMDB list", "feed": "RSS feed"][$0.provider.rawValue] ?? "Web list" } ?? "Web list"
        case .studio: "Studios in your library"
        case .tmdb: app.credentials.tmdbKey.isEmpty ? "Off until you add a TMDB key in Settings" : "Available in \(app.credentials.region)"
        case .radarr: "Radarr import list"
        case .collection: "Plex collection"
        case .file(_, let entries): "File with \(entries.count) titles"
        }
    }

    private func add(_ source: ChannelSource) { if !draft.sources.contains(source) { draft.sources.append(source) } }

    private func addAddress() {
        exportPage = nil
        guard let location = ListLocation(address) else { addressProblem = "That doesn't look like a web address."; return }
        if location.provider == .unsupported { addressProblem = location.help; exportPage = location.exportPage; return }
        addressProblem = nil
        let source = location.provider == .imdb ? location.fetchURL?.absoluteString : nil
        add(.list(url: source ?? address.trimmingCharacters(in: .whitespaces)))
        if draft.name.isEmpty { draft.name = location.name; draft.wordmark = location.name }
        address = ""
    }

    private func addStudios() {
        let names = studios.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !names.isEmpty { add(.studio(names: names)) }
        studios = ""
    }

    private func importFile(_ result: Result<URL, any Error>) {
        guard let url = try? result.get() else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let entries = (try? Data(contentsOf: url)).map(ListParser.parse) ?? []
        guard !entries.isEmpty else { addressProblem = "No titles found in \(url.lastPathComponent)."; return }
        (addressProblem, exportPage) = (nil, nil)
        address = ""
        add(.file(name: url.lastPathComponent, entries: entries))
        if draft.name.isEmpty { draft.name = url.deletingPathExtension().lastPathComponent; draft.wordmark = draft.name }
    }

    private func choose(_ opening: Opening) {
        draft.opening = opening
        playing = [.clip, .none].contains(opening) ? nil : UUID()
        if opening == .clip, clip == nil, AppModel.clip(draft.id) == nil { choosingClip = true }
    }

    private func importClip(_ result: Result<URL, any Error>) {
        guard let url = try? result.get() else { return }
        let copy = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension(url.pathExtension)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { try FileManager.default.copyItem(at: url, to: copy) } catch { clipProblem = error.localizedDescription; return }
        Task {
            if await isPlayableClip(copy) { clip = copy; clipProblem = nil }
            else { clipProblem = "macOS can't play \(url.lastPathComponent). An MP4 or MOV with H.264 or HEVC video works."; try? FileManager.default.removeItem(at: copy) }
        }
    }

    private func save() {
        if draft.wordmark.isEmpty { draft.wordmark = draft.name }
        if draft.opening == .clip, let clip {
            do { try AppModel.setClip(clip, for: draft.id) } catch { clipProblem = error.localizedDescription; return }
        }
        // Without a file there's nothing to play, so go back to what the channel had.
        if draft.opening == .clip, AppModel.clip(draft.id) == nil { draft.opening = nil }
        // Show off a changed opening straight away.
        if clip != nil || app.channels.first(where: { $0.id == draft.id })?.playedOpening != draft.playedOpening { app.introducedChannels.remove(draft.id) }
        app.save(draft)
        app.route = .channel(draft.id)
        dismiss()
    }
}
