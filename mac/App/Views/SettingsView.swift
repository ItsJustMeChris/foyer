import FoyerKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        TabView {
            Tab("Playback", systemImage: "play.rectangle") { PlaybackSettings() }
            Tab("Subtitles", systemImage: "captions.bubble") { SubtitleSettings() }
            Tab("Channels", systemImage: "square.grid.2x2") { ChannelSettings() }
        }
        .frame(width: 540, height: 560)
    }
}

private struct PlaybackSettings: View {
    @AppStorage("autoplay") private var autoplay = true
    @AppStorage("hdr") private var hdr = true
    @Environment(AppModel.self) private var app
    @State private var player = PlayerModel.shared

    var body: some View {
        @Bindable var app = app
        @Bindable var player = player
        Form {
            Section {
                Toggle("Show each title once", isOn: $app.mergesCopies)
                Picker("Play first", selection: $app.preference) { ForEach(VersionPreference.allCases) { Text($0.label).tag($0) } }.disabled(!app.mergesCopies)
                Text("When a film or series is in several libraries, Foyer shows one poster and plays this copy. You can still pick another on its page or in the player.").font(.callout).foregroundStyle(.secondary)
            }
            if app.personal != nil {
                Picker("Quality", selection: Binding(get: { player.quality }, set: { player.selectQuality($0) })) { ForEach(PlaybackQuality.allCases) { Text($0.label).tag($0) } }
                Text("Original plays the file as it is. The rest ask your server to convert it, which helps on slow connections.").font(.callout).foregroundStyle(.secondary)
            }
            Toggle("Play the next episode automatically", isOn: $autoplay)
            Section {
                Toggle("Find missing intros with TheIntroDB", isOn: $player.useIntroDB)
                Text("Shows Skip Intro when a match is found. Sends the film or series ID, episode numbers and runtime to TheIntroDB.").font(.callout).foregroundStyle(.secondary)
            }
            Toggle("Use HDR on displays that support it", isOn: $hdr)
            Text("Applies the next time you start a video.").font(.callout).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct SubtitleSettings: View {
    @AppStorage("subtitleSize") private var size = 1.0
    @AppStorage("subtitleColor") private var color = "#FFFFFF"
    @AppStorage("subtitleBackground") private var background = false

    var body: some View {
        Form {
            Slider(value: $size, in: 0.6...2, step: 0.1) { Text("Size") }
            ColorPicker("Colour", selection: Binding(get: { Color(hex: color) }, set: { color = $0.hex }), supportsOpacity: false)
            Toggle("Dark box behind the text", isOn: $background)
            Section {
                Text("What did you do before the lights went down?").font(.system(size: 20 * size, weight: .medium)).foregroundStyle(Color(hex: color)).padding(.horizontal, 8)
                    .background(background ? .black.opacity(0.7) : .clear).shadow(color: background ? .clear : .black, radius: 2).frame(maxWidth: .infinity, minHeight: 90).background(Color(hex: "#3A4A57"), in: .rect(cornerRadius: 8))
            }
        }
        .formStyle(.grouped)
        .onChange(of: [String(size), color, String(background)]) { PlayerModel.shared.applySubtitleStyle() }
    }
}

private struct ChannelSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage("channelIntros") private var intros = true
    @State private var exporting = false
    @State private var importing = false
    @State private var confirmingReset = false

    var body: some View {
        @Bindable var app = app
        Form {
            Toggle("Play a channel's opening the first time you go in", isOn: $intros)
            Section("Optional keys") {
                SecureField("TMDB key", text: $app.credentials.tmdbKey)
                TextField("Region", text: $app.credentials.region)
                Text("With a free TMDB key, the streaming channels cover each service's whole catalogue in your region instead of the latest few hundred titles.").font(.callout).foregroundStyle(.secondary)
                SecureField("Trakt client ID", text: $app.credentials.traktClientID)
                TextField("Radarr address", text: $app.credentials.radarrURL, prompt: Text("http://192.168.1.10:7878"))
                SecureField("Radarr API key", text: $app.credentials.radarrKey)
                Button("Refresh Lists Now") { app.refreshChannels(refetch: true); app.show("Refreshing channels") }
            }
            Section("Channel pack") {
                HStack {
                    Button("Export…") { exporting = true }
                    Button("Import…") { importing = true }
                    Spacer()
                    Button("Restore Defaults") { confirmingReset = true }
                }
                Text("A pack holds your channels, never your keys. The web app reads the same file.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileExporter(isPresented: $exporting, document: PackDocument(channels: app.channels), contentType: .json, defaultFilename: "Foyer channels") { _ in }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard let url = try? result.get() else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let pack = try? JSONDecoder().decode(ChannelPack.self, from: Data(contentsOf: url)) else { app.show("That file isn't a channel pack."); return }
            for channel in pack.channels { if let i = app.channels.firstIndex(where: { $0.id == channel.id }) { app.channels[i] = channel } else { app.channels.append(channel) } }
            app.refreshChannels()
        }
        .confirmationDialog("Replace your channels with the defaults?", isPresented: $confirmingReset) {
            Button("Replace Channels", role: .destructive) { app.channels = ChannelPack.presets; app.refreshChannels() }
        } message: { Text("Channels you've made or edited will be lost. Export them first if you want to keep them.") }
    }
}

private nonisolated struct PackDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    var channels: [Channel]
    init(channels: [Channel]) { self.channels = channels }
    init(configuration: ReadConfiguration) throws {
        channels = try JSONDecoder().decode(ChannelPack.self, from: configuration.file.regularFileContents ?? Data()).channels
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return FileWrapper(regularFileWithContents: try encoder.encode(ChannelPack(channels: channels)))
    }
}
