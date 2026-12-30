import AVKit
import FoyerKit
import SwiftUI

struct CinemaPlayer: View {
    let request: CinemaRequest
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("autoPlayNext") private var autoNext = true
    @State private var session = CinemaSession()
    @State private var pip = CinemaPiP()
    @State private var visible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var options = false
    @State private var fill = false
    @State private var dragging: Double?

    private var showing: Bool { visible || session.paused || !session.ready || session.finished || voiceOver || dragging != nil }

    var body: some View {
        GeometryReader { size in
            ZStack {
                Color.black.ignoresSafeArea()
                Group {
                    if let local = session.local {
                        LocalVideoSurface(engine: local)
                            .id(ObjectIdentifier(local))
                            .onChange(of: fill, initial: true) { _, new in local.fill(new) }
                    } else {
                        CinemaSurface(player: session.player, pip: pip, fill: fill)
                    }
                }
                    .ignoresSafeArea().contentShape(.rect)
                    .onTapGesture(count: 2) { fill.toggle(); wake() }
                    .onTapGesture { if showing { visible = false } else { wake() } }
                if let message = session.message { failure(message) }
                else if session.waiting { ProgressView().controlSize(.large).allowsHitTesting(false) }
                if showing {
                    VStack(spacing: 0) {
                        header
                        Spacer()
                        if session.ready && !session.waiting { transport }
                        Spacer()
                        footer
                    }.transition(.opacity)
                }
                if let marker = session.activeMarker {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            skipButton(marker)
                        }
                    }.padding(.horizontal, 20).padding(.bottom, showing ? 100 : 24)
                } else if let next = session.next, session.finished || (session.duration > 0 && session.duration - session.position < 10 && session.ready) {
                    VStack {
                        Spacer()
                        Button { session.playNext(); wake() } label: {
                            Label("Next · \(next.title)", systemImage: "forward.end.fill")
                                .lineLimit(1).padding(.horizontal, 16).frame(height: 44)
                                .background(Color.ivory, in: .capsule).foregroundStyle(Color.house)
                        }
                    }.padding(.horizontal, 24).padding(.bottom, showing ? 100 : 24)
                }
            }
            .frame(width: size.size.width, height: size.size.height)
            .animation(.easeOut(duration: 0.2), value: showing)
            .foregroundStyle(.white)
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden(!showing)
        .persistentSystemOverlays(showing ? .automatic : .hidden)
        .sheet(isPresented: $options, onDismiss: wake) { CinemaOptions(session: session, fill: $fill) }
        .onAppear { session.start(request, app: app); wake() }
        .task {
            var ticks = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { break }
                session.update()
                ticks += 1
                if ticks.isMultiple(of: 15) { session.sendProgress() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            if let item = note.object as? AVPlayerItem { session.reachedEnd(item, autoplay: autoNext) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)) { note in
            if let item = note.object as? AVPlayerItem { session.didFail(item) }
        }
        .onChange(of: phase) { _, new in if new == .background { session.background() } }
        .onDisappear {
            hideTask?.cancel()
            pip.controller?.stopPictureInPicture()
            session.close()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            icon("chevron.down", "Close player") { dismiss() }
            VStack(alignment: .leading, spacing: 3) {
                let media = session.item ?? request.item
                Text(media.displayTitle).font(.headline).lineLimit(1)
                if media.kind == .episode { Text(media.displaySubtitle).font(.caption).lineLimit(1).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if session.local == nil && AVPictureInPictureController.isPictureInPictureSupported() {
                icon("pip.enter", "Picture in Picture") {
                    guard let controller = pip.controller else { return }
                    if controller.isPictureInPictureActive { controller.stopPictureInPicture() }
                    else if controller.isPictureInPicturePossible { controller.startPictureInPicture() }
                }.disabled(!session.ready)
            }
            if session.local == nil {
                CinemaAirPlay().frame(width: 38, height: 44).accessibilityLabel("AirPlay")
            }
            icon("ellipsis.circle", "Playback settings") { options = true }
        }.padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 35)
            .background(LinearGradient(colors: [.black.opacity(0.82), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private var transport: some View {
        HStack(spacing: 34) {
            icon("gobackward.10", "Back 10 seconds", size: 27) { session.seek(session.position - 10); wake() }
            icon(session.finished ? "arrow.counterclockwise" : session.paused ? "play.fill" : "pause.fill",
                 session.finished ? "Replay" : session.paused ? "Play" : "Pause", size: 37) { session.toggle(); wake() }
            icon("goforward.10", "Forward 10 seconds", size: 27) { session.seek(session.position + 10); wake() }
        }.shadow(color: .black, radius: 8)
    }

    private var footer: some View {
        VStack(spacing: 2) {
            if session.duration > 0 {
                Slider(value: Binding(get: { dragging ?? session.position }, set: { dragging = $0 }),
                       in: 0...session.duration) { editing in
                    if !editing, let dragging { session.seek(dragging); self.dragging = nil }
                    wake()
                }.tint(.white).accessibilityLabel("Playback position")
            }
            HStack(spacing: 10) {
                if session.duration > 0 {
                    Text(timestamp(dragging ?? session.position) + " / " + timestamp(session.duration))
                        .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                }
                Spacer()
                icon(fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                     fill ? "Fit video" : "Fill screen") { fill.toggle(); wake() }
                icon("captions.bubble", "Audio and subtitles") { options = true }
                if session.next != nil { icon("forward.end.fill", "Play next") { session.playNext(); wake() } }
            }
        }.padding(.horizontal, 18).padding(.top, 24).padding(.bottom, 4)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.86)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private func icon(_ symbol: String, _ label: String, size: CGFloat = 20, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .frame(width: max(44, size + 14), height: max(44, size + 14)).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private func skipButton(_ marker: Marker) -> some View {
        let advance = marker.kind == .credits && marker.isFinal && session.next != nil
        let text = advance ? "Play next" : marker.kind == .intro ? "Skip Intro" : marker.kind == .credits ? "Skip credits" : "Skip commercial"
        return Button {
            if advance { session.playNext() }
            else { session.seek(Double(marker.end) / 1000) }
            wake()
        } label: {
            Label(text, systemImage: "forward.end.fill").font(.subheadline.bold())
                .padding(.horizontal, 17).frame(height: 44).background(Color.ivory, in: .capsule)
                .foregroundStyle(Color.house)
        }.buttonStyle(.plain)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 14) {
            Text(message).multilineTextAlignment(.center)
            HStack {
                Button("Retry") { session.retry() }.buttonStyle(.borderedProminent).tint(.ivory).foregroundStyle(Color.house)
                if session.copy != nil { Button("Playback settings") { options = true }.buttonStyle(.bordered) }
            }
        }.padding(26)
    }

    private func wake() {
        visible = true
        hideTask?.cancel()
        hideTask = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            visible = false
        }
    }
}

private func timestamp(_ seconds: Double) -> String {
    let n = Int(max(0, seconds))
    if n >= 3600 { return String(format: "%d:%02d:%02d", n / 3600, (n / 60) % 60, n % 60) }
    return String(format: "%d:%02d", n / 60, n % 60)
}

private struct CinemaOptions: View {
    let session: CinemaSession
    @Binding var fill: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if session.canTranscode {
                        Picker("Quality limit", selection: Binding(get: {session.quality}, set: { session.chooseQuality($0); dismiss() })) {
                            ForEach(PlaybackQuality.allCases) { quality in
                                Text(quality == .original ? "Original · Direct" : quality.label).tag(quality)
                            }
                        }.pickerStyle(.menu)
                    }
                    if session.quality == .original {
                        Toggle("Always use mpv", isOn: Binding(get: { session.preferMPV }, set: { session.choosePlayer($0); dismiss() }))
                    }
                    Picker("Speed", selection: Binding(get: {session.rate}, set: session.chooseSpeed)) {
                        ForEach([0.5, 0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { rate in
                            Text("\(rate.formatted())×").tag(rate)
                        }
                    }
                    Toggle("Fill screen", isOn: $fill)
                } footer: {
                    if !session.playbackPath.isEmpty {
                        Text(session.playbackPath).fontWeight(.semibold)
                    }
                    if let copy = session.copy { Text("Source · " + copy.media.sourceVideoLabel) }
                    if !session.decoderInfo.isEmpty { Text(session.decoderInfo) }
                }
                tracks
                if session.versions.count > 1 {
                    Section("Version") {
                        ForEach(session.versions) { file in
                            Button { session.chooseCopy(file); dismiss() } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(file.name.isEmpty ? "Version \(file.version + 1)" : file.name)
                                        if !file.detail.isEmpty { Text(file.detail).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                    if file.id == session.copy?.id { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                }
                if let chapters = session.item?.chapters, !chapters.isEmpty {
                    Section("Chapters") {
                        ForEach(chapters) { chapter in
                            Button {
                                session.seek(Double(chapter.start) / 1000)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(chapter.title ?? "Chapter \(chapter.index + 1)")
                                    Spacer()
                                    Text(timestamp(Double(chapter.start) / 1000)).font(.caption.monospacedDigit())
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Playback settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .foregroundStyle(Color.ivory)
        }.presentationDetents([.medium, .large])
    }

    @ViewBuilder private var tracks: some View {
        if session.local != nil {
            localChoices("Audio", kind: "audio")
            localChoices("Subtitles", kind: "sub")
        } else {
            if session.quality == .original, let audio = session.nativeAudio {
                nativeChoices(title: "Audio", group: audio)
            } else if session.canTranscode && !session.audio.isEmpty {
                trackChoices(title: "Audio", kind: .audio, options: session.audio, selected: session.audioID)
            } else if let audio = session.nativeAudio { nativeChoices(title: "Audio", group: audio) }
            if session.quality == .original, let subs = session.nativeSubtitles {
                nativeChoices(title: "Subtitles", group: subs)
            } else if session.canTranscode && !session.subtitles.isEmpty {
                trackChoices(title: "Subtitles", kind: .subtitle, options: session.subtitles, selected: session.subtitleID)
            } else if let subtitles = session.nativeSubtitles { nativeChoices(title: "Subtitles", group: subtitles) }
        }
    }

    @ViewBuilder private func localChoices(_ title: String, kind: String) -> some View {
        let choices = session.localTracks.filter { $0.kind == kind }
        if !choices.isEmpty {
            Section(title) {
                if kind == "sub" {
                    choice("Off", !choices.contains(where: \.selected)) { session.chooseLocal(kind, id: nil) }
                }
                ForEach(choices) { track in
                    choice(track.label, track.selected) { session.chooseLocal(kind, id: track.id) }
                }
            }
        }
    }

    private func trackChoices(title: String, kind: MediaStream.Kind, options: [MediaStream], selected: Int?) -> some View {
        Section(title) {
            if kind == .subtitle { choice("Off", selected == nil) { session.chooseTrack(nil, kind: kind) } }
            ForEach(options) { option in
                choice(option.label, selected == option.id) { session.chooseTrack(option, kind: kind) }
            }
        }
    }

    private func nativeChoices(title: String, group: AVMediaSelectionGroup) -> some View {
        Section(title) {
            if group.allowsEmptySelection { choice("Off", session.nativeSelected(nil, in: group)) { session.chooseNative(nil, in: group) } }
            ForEach(Array(group.options.enumerated()), id: \.offset) { _, option in
                choice(option.displayName, session.nativeSelected(option, in: group)) { session.chooseNative(option, in: group) }
            }
        }
    }

    private func choice(_ text: String, _ active: Bool, change: @escaping () -> Void) -> some View {
        Button {
            if !active { change() }
            dismiss()
        } label: {
            HStack { Text(text); Spacer(); if active { Image(systemName: "checkmark") } }
        }.accessibilityAddTraits(active ? .isSelected : [])
    }
}

@MainActor private final class CinemaPiP: NSObject, AVPictureInPictureControllerDelegate {
    var controller: AVPictureInPictureController?
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}

private final class CinemaLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var screen: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct CinemaSurface: UIViewRepresentable {
    let player: AVPlayer
    let pip: CinemaPiP
    let fill: Bool

    func makeUIView(context: Context) -> CinemaLayerView {
        let view = CinemaLayerView()
        view.screen.player = player
        if AVPictureInPictureController.isPictureInPictureSupported() {
            pip.controller = AVPictureInPictureController(playerLayer: view.screen)
            pip.controller?.delegate = pip
            pip.controller?.canStartPictureInPictureAutomaticallyFromInline = true
        }
        return view
    }
    func updateUIView(_ view: CinemaLayerView, context: Context) {
        view.screen.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}

private struct CinemaAirPlay: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .systemBlue
        view.prioritizesVideoDevices = true
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
