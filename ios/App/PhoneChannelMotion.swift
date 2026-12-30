import AVFoundation
import FoyerKit
import SwiftUI
import UIKit

extension Font {
    static func wordmark(_ style: Channel.Style, _ size: CGFloat) -> Font {
        switch style {
        case .condensed: .billing(size * 1.15)
        case .wide: .system(size: size * 0.86, weight: .heavy).width(.expanded)
        case .rounded: .system(size: size, weight: .bold, design: .rounded)
        }
    }
}

/// A shared opening draws into both the editor preview and the full-screen transition.
struct PhoneChannelOpening: View {
    let channel: Channel
    let clip: URL?
    let done: () -> Void

    var body: some View {
        ZStack {
            Color(hex: channel.ink)
            if let clip {
                OpeningMovie(url: clip, done: done)
            } else {
                OpeningCanvas(channel: channel, done: done)
            }
        }
        .contentShape(.rect)
        .onTapGesture(perform: done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Skip opening")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { done() }
    }
}

/// Restrict playback to the selected local file. Dismissing the view stops its sound.
private struct OpeningMovie: View {
    let url: URL
    let done: () -> Void
    @State private var player = AVPlayer()
    var body: some View {
        OpeningSurface(player: player)
            .task(id: url) {
                guard url.isFileURL else { done(); return }
                let item = AVPlayerItem(url: url)
                player.replaceCurrentItem(with: item)
                player.play()
                defer { player.pause(); player.replaceCurrentItem(with: nil) }
                let start = Date()
                while !Task.isCancelled {
                    if item.status == .failed || player.status == .failed ||
                        (item.status == .unknown && Date().timeIntervalSince(start) > 5) {
                        done()
                        return
                    }
                    if item.duration.isNumeric, player.currentTime() >= item.duration {
                        done()
                        return
                    }
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { notification in
                if let item = notification.object as? AVPlayerItem, item === player.currentItem { done() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)) { notification in
                if let item = notification.object as? AVPlayerItem, item === player.currentItem { done() }
            }
    }
}

private struct OpeningSurface: UIViewRepresentable {
    let player: AVPlayer
    final class Screen: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        let layer = view.layer as? AVPlayerLayer
        layer?.player = player
        layer?.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: Screen, context: Context) {}
}
