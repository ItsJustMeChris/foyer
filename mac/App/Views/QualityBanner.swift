import FoyerKit
import SwiftUI

/// The strip across the top of a disc case, saying what's inside: foil on black for 4K, blue for HD.
struct QualityBanner: View {
    let quality: Quality
    var height: CGFloat = 22
    var isLit = false

    private struct Foil { var type: [Color]; var band: [Color] }

    private var foil: Foil {
        let black = [Color(hex: "#1B1B20"), Color(hex: "#050507")]
        if quality.lines >= 2160 {
            switch quality.range {
            case .dolbyVision: return Foil(type: ["#8FE3FF", "#C4B5FF", "#FFB0D6", "#FFE2A0", "#A8F0D0"].map(Color.init(hex:)), band: black)
            case .hdr: return Foil(type: ["#FFF3CC", "#E8B44A", "#FFF0C0", "#C98E2A", "#FFE6A6"].map(Color.init(hex:)), band: black)
            case .standard: return Foil(type: ["#FFFFFF", "#A9B1BD", "#FFFFFF", "#8E97A5", "#F2F4F7"].map(Color.init(hex:)), band: black)
            }
        }
        if quality.lines >= 1080 { return Foil(type: ["#FFFFFF", "#CFE2FF", "#FFFFFF"].map(Color.init(hex:)), band: ["#2C5FB4", "#143A7C"].map(Color.init(hex:))) }
        return Foil(type: [.white.opacity(0.85), .white.opacity(0.7)], band: ["#4A4D54", "#2E3036"].map(Color.init(hex:)))
    }

    var body: some View {
        let foil = foil
        // The foil catches the light as the pointer passes over the case.
        let sheen = LinearGradient(colors: foil.type, startPoint: isLit ? .init(x: -0.6, y: 0) : .leading, endPoint: isLit ? .init(x: 1, y: 1) : .init(x: 1.6, y: 1))
        HStack(spacing: height * 0.3) {
            Text(quality.resolutionLabel ?? "").font(.billing(height * 0.72, .black))
            if let range = quality.rangeLabel {
                Rectangle().frame(width: 1, height: height * 0.42).opacity(0.5)
                Text(range.uppercased()).font(.billing(height * 0.58, .bold)).tracking(height * 0.05)
            }
        }
        .lineLimit(1).foregroundStyle(sheen)
        .frame(maxWidth: .infinity).frame(height: height)
        .background(LinearGradient(colors: foil.band, startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .top) { Color.white.opacity(0.22).frame(height: 0.5) }
        .overlay(alignment: .bottom) { sheen.frame(height: 1).opacity(quality.lines >= 2160 ? 0.9 : 0.35) }
        .compositingGroup().shadow(color: .black.opacity(0.45), radius: 5, y: 2)
        .accessibilityLabel(quality.label ?? "")
    }
}

private struct ShowsQualityKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Put a quality banner on every title, not just the ones with several copies.
    var showsQuality: Bool {
        get { self[ShowsQualityKey.self] }
        set { self[ShowsQualityKey.self] = newValue }
    }
}
