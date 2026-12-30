import FoyerKit
import SwiftUI

/// One direct stream at a time. Do not open a preview or run the on-demand
/// timeline/marker machinery for a live station.
@Observable
final class LivePlayer {
    private(set) var station: LiveStation?
    private(set) var core: MPVCore?
    private(set) var error: String?
    private(set) var paused = false
    private(set) var loading = false
    private(set) var tracks: [MPVTrack] = []
    var volume = 80.0 { didSet { core?.set("volume", volume) } }
    private var generation = UUID()
    @ObservationIgnored private var retiring: Task<Void, Never>?
    private var sleepBlock: NSObjectProtocol?

    func play(_ station: LiveStation, source: LiveSource, alternative: Bool = false) {
        stop()
        self.station = station
        loading = true
        // Never overlap streams when switching stations on a single-connection plan.
        let id = generation
        Task {
            await retiring?.value
            guard generation == id else { return }
            retiring = nil
            open(station, source: source, alternative: alternative)
        }
    }

    private func open(_ station: LiveStation, source: LiveSource, alternative: Bool) {
        guard let url = try? source.stream(station, alternative: alternative), let roots = TrustStore.pemFile else {
            error = "Couldn't prepare this stream."
            return
        }
        let id = generation
        var options = PlayerModel.subtitleOptions()
        // Xtream puts the account in the stream path. Keep crash diagnostics
        // and FFmpeg logging from echoing that path.
        options.merge(["volume": String(volume), "msg-level": "all=no", "tls-verify": "yes", "tls-ca-file": roots,
                       "network-timeout": "15", "cache-secs": "8", "demuxer-max-bytes": "48MiB",
                       "demuxer-max-back-bytes": "32MiB"]) { $1 }
        let engine = MPVCore(options: options) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self, generation == id else { return }
                switch event {
                case .loaded: loading = false; blockSleep(true)
                case .paused(let value): paused = value; blockSleep(!value)
                case .tracks(let value): tracks = value
                case .buffering(let value): loading = value
                case .ended: error = "The live stream ended."; blockSleep(false)
                case .failed:
                    if source.kind == .xtream, !alternative {
                        play(station, source: source, alternative: true)
                    } else {
                        error = "Couldn't play this station. Try another station or check the provider's connection limit."
                        blockSleep(false)
                    }
                default: break
                }
            }
        }
        core = engine
        guard engine.isReady else { error = "The player couldn't start."; return }
        engine.load(url, start: 0)
    }

    private func blockSleep(_ block: Bool) {
        if block, sleepBlock == nil {
            sleepBlock = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled], reason: "Watching live TV")
        } else if !block, let sleepBlock {
            ProcessInfo.processInfo.endActivity(sleepBlock)
            self.sleepBlock = nil
        }
    }

    func stop() {
        generation = UUID()
        if let engine = core {
            retiring = Task { await withCheckedContinuation { done in engine.shutdown { done.resume() } } }
        }
        core = nil
        station = nil
        tracks = []
        loading = false
        paused = false
        error = nil
        blockSleep(false)
    }
}

private struct LiveSurface: NSViewRepresentable {
    let core: MPVCore
    func makeNSView(context: Context) -> MPVHostView { MPVHostView(core) }
    func updateNSView(_ nsView: MPVHostView, context: Context) {}
}

struct LivePlayerWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var drawer = false
    @State private var visible = true
    @State private var hideTask: Task<Void, Never>?
    private var store: LiveTVStore { app.liveTV }
    private var player: LivePlayer { store.player }

    var body: some View {
        ZStack {
            Color.black
            if let core = player.core { LiveSurface(core: core).id(ObjectIdentifier(core)).allowsHitTesting(false) }
            if let station = player.station {
                if let error = player.error {
                    VStack(spacing: 14) {
                        Text(error)
                        Button("Retry") { store.play(station) }.buttonStyle(.primaryAction)
                    }.padding(32)
                } else if player.loading { ProgressView() }
                if visible || drawer || player.paused || player.error != nil {
                    VStack {
                        Spacer()
                        if drawer { switcher }
                        controls(station)
                    }.transition(.opacity)
                }
            }
        }
        .frame(minWidth: 580, minHeight: 340)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onContinuousHover { if case .active = $0 { wake() } }
        .onAppear { wake() }
        .onDisappear { hideTask?.cancel(); player.stop() }
        .onChange(of: player.station?.id) { _, id in
            if id == nil { dismissWindow(id: "live-player") } else { wake() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openPlayerWindow)) { _ in dismissWindow(id: "live-player") }
        .focusable().focusEffectDisabled()
        .onKeyPress(.space) { player.core?.set("pause", !player.paused); wake(); return .handled }
        .onKeyPress(.escape) {
            if drawer { drawer = false } else { dismissWindow(id: "live-player") }
            return .handled
        }
    }

    private func wake() {
        visible = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { withAnimation { visible = false } }
        }
    }

    private var switcher: some View {
        HStack {
            Spacer()
            VStack(alignment: .leading) {
                Text("On now").font(.title3.bold())
                if let catalogue = store.catalogue {
                    ScrollView {
                        LazyVStack(alignment: .leading) {
                            ForEach(store.matches, id: \.self) { i in
                                let station = catalogue.stations[i]
                                TVListing(station: station, guide: catalogue.guide) { listings, now in
                                    Button {
                                        store.play(station)
                                        drawer = false
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text([station.number, station.displayName, station.location, station.quality].compactMap { $0 }.joined(separator: "  ·  ")).bold()
                                            Text(listings.first(where: { $0.start <= now })?.title ?? station.group)
                                                .foregroundStyle(.secondary)
                                        }.lineLimit(1).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                            .background(.white.opacity(player.station?.id == station.id ? 0.15 : 0.04), in: .rect(cornerRadius: 8))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.id(store.revision)
                    }
                }
            }
            .frame(width: 250).frame(maxHeight: 390)
            .padding(16).background(.black.opacity(0.8), in: .rect(cornerRadius: 20))
        }.padding(.horizontal, 16).padding(.top, 36)
    }

    private func controls(_ station: LiveStation) -> some View {
        @Bindable var player = player
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.red)
                Text([station.number, station.displayName, station.location, station.quality].compactMap { $0 }.joined(separator: "  ·  ")).font(.title3.bold())
                if let catalogue = store.catalogue {
                    TVListing(station: station, guide: catalogue.guide) { listings, now in
                        Text(listings.first(where: { $0.start <= now }).map { "·   " + $0.title } ?? "")
                            .font(.title3).foregroundStyle(.secondary)
                    }.id(store.revision)
                }
            }.lineLimit(1)
            HStack(spacing: 18) {
                Button(player.paused ? "Play" : "Pause", systemImage: player.paused ? "play.fill" : "pause.fill") {
                    player.core?.set("pause", !player.paused)
                }.labelStyle(.iconOnly)
                Button("Go live", systemImage: "arrow.clockwise") { store.play(station) }.font(.headline)
                Slider(value: $player.volume, in: 0...100) { Image(systemName: "speaker.wave.2.fill") }.frame(width: 150)
                Spacer()
                trackMenu(type: "audio", icon: "waveform")
                trackMenu(type: "sub", icon: "captions.bubble")
                Button("Stations", systemImage: "list.bullet") { drawer.toggle() }.labelStyle(.iconOnly)
            }.buttonStyle(.plain).font(.title3)
        }.padding(24).background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
    }

    private func trackMenu(type: String, icon: String) -> some View {
        let options = player.tracks.filter { $0.type == type }
        return Menu {
            if type == "sub" { Button("Off") { player.core?.set("sid", "no") } }
            ForEach(options) { track in
                Button((track.selected ? "✓ " : "") + (track.title ?? track.lang ?? "Track \(track.id)")) {
                    player.core?.set(type == "sub" ? "sid" : "aid", String(track.id))
                }
            }
        } label: { Image(systemName: icon) }
            .menuStyle(.borderlessButton).fixedSize().disabled(options.isEmpty)
            .help(type == "sub" ? "Subtitles" : "Audio")
    }
}
