import FoyerKit
import SwiftUI
import UniformTypeIdentifiers

struct PhoneChannelEditor: View {
    private enum ImportKind { case list, clip }
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Channel
    @State private var address = ""
    @State private var studios = ""
    @State private var providerID = ""
    @State private var preview: ChannelContents?
    @State private var matching = false
    @State private var radarr: [RadarrList] = []
    @State private var collections: [MediaItem] = []
    @State private var error: String?
    @State private var exportPage: URL?
    @State private var picking: ImportKind = .list
    @State private var importing = false
    @State private var reading = false
    @State private var pendingClip: URL?
    @State private var confirmingDelete = false
    @State private var playing = false
    private let isNew: Bool

    init(channel: Channel) {
        _draft = State(initialValue: channel)
        isNew = channel.name.isEmpty && channel.sources.isEmpty
    }

    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var display: Channel {
        var copy = draft
        copy.name = name.isEmpty ? "Your channel" : name
        if copy.wordmark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { copy.wordmark = copy.name }
        return copy
    }
    private var clip: URL? { pendingClip ?? AppModel.clip(draft.id) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ChannelFace(channel: display, art: sampleArt)
                        .aspectRatio(2.2, contentMode: .fit)
                        .listRowInsets(EdgeInsets())
                } footer: { previewStatus }
                appearance
                sources
                opening
                if !isNew {
                    Section {
                        Button("Delete channel", role: .destructive) { confirmingDelete = true }
                            .confirmationDialog("Delete this channel?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                                Button("Delete channel", role: .destructive) { app.delete(draft); dismiss() }
                            } message: { Text("Titles stay in your library.") }
                    }
                }
            }
            .navigationTitle(isNew ? "New channel" : "Edit channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(reading) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Create" : "Save", action: save)
                        .disabled(name.isEmpty || draft.sources.isEmpty || reading || (draft.playedOpening == .clip && clip == nil))
                }
            }
            .fullScreenCover(isPresented: $playing) {
                PhoneChannelOpening(channel: display, clip: display.playedOpening == .clip ? clip : nil) {
                    playing = false
                }.ignoresSafeArea()
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: types, onCompletion: receive)
            .alert("Channel", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
            .task(id: draft.sources) {
                preview = nil
                matching = false
                guard !draft.sources.isEmpty, app.personal != nil else { return }
                matching = true
                do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
                let result = await app.preview(draft)
                guard !Task.isCancelled else { return }
                preview = result
                matching = false
            }
            .task {
                if !app.credentials.radarrKey.isEmpty && app.server?.id != "foyer-demo" {
                    radarr = (try? await ListFetcher(credentials: app.credentials).radarrLists()) ?? []
                }
                guard let server = app.personal, collections.isEmpty else { return }
                var loaded: [MediaItem] = []
                for section in app.sections {
                    guard !Task.isCancelled else { return }
                    loaded += (try? await server.collections(section: section.key)) ?? []
                }
                if !Task.isCancelled { collections = loaded }
            }
            .onDisappear { if !playing && !importing { discardPendingClip() } }
        }
        .interactiveDismissDisabled(reading)
    }

    private var types: [UTType] {
        if picking == .clip { return [.movie, .mpeg4Movie, .quickTimeMovie] }
        return [.json, .commaSeparatedText, .plainText, .xml] + ["rss", "atom"].compactMap { UTType(filenameExtension: $0) }
    }

    private var sampleArt: String? {
        guard let preview else { return nil }
        for key in preview.ratingKeys.prefix(20) {
            if let path = app.index[key]?.art { return path }
        }
        return nil
    }

    @ViewBuilder private var previewStatus: some View {
        if matching {
            ProgressView("Matching titles…")
        } else if let preview {
            Text("\(preview.ratingKeys.count.formatted()) in your library · \(preview.missing.count.formatted()) unmatched")
            ForEach(Array(preview.errors.enumerated()), id: \.offset) { _, reason in Text(reason).foregroundStyle(.orange) }
        } else if app.server?.provider == .kino {
            Text("Kino.watch matches titles from lists when you open this channel.")
        } else {
            Text("Name your channel and add at least one source.")
        }
    }

    private var appearance: some View {
        Section("Appearance") {
            TextField("Channel name", text: $draft.name)
                .onChange(of: draft.name) { old, new in if draft.wordmark == old || draft.wordmark.isEmpty { draft.wordmark = new } }
            TextField("Wordmark", text: $draft.wordmark)
            Picker("Lettering", selection: $draft.style) {
                ForEach(Channel.Style.allCases, id: \.self) { style in Text(style.rawValue.capitalized).tag(style) }
            }
            ColorPicker("Accent", selection: color(\.accent), supportsOpacity: false)
            ColorPicker("Background", selection: color(\.ink), supportsOpacity: false)
        }
    }

    private func color(_ path: WritableKeyPath<Channel, String>) -> Binding<Color> {
        Binding(get: { Color(hex: draft[keyPath: path]) }, set: { color in
            let resolved = color.resolve(in: EnvironmentValues())
            let bytes = [resolved.red, resolved.green, resolved.blue].map { max(0, min(255, Int(($0 * 255).rounded()))) }
            draft[keyPath: path] = String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
        })
    }

    private var sources: some View {
        Section {
            ForEach(Array(draft.sources.enumerated()), id: \.offset) { index, source in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(source.label).lineLimit(2)
                        Text(detail(source)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { draft.sources.remove(at: index) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Remove " + source.label)
                }
            }
            HStack {
                TextField("List link, IMDb ID or feed", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(addAddress)
                Button("Add", action: addAddress).disabled(address.isEmpty).buttonStyle(.borderless)
            }
            if let exportPage { Link("Open the list to export it", destination: exportPage) }
            if app.personal != nil {
                HStack {
                    TextField("Studios, separated by commas", text: $studios).onSubmit(addStudios)
                    Button("Add", action: addStudios).disabled(studios.isEmpty).buttonStyle(.borderless)
                }
                if !collections.isEmpty {
                    Menu("Add a Plex collection") {
                        ForEach(collections) { collection in
                            Button(collection.title) { append(.collection(ratingKey: collection.ratingKey, title: collection.title)) }
                        }
                    }
                }
            }
            if !radarr.isEmpty {
                Menu("Add a Radarr list") {
                    ForEach(radarr) { list in Button(list.name) { append(.radarr(listID: list.id, name: list.name)) } }
                }
            }
            if !app.credentials.tmdbKey.isEmpty {
                HStack {
                    TextField("TMDB streaming provider ID", text: $providerID).keyboardType(.numberPad)
                    Button("Add") {
                        if let id = Int(providerID), id > 0 {
                            append(.tmdb(provider: id))
                            providerID = ""
                        }
                    }.disabled((Int(providerID) ?? 0) <= 0).buttonStyle(.borderless)
                }
            }
            Button("Import a title list", systemImage: "square.and.arrow.down") { pick(.list) }.disabled(reading)
        } header: {
            Text("Sources")
        } footer: {
            Text("Use public IMDb, MDBList, Trakt or TMDB links, RSS feeds, and CSV or JSON files. Foyer sends public IMDb list links to Watcharr for matching.")
        }
    }

    private func detail(_ source: ChannelSource) -> String {
        switch source {
        case .list(let url): ListLocation(url)?.provider.rawValue.uppercased() ?? "Web list"
        case .studio: "Studios"
        case .tmdb(let provider): "TMDB · \(provider) · \(app.credentials.region)"
        case .radarr: "Radarr"
        case .collection: "Plex collection"
        case .file(_, let entries): "\(entries.count.formatted()) imported titles"
        }
    }

    private func append(_ source: ChannelSource) {
        guard !draft.sources.contains(source) else { error = "That source is already in this channel."; return }
        draft.sources.append(source)
        if name.isEmpty { draft.name = source.label; draft.wordmark = source.label }
    }

    private func addAddress() {
        exportPage = nil
        guard let location = ListLocation(address) else { error = "Enter a list address or IMDb list ID."; return }
        guard location.provider != .unsupported else {
            exportPage = location.exportPage
            error = location.help ?? "This address isn’t a list."
            return
        }
        let canonical = location.provider == .imdb ? location.fetchURL?.absoluteString : nil
        append(.list(url: canonical ?? address.trimmingCharacters(in: .whitespacesAndNewlines)))
        address = ""
    }

    private func addStudios() {
        let names = studios.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return }
        append(.studio(names: names))
        studios = ""
    }

    private var opening: some View {
        Section {
            Picker("Opening", selection: Binding(get: { draft.playedOpening }, set: { choice in
                draft.opening = choice
                if choice == .clip && clip == nil { pick(.clip) }
            })) {
                ForEach(Opening.allCases) { choice in Text(choice.label).tag(choice) }
            }
            if draft.playedOpening == .clip {
                Button(clip == nil ? "Choose a clip" : "Change clip", systemImage: "film") { pick(.clip) }
                    .disabled(reading)
            }
            if draft.playedOpening != .none {
                Button("Preview opening", systemImage: "play.fill") { playing = true }
                    .disabled(reading || (draft.playedOpening == .clip && clip == nil))
            }
            if reading { ProgressView("Reading file…") }
        } header: {
            Text("Opening")
        } footer: {
            Text("A clip you choose stays on this iPhone. Foyer skips automatic openings when Reduce Motion is on.")
        }
    }

    private func pick(_ what: ImportKind) {
        picking = what
        importing = true
    }

    private func receive(_ result: Result<URL, any Error>) {
        guard case .success(let url) = result else { return }
        let kind = picking
        reading = true
        Task {
            defer { reading = false }
            do {
                if kind == .list {
                    let entries = try await Self.readList(url)
                    guard !entries.isEmpty else { error = "No titles found in this file."; return }
                    append(.file(name: url.lastPathComponent, entries: entries))
                } else {
                    let copy = try await Self.stageClip(url)
                    guard await isPlayableClip(copy) else {
                        try? FileManager.default.removeItem(at: copy)
                        error = "Choose an iPhone-compatible video such as an H.264 MP4."
                        return
                    }
                    discardPendingClip()
                    pendingClip = copy
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    @concurrent private static func readList(_ url: URL) async throws -> [ListEntry] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return ListParser.parse(try Data(contentsOf: url, options: .mappedIfSafe))
    }

    @concurrent private static func stageClip(_ url: URL) async throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let copy = URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension(url.pathExtension)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func discardPendingClip() {
        if let pendingClip { try? FileManager.default.removeItem(at: pendingClip) }
        pendingClip = nil
    }

    private func save() {
        let channel = display
        if channel.playedOpening == .clip, let pendingClip {
            do { try AppModel.setClip(pendingClip, for: channel.id) }
            catch { self.error = error.localizedDescription; return }
        }
        if pendingClip != nil || app.channels.first(where: { $0.id == channel.id })?.playedOpening != channel.playedOpening {
            app.introducedChannels.remove(channel.id)
        }
        app.save(channel)
        dismiss()
    }
}
