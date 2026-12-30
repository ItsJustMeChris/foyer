import FoyerKit
import SwiftUI

@main
struct FoyerApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        Window("Foyer", id: "main") {
            RootView()
                .environment(app)
                .preferredColorScheme(.dark)
                .frame(minWidth: 860, minHeight: 560)
                .task { await app.launch() }
        }
        .defaultSize(width: 1320, height: 860)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { FoyerCommands(app: app) }

        Window("Live TV", id: "live-player") {
            LivePlayerWindow().environment(app)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 630)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        Settings { SettingsView().environment(app).preferredColorScheme(.dark) }
    }
}

private struct FoyerCommands: Commands {
    let app: AppModel
    @State private var player = PlayerModel.shared
    @State private var chrome = PlayerChrome.shared

    var body: some Commands {
        SidebarCommands()
        CommandGroup(replacing: .newItem) {}
        CommandGroup(after: .toolbar) {
            Button("Refresh Library") { app.refreshIndex(); Task { await app.refreshHome() } }.keyboardShortcut("r").disabled(app.phase != .ready)
        }
        CommandMenu("Go") {
            Button("Back") { if !app.path.isEmpty { app.path.removeLast() } }.keyboardShortcut("[").disabled(app.path.isEmpty)
            Divider()
            Button("Home") { app.route = .home; app.path = [] }.keyboardShortcut("1")
            Button("Search") { app.route = .search }.keyboardShortcut("f")
            Divider()
            ForEach(Array(app.sections.prefix(7).enumerated()), id: \.element.id) { i, section in
                Button(section.title) { app.route = .library(section) }.keyboardShortcut(KeyEquivalent(Character("\(i + 2)")))
            }
        }
        CommandMenu("Playback") {
            Group {
                Button(chrome.isPinned ? "Unpin Player" : "Pin Player on Top") { chrome.togglePin() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(chrome.transitioning || chrome.isFullScreen)
                Button("Minimize Player") { chrome.minimize() }
                Button(chrome.isFullScreen ? "Exit Full Screen" : "Enter Full Screen") { chrome.toggleFullScreen() }
                    .disabled(chrome.transitioning)
                Divider()
                Button(player.isPaused ? "Play" : "Pause") { player.togglePause() }.keyboardShortcut("p")
                Button("Next") { player.playNext() }.keyboardShortcut(.rightArrow, modifiers: [.command, .shift]).disabled(player.next == nil)
                Divider()
                Button("Forward 10 Seconds") { player.skip(10) }.keyboardShortcut(.rightArrow)
                Button("Back 10 Seconds") { player.skip(-10) }.keyboardShortcut(.leftArrow)
                Button("Next Chapter") { player.stepChapter(1) }
                Button("Previous Chapter") { player.stepChapter(-1) }
                Divider()
                Menu("Subtitles") {
                    Button("Off") { player.selectSubtitle(nil) }
                    ForEach(player.subtitleStreams) { s in Button(s.label) { player.selectSubtitle(s) } }
                }
                Menu("Audio") { ForEach(player.audioStreams) { s in Button(s.label) { player.selectAudio(s) } } }
                Divider()
                Button("Playback Details") { player.showsStats.toggle() }.keyboardShortcut("i")
                Button("Stop") { NotificationCenter.default.post(name: .closePlayerWindow, object: nil) }.keyboardShortcut(".")
            }
            .disabled(!player.isActive)
        }
    }
}
