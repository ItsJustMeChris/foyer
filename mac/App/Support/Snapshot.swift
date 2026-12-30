#if DEBUG
import AppKit
import FoyerKit
import ScreenCaptureKit
import SwiftUI

extension Notification.Name { static let openLivePlayerDemo = Notification.Name("FoyerOpenLivePlayerDemo") }

/// `FOYER_TOUR=home,item:100@2,play:100@3` opens each screen in turn, waits (1.2 seconds unless given)
/// and saves a picture of it. macOS lets an app capture its own windows without permission.
@MainActor enum Snapshot {
    private static var settings: NSWindow?

    static func tour(_ app: AppModel) async {
        guard let stops = ProcessInfo.processInfo.environment["FOYER_TOUR"] else { return }
        // Draw as if focused, without taking focus from whatever the person is doing.
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        for name in ["isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance", "_hasActiveAppearance", "_hasActiveControls"] {
            if let method = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(name)) { method_setImplementation(method, imp_implementationWithBlock(yes)) }
        }
        while app.isIndexing { try? await Task.sleep(for: .milliseconds(100)) }
        for stop in stops.split(separator: ",") {
            let parts = stop.split(separator: "@"), route = String(parts[0])
            if route == "openings" { sheet(app); continue }
            if route == "settings" || route.hasPrefix("editor:") {
                let page = route == "settings" ? AnyView(SettingsView()) : AnyView(ChannelEditor(channel: app.channels.first { route.hasSuffix(":" + $0.id) } ?? Channel(name: "")))
                let window = NSWindow(contentViewController: NSHostingController(rootView: page.environment(app).preferredColorScheme(.dark)))
                window.identifier = .init("settings"); window.isReleasedWhenClosed = false
                window.orderFrontRegardless(); settings = window
            } else if !route.hasPrefix("wait") { app.openForTesting(route) }
            try? await Task.sleep(for: .seconds(parts.count > 1 ? Double(parts[1]) ?? 1.2 : 1.2))
            await take(route.replacingOccurrences(of: ":", with: "_"), window: route == "settings" || route.hasPrefix("editor:") ? "settings" : route.hasPrefix("play:") ? "player" : route == "play-live" ? "live-player" : "main")
        }
        print("TOUR done"); fflush(stdout)
    }

    /// Every opening at five moments, with a pretend sidebar, on one sheet.
    private static func sheet(_ app: AppModel) {
        let size = CGSize(width: 400, height: 262), covered: CGFloat = 68, times = [0.25, 0.7, 1.15, 1.6, 2.1]
        let sheet = VStack(spacing: 4) {
            ForEach(ChannelPack.presets + [Channel(name: "My Channel")]) { channel in
                HStack(spacing: 4) {
                    ForEach(times, id: \.self) { t in
                        Canvas { g, size in OpeningArt(channel: channel).draw(&g, size: size, covered: covered, t: t) }
                            .frame(width: size.width, height: size.height)
                            .overlay(alignment: .leading) { Color.black.opacity(0.45).frame(width: covered) }.clipped()
                    }
                }
            }
        }
        let renderer = ImageRenderer(content: sheet)
        guard let image = renderer.cgImage else { print("SNAPSHOT failed openings"); return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL.temporaryDirectory.appending(path: "snapshot-openings.png"))
        print("SNAPSHOT openings")
    }

    private static func take(_ name: String, window wanted: String) async {
        do {
            guard let number = NSApp.windows.first(where: { $0.identifier?.rawValue == wanted && $0.isVisible })?.windowNumber,
                  let window = try await SCShareableContent.currentProcess.windows.first(where: { $0.windowID == CGWindowID(number) }) else { print("SNAPSHOT no window"); return }
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width * 1.5); config.height = Int(window.frame.height * 1.5); config.showsCursor = false
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let image: CGImage = try await withCheckedThrowingContinuation { done in
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, error in
                    if let image { done.resume(returning: image) } else { done.resume(throwing: error ?? CocoaError(.featureUnsupported)) }
                }
            }
            let file = URL.temporaryDirectory.appending(path: "snapshot-\(name).png")
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
            print("SNAPSHOT", file.path(percentEncoded: false))
        } catch { print("SNAPSHOT failed", error.localizedDescription) }
        fflush(stdout)
    }
}
#endif
