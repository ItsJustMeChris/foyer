import FoyerKit
import SwiftUI
import AVKit

struct Player: View {
    let library: LiveCatalogue
    let station: LiveStation
    @Environment(\.dismiss) private var dismiss
    let playback: LivePlayback

    @Environment(\.verticalSizeClass) private var heightClass

    var body: some View {
        let landscape = heightClass == .compact
        GeometryReader { area in
            // Keep the AVKit controller in a single structural position. Rotation
            // changes its size, never the player item or the live connection.
            VStack(spacing: 0) {
                if !landscape { stationBar }
                picture
                    .frame(width: area.size.width,
                           height: landscape ? area.size.height : area.size.width * 9 / 16)
                if !landscape {
                    ScrollView { listings }
                }
            }
        }
        .ignoresSafeArea(edges: landscape ? .all : [])
        .statusBarHidden(landscape)
        .persistentSystemOverlays(landscape ? .hidden : .automatic)
        .foregroundStyle(Color.ivory)
        .background(Color.black.ignoresSafeArea())
        .onAppear { playback.start(library.source, station: station) }
    }

    private var picture: some View {
        Color.black.overlay {
            if playback.failed {
                VStack(spacing: 12) {
                    Text("This station couldn’t play. Check the network and HLS format.")
                        .font(.subheadline).multilineTextAlignment(.center)
                    Button("Try again") { playback.start(library.source, station: station) }.buttonStyle(.bordered)
                    Button("Close player") { dismiss() }
                }.padding(24)
            } else if let player = playback.player {
                NativePlayer(player: player)
            } else { ProgressView() }
        }
    }

    private var stationBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").frame(width: 44, height: 44)
            }.glassEffect().accessibilityLabel("Close player")
            Spacer()
            VStack(spacing: 3) {
                Text("\(station.number)   \(station.displayName)").font(.headline).lineLimit(2)
                let variant = [station.place, station.quality].compactMap { $0 }.joined(separator: " · ")
                if !variant.isEmpty { Text(variant).font(.caption).foregroundStyle(.secondary) }
            }.multilineTextAlignment(.center)
            Spacer()
            FavouriteButton(station: station).glassEffect()
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var listings: some View {
        GuideData(guide: library.guide, station: station) { schedule in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text("LIVE").font(.caption.bold())
                    Spacer()
                    if let liveEdge = playback.liveEdge, let player = playback.player {
                        Button("Go live") { player.seek(to: liveEdge); player.play() }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
                Text(schedule.now?.title ?? station.displayName).font(.largeTitle.bold())
                Text(schedule.now == nil ? "No current programme listed" : schedule.remaining).foregroundStyle(.secondary)
                Divider().padding(.vertical, 8)
                Text("Up next on \(station.displayName)").font(.title3.bold())
                if schedule.later.isEmpty {
                    Text("No upcoming listings").foregroundStyle(.secondary)
                }
                ForEach(Array(schedule.later.enumerated()), id: \.offset) { _, show in
                    HStack(spacing: 12) {
                        if show.image != nil {
                            StationArt(station: station, image: show.image)
                                .frame(width: 110, height: 64).clipShape(.rect(cornerRadius: 9))
                        }
                        Text(show.title).font(.headline)
                        Spacer()
                        Text(show.start, style: .time).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                    Divider()
                }
            }.padding(20)
        }
    }
}

/// AVKit owns the inline/fullscreen transition. Use one player and one item
/// throughout it, including when returning to the inline view while paused.
@MainActor @Observable
final class LivePlayback {
    private(set) var player: AVPlayer?
    private(set) var failed = false
    private(set) var liveEdge: CMTime?
    private var stationID: String?
    @ObservationIgnored private var monitor: Task<Void, Never>?

    func start(_ source: LiveSource, station: LiveStation) {
        guard stationID != station.id || player == nil else { return }
        stop()
        guard let url = try? source.stream(station) else { failed = true; return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player
        stationID = station.id
        player.play()
        monitor = Task { [weak self, weak player] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, let player, self.player === player else { return }
                if item.status == .failed || player.status == .failed {
                    self.stop()
                    self.failed = true
                    return
                }
                if item.duration.isIndefinite, let range = item.seekableTimeRanges.last?.timeRangeValue {
                    self.liveEdge = range.end.seconds - item.currentTime().seconds > 15 ? range.end : nil
                } else if self.liveEdge != nil { self.liveEdge = nil }
            }
        }
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        stationID = nil
        liveEdge = nil
        failed = false
    }
}

private struct NativePlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}
