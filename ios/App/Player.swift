import FoyerKit
import SwiftUI
import AVKit

struct Player: View {
    let library: LiveCatalogue
    let station: LiveStation
    @Environment(\.dismiss) private var dismiss
    @State private var player = AVPlayer()
    @State private var failed = false
    @State private var retry = 0
    @State private var liveEdge: CMTime?

    var body: some View {
        VStack(spacing: 0) {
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
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.black.aspectRatio(16 / 9, contentMode: .fit)
                        .overlay {
                            if failed {
                                VStack(spacing: 12) {
                                    Text("This station couldn’t play. Check the network and HLS format.")
                                        .font(.subheadline).multilineTextAlignment(.center)
                                    Button("Try again") { retry += 1 }.buttonStyle(.bordered)
                                }.padding(24)
                            } else { NativePlayer(player: player) }
                        }
                    GuideData(guide: library.guide, station: station) { schedule in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Circle().fill(.red).frame(width: 8, height: 8)
                                Text("LIVE").font(.caption.bold())
                                Spacer()
                                if let liveEdge {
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
        }
        .foregroundStyle(Color.ivory)
        .background(Color.house.ignoresSafeArea())
        .task(id: retry) {
            failed = false
            liveEdge = nil
            guard let url = try? library.source.stream(station) else { failed = true; return }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            let item = AVPlayerItem(url: url)
            player.replaceCurrentItem(with: item)
            player.play()
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(1))
                    if item.status == .failed || player.status == .failed {
                        failed = true
                        liveEdge = nil
                        player.replaceCurrentItem(with: nil)
                        return
                    }
                    if item.duration.isIndefinite, let range = item.seekableTimeRanges.last?.timeRangeValue {
                        liveEdge = range.end.seconds - item.currentTime().seconds > 15 ? range.end : nil
                    }
                }
            } catch {}
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }
}

private struct NativePlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}
