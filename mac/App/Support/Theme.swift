import FoyerKit
import SwiftUI

extension Color {
    init(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(digits, radix: 16) ?? 0
        self.init(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }

    /// Foyer's own chrome has no colour. Colour only comes from artwork and channels.
    static let house = Color(.sRGB, red: 0.043, green: 0.043, blue: 0.051)
    static let ivory = Color(.sRGB, red: 0.961, green: 0.945, blue: 0.914)

    /// Black or white, whichever reads better on this colour.
    var legibleInk: Color {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.6 ? .black : .white
    }
}

extension Font {
    /// The compressed face used on film posters' billing blocks: titles and technical facts.
    static func billing(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight).width(.compressed) }

    static func wordmark(_ style: Channel.Style, _ size: CGFloat) -> Font {
        switch style {
        case .condensed: .system(size: size * 1.15, weight: .black).width(.compressed)
        case .wide: .system(size: size * 0.86, weight: .heavy).width(.expanded)
        case .rounded: .system(size: size, weight: .bold, design: .rounded)
        }
    }
}

/// Plex samples four corner colours from every backdrop. Painting with them ties each
/// screen to its artwork without analysing any images here.
struct AmbientBackground: View {
    var colors: UltraBlurColors?
    var strength = 0.55

    var body: some View {
        ZStack {
            Color.house
            if let c = colors {
                MeshGradient(width: 2, height: 2, points: [[0, 0], [1, 0], [0, 1], [1, 1]],
                             colors: [c.topLeft, c.topRight, c.bottomLeft, c.bottomRight].map(Color.init(hex:)))
                    .opacity(strength)
                    .transition(.opacity)
                LinearGradient(colors: [.clear, .house.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            }
        }
        .animation(.easeInOut(duration: 0.8), value: colors)
        .ignoresSafeArea()
    }
}

private struct SidebarInsetKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    /// How much of the page's left edge lies under the sidebar.
    var sidebarInset: CGFloat {
        get { self[SidebarInsetKey.self] }
        set { self[SidebarInsetKey.self] = newValue }
    }
}

private struct PageBackground<Background: View>: ViewModifier {
    @ViewBuilder let background: Background
    @State private var inset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .environment(\.sidebarInset, inset)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { inset = $0 }
            .containerBackground(for: .window) { background }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}

extension View {
    /// Paints the whole window, sidebar and title bar included.
    func pageBackground(@ViewBuilder _ background: () -> some View) -> some View { modifier(PageBackground(background: background)) }

    func ambient(_ colors: UltraBlurColors?, strength: Double = 0.55) -> some View {
        pageBackground { AmbientBackground(colors: colors, strength: strength) }
    }
}

/// A page's backdrop. It runs on under the sidebar, so the glass has something to be glass over,
/// and darkens towards the left where the title is set.
struct PageArt: View {
    @Environment(\.sidebarInset) private var inset
    var path: String?
    var height: CGFloat

    var body: some View {
        Artwork(path: path, width: 1280, height: 720)
            .frame(maxWidth: .infinity).frame(height: height).clipped()
            .overlay { LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .leading, endPoint: .center) }
            .mask { LinearGradient(stops: [.init(color: .black, location: 0.42), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            .padding(.leading, -inset)
    }
}

private struct AccentKey: EnvironmentKey { static let defaultValue = Color.ivory }
extension EnvironmentValues {
    /// Ivory in the main app, the channel's own colour inside a channel.
    var accent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(accent.legibleInk)
            .padding(.horizontal, 20).frame(height: 38)
            .background(accent, in: .capsule)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .contentShape(.capsule)
    }
}

struct QuietButtonStyle: ButtonStyle {
    var circle = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, circle ? 0 : 16).frame(width: circle ? 38 : nil, height: 38)
            .glassEffect(.regular.interactive(), in: .capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle { static var primaryAction: Self { .init() } }
extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: Self { .init() }
    static var quietCircle: Self { .init(circle: true) }
}
