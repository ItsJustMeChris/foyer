import FoyerKit
import SwiftUI

enum PlayerPanelKind: String {
    case chapters = "Chapters", subtitles = "Subtitles", audio = "Audio", options = "Playback options"
    case quality = "Quality", version = "Version", speed = "Speed", picture = "Picture"

    var icon: String {
        switch self {
        case .chapters: "list.bullet"
        case .subtitles: "captions.bubble"
        case .audio: "waveform"
        case .options: "slider.horizontal.3"
        case .quality: "sparkles.tv"
        case .version: "square.stack"
        case .speed: "speedometer"
        case .picture: "aspectratio"
        }
    }
}

struct PanelAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let anchor = nextValue() { value = anchor }
    }
}

struct PlayerIconStyle: ButtonStyle {
    var selected = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? Color.house : .white)
            .background(selected ? Color.ivory : .white.opacity(configuration.isPressed ? 0.26 : hovering ? 0.14 : 0), in: .circle)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// A panel inside the video window so focus, keyboard shortcuts and full screen stay with the player.
struct PlayerPanel: View {
    let panel: PlayerPanelKind
    let chrome: PlayerChrome
    let width: CGFloat
    @State private var player = PlayerModel.shared
    @State private var page: PlayerPanelKind?
    @State private var highlight: Int?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var current: PlayerPanelKind { page ?? panel }

    private struct Choice {
        var title: String
        var detail = ""
        var icon: String?
        var selected = false
        var destination: PlayerPanelKind?
        var action: () -> Void = {}
    }

    private func link(_ kind: PlayerPanelKind, _ value: String = "") -> Choice {
        Choice(title: kind.rawValue, detail: value, icon: kind.icon, destination: kind)
    }

    private func speed(_ value: Double) -> String { value == 1 ? "Normal" : value.formatted() + "×" }

    private var choices: [Choice] {
        switch current {
        case .options:
            var rows: [Choice] = []
            if player.copies.count > 1 { rows.append(link(.version, player.copy?.name ?? "")) }
            if player.server?.personal != nil { rows.append(link(.quality, player.quality.label)) }
            rows.append(link(.speed, speed(player.speed)))
            rows.append(link(.picture, player.fill.rawValue))
            rows.append(link(.audio, player.audioStreams.first(where: { $0.id == player.audioID })?.label ?? "Default"))
            rows.append(link(.subtitles, player.subtitleStreams.first(where: { $0.id == player.subtitleID })?.label ?? "Off"))
            if player.chapters.count > 1 { rows.append(link(.chapters)) }
            if player.next != nil { rows.append(Choice(title: "Play next", icon: "forward.end.fill") { player.playNext() }) }
            rows.append(Choice(title: "Playback details", icon: "info.circle", selected: player.showsStats) { player.showsStats.toggle() })
            return rows
        case .audio:
            return player.audioStreams.map { stream in
                Choice(title: stream.label, selected: player.audioID == stream.id) { player.selectAudio(stream) }
            }
        case .subtitles:
            return [Choice(title: "Off", selected: player.subtitleID == nil) { player.selectSubtitle(nil) }] +
                player.subtitleStreams.map { stream in
                    Choice(title: stream.label, selected: player.subtitleID == stream.id) { player.selectSubtitle(stream) }
                }
        case .chapters:
            let active = player.chapters.last { Double($0.start) <= player.position * 1000 }?.index
            return player.chapters.map { chapter in
                let position = Double(chapter.start) / 1000
                return Choice(title: chapter.title ?? "Chapter \(chapter.index)", detail: PlayerControls.clock(position), selected: chapter.index == active) {
                    player.seek(to: position)
                }
            }
        case .quality:
            return PlaybackQuality.allCases.map { value in
                Choice(title: value.label, selected: player.quality == value) { player.selectQuality(value) }
            }
        case .version:
            return player.copies.map { copy in
                Choice(title: copy.name, detail: copy.detail, selected: player.copy?.id == copy.id) { player.selectCopy(copy) }
            }
        case .speed:
            return [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2].map { value in
                Choice(title: speed(value), selected: player.speed == value) { player.speed = value }
            }
        case .picture:
            return PlayerModel.Fill.allCases.map { value in
                Choice(title: value.rawValue, selected: player.fill == value) { player.fill = value }
            }
        }
    }

    private func select(_ choice: Choice) {
        if let destination = choice.destination { page = destination; return }
        chrome.dismissPanel()
        choice.action()
    }

    private func back() {
        if page != nil { page = nil } else { chrome.dismissPanel() }
    }

    var body: some View {
        let options = choices
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if page != nil {
                    Button(action: back) { Image(systemName: "chevron.left").frame(width: 26, height: 26) }
                        .buttonStyle(PlayerIconStyle()).accessibilityLabel("Back")
                } else { Image(systemName: current.icon).frame(width: 20) }
                Text(current.rawValue).font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { chrome.dismissPanel() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26)
                }.buttonStyle(PlayerIconStyle()).accessibilityLabel("Close menu")
            }
            .padding(.leading, 16).padding(.trailing, 10).frame(height: 46)
            Divider().padding(.horizontal, 12)
            ScrollViewReader { proxy in
                ViewThatFits(in: .vertical) {
                    rows(options).fixedSize(horizontal: false, vertical: true)
                    ScrollView { rows(options) }.scrollIndicators(.automatic)
                }
                .onChange(of: highlight) { _, index in
                    if let index { proxy.scrollTo(index) }
                }
            }
        }
        .frame(width: width)
        .foregroundStyle(Color.ivory)
        .background(.black.opacity(0.50), in: .rect(cornerRadius: 20))
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.17), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 7)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: current)
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear { focused = true }
        .onChange(of: current) { highlight = nil; focused = true }
        .onKeyPress(.escape) { back(); return .handled }
        .onKeyPress(.leftArrow) { back(); return .handled }
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { key in
            guard !options.isEmpty else { return .handled }
            let down = key.key == .downArrow
            let i = highlight ?? options.firstIndex(where: \.selected) ?? (down ? -1 : 0)
            highlight = (i + (down ? 1 : -1) + options.count) % options.count
            return .handled
        }
        .onKeyPress(keys: [.return, .space, .rightArrow]) { key in
            guard let i = highlight, options.indices.contains(i) else { return .handled }
            if key.key != .rightArrow || options[i].destination != nil { select(options[i]) }
            return .handled
        }
    }

    private func rows(_ options: [Choice]) -> some View {
        VStack(spacing: 2) {
            if options.isEmpty { Text("No audio tracks").foregroundStyle(.secondary).padding(12) }
            ForEach(Array(options.enumerated()), id: \.offset) { index, choice in
                Button { select(choice) } label: {
                    HStack(spacing: 10) {
                        if let icon = choice.icon { Image(systemName: icon).frame(width: 20) }
                        if current == .version {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(choice.title).lineLimit(2)
                                if !choice.detail.isEmpty { Text(choice.detail).font(.caption).opacity(0.72).lineLimit(2) }
                            }
                        } else {
                            Text(choice.title).lineLimit(2).layoutPriority(1)
                        }
                        Spacer(minLength: 0)
                        if current != .version && !choice.detail.isEmpty {
                            Text(choice.detail).font(.system(size: 12).monospacedDigit()).opacity(0.7).lineLimit(1)
                        }
                        if choice.destination != nil {
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).opacity(0.6)
                        } else if choice.selected {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                        }
                    }
                    .font(.system(size: 13, weight: choice.selected ? .semibold : .regular))
                    .padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: 34)
                    .background(.white.opacity(highlight == index ? 0.17 : choice.selected ? 0.09 : 0), in: .rect(cornerRadius: 10))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).id(index).accessibilityAddTraits(choice.selected ? .isSelected : [])
                .onHover { over in if over { highlight = index } else if highlight == index { highlight = nil } }
            }
            if current == .audio || current == .subtitles {
                Divider().padding(.vertical, 5)
                if current == .audio { timing("Audio sync", delay: $player.audioDelay, step: 0.05) }
                else { timing("Subtitle timing", delay: $player.subtitleDelay, step: 0.1) }
            }
        }.padding(7)
    }

    private func timing(_ label: String, delay: Binding<Double>, step: Double) -> some View {
        HStack(spacing: 3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.system(size: 12, weight: .medium))
                Text(abs(delay.wrappedValue) < 0.001 ? "In sync" : String(format: "%+.2f s", delay.wrappedValue))
                    .font(.caption.monospacedDigit()).opacity(0.7)
            }
            Spacer()
            adjustment("minus", "Earlier") { delay.wrappedValue -= step }
            adjustment("plus", "Later") { delay.wrappedValue += step }
            adjustment("arrow.counterclockwise", "Reset timing") { delay.wrappedValue = 0 }
        }.padding(.horizontal, 10).padding(.vertical, 4)
    }

    private func adjustment(_ icon: String, _ label: String, adjust: @escaping () -> Void) -> some View {
        Button(action: adjust) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium)).frame(width: 30, height: 30)
        }.buttonStyle(PlayerIconStyle()).help(label).accessibilityLabel(label)
    }
}
