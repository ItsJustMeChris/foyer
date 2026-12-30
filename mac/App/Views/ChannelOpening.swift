import AVFoundation
import FoyerKit
import SwiftUI

#if os(macOS)
/// Fills the window the first time a channel is entered. Centred on the space beside the sidebar,
/// and stays centred if the sidebar is opened or closed meanwhile. A click or Escape skips it.
struct ChannelOpening: View {
    let channel: Channel
    var clip: URL?
    let done: @MainActor @Sendable () -> Void

    var body: some View {
        GeometryReader { place in
            let covered = place.safeAreaInsets.leading
            Group {
                if let clip { ClipOpening(url: clip, covered: covered, done: done) }
                else { OpeningCanvas(channel: channel, covered: covered, done: done) }
            }
            .ignoresSafeArea()
        }
        .contentShape(.rect).onTapGesture(perform: done)
        .background { Button("Skip", action: done).keyboardShortcut(.cancelAction).opacity(0) }
        .accessibilityHidden(true)
    }
}

#endif

struct OpeningCanvas: View {
    let channel: Channel
    /// Width at the left that lies under the sidebar.
    var covered: CGFloat = 0
    let done: () -> Void
    @State private var start: Date?
    #if DEBUG
    @State private var pace = FramePace()
    #endif

    var body: some View {
        // Read here, not inside the canvas: SwiftUI only notices state that's read while building the view.
        let art = OpeningArt(channel: channel), start = start
        TimelineView(.animation) { timeline in
            let t = start.map { timeline.date.timeIntervalSince($0) } ?? 0
            Canvas { g, size in
                #if DEBUG
                pace.mark(channel.id)
                #endif
                art.draw(&g, size: size, covered: covered, t: max(0, t))
            }
        }
        .task {
            self.start = .now
            try? await Task.sleep(for: .seconds(art.opening.duration))
            #if DEBUG
            pace.report()
            #endif
            if !Task.isCancelled { done() }
        }
    }
}

#if DEBUG
/// Notes when each frame was drawn, to catch openings that stutter or start late.
private final class FramePace {
    private var marks: [Double] = [], born = CACurrentMediaTime(), name = ""
    func mark(_ name: String) { self.name = name; marks.append(CACurrentMediaTime()) }
    func report() {
        let gaps = zip(marks.dropFirst(), marks).map { $0 - $1 }
        print("PACE", name, "frames", marks.count, "first", Int(((marks.first ?? 0) - born) * 1000), "longest", Int((gaps.max() ?? 0) * 1000), "over 25 ms", gaps.filter { $0 > 0.025 }.count); fflush(stdout)
    }
}
#endif

/// The openings themselves: each is a drawing for any moment in time, so they're sharp at every
/// size and the same code makes the full-window version and the editor's thumbnail.
/// `web/src/ui/openings.ts` mirrors this file.
struct OpeningArt {
    let channel: Channel
    let opening: Opening
    private let accent: Color, ink: Color

    init(channel: Channel) {
        self.channel = channel
        opening = [.clip, .none].contains(channel.playedOpening) ? .glow : channel.playedOpening
        accent = Color(hex: channel.accent); ink = Color(hex: channel.ink)
    }

    /// Everything a drawing needs to know about the space it's in.
    private struct Stage {
        var size: CGSize, c: CGPoint, room: CGSize
        /// The unit drawings are measured in, so proportions hold in any window shape.
        var u: CGFloat
        var reach: CGFloat { hypot(max(c.x, size.width - c.x), max(c.y, size.height - c.y)) }
        var full: CGRect { CGRect(origin: .zero, size: size) }
    }

    func draw(_ g: inout GraphicsContext, size: CGSize, covered: CGFloat, t: Double) {
        guard size.width > covered, size.height > 0 else { return }
        let room = CGSize(width: size.width - covered, height: size.height)
        let s = Stage(size: size, c: CGPoint(x: covered + room.width / 2, y: size.height / 2), room: room, u: min(room.width, room.height * 1.6))
        g.fill(Path(s.full), with: .color(ink))
        switch opening {
        case .curtain: curtain(&g, s, t)
        case .stardust: stardust(&g, s, t)
        case .iris: iris(&g, s, t)
        case .current: current(&g, s, t)
        case .eclipse: eclipse(&g, s, t)
        case .bounce: bounce(&g, s, t)
        case .leader: leader(&g, s, t)
        case .watercolour: watercolour(&g, s, t)
        case .rolling: rolling(&g, s, t)
        case .rising: rising(&g, s, t)
        default: glow(&g, s, t)
        }
    }

    // MARK: Pieces

    private func seg(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
    private func out(_ x: Double, _ power: Double = 3) -> Double { 1 - pow(1 - x, power) }
    private func inOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    private func mix(_ a: CGFloat, _ b: CGFloat, _ x: Double) -> CGFloat { a + (b - a) * x }
    /// The same "random" number every frame.
    private func rnd(_ i: Int, _ salt: Int = 0) -> Double { let v = sin(Double(i) * 127.1 + Double(salt) * 311.7) * 43758.5453; return v - floor(v) }

    private func circle(_ p: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
    private func radial(_ colors: [Color], _ p: CGPoint, _ r: CGFloat) -> GraphicsContext.Shading { .radialGradient(Gradient(colors: colors), center: p, startRadius: 0, endRadius: max(r, 0.01)) }
    private func shade(_ stops: [(Color, Double)], _ a: CGPoint, _ b: CGPoint) -> GraphicsContext.Shading {
        .linearGradient(Gradient(stops: stops.map { .init(color: $0.0, location: $0.1) }), startPoint: a, endPoint: b)
    }

    private func font(_ s: Stage) -> Font { .wordmark(channel.style, s.u * (channel.style == .condensed ? 0.2 : channel.style == .wide ? 0.125 : 0.15)) }

    /// The wordmark's size on this stage, and how far it had to shrink to fit.
    private func measure(_ g: GraphicsContext, _ s: Stage) -> (size: CGSize, fit: CGFloat) {
        let full = g.resolve(Text(channel.wordmark).font(font(s))).measure(in: CGSize(width: 1e5, height: 1e5))
        let fit = min(1, s.room.width * 0.8 / max(full.width, 1))
        return (CGSize(width: full.width * fit, height: full.height * fit), fit)
    }

    private func word(_ g: GraphicsContext, _ s: Stage, _ color: Color = .white, scale: CGFloat = 1, opacity: Double = 1, blur: CGFloat = 0, dx: CGFloat = 0, dy: CGFloat = 0) {
        guard opacity > 0 else { return }
        let text = g.resolve(Text(channel.wordmark).font(font(s)).foregroundStyle(color)), fit = measure(g, s).fit
        g.drawLayer { l in
            l.opacity = opacity
            if blur > 0.2 { l.addFilter(.blur(radius: blur)) }
            l.translateBy(x: s.c.x + dx, y: s.c.y + dy); l.scaleBy(x: fit * scale, y: fit * scale)
            l.draw(text, at: .zero)
        }
    }

    /// Letters with their centres, for openings that move them one at a time.
    private func letters(_ g: GraphicsContext, _ s: Stage) -> (cells: [(text: String, x: CGFloat, width: CGFloat)], height: CGFloat, fit: CGFloat) {
        let size = { (text: String) in g.resolve(Text(text).font(self.font(s))).measure(in: CGSize(width: 1e5, height: 1e5)) }
        // Trailing spaces are dropped when text is measured, so take the space from between two letters.
        let gap = CGSize(width: size("n n").width - size("nn").width, height: 0)
        let widths = channel.wordmark.map { (String($0), $0 == " " ? gap : size(String($0))) }
        let total = widths.reduce(0) { $0 + $1.1.width }, fit = min(1, s.room.width * 0.8 / max(total, 1))
        var x = -total / 2, cells: [(String, CGFloat, CGFloat)] = []
        for (letter, size) in widths { cells.append((letter, x + size.width / 2, size.width)); x += size.width }
        return (cells, widths.map(\.1.height).max() ?? 0, fit)
    }

    // MARK: Openings

    private func glow(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        let grow = out(seg(t, 0, 0.7))
        g.fill(Path(s.full), with: radial([accent.opacity(0.55), accent.opacity(0)], s.c, s.u * mix(0.1, 0.75, grow)))
        word(g, s, scale: mix(0.88, 1, grow) + 0.03 * seg(t, 0.7, 1.8), opacity: seg(t, 0, 0.4), blur: s.u * 0.012 * (1 - grow))
    }

    /// Velvet curtains part on a lit stage.
    private func curtain(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        let open = inOut(seg(t, 0.3, 1.7))
        g.fill(Path(s.full), with: radial([accent.opacity(0.75), accent.opacity(0.18), .clear], CGPoint(x: s.c.x, y: s.c.y), s.u * mix(0.3, 0.7, open)))
        word(g, s, scale: mix(1.1, 1, out(seg(t, 0.3, 2.2))), opacity: seg(t, 0.35, 0.8))
        let deep = accent.mix(with: .black, by: 0.88), mid = accent.mix(with: .black, by: 0.5), light = accent.mix(with: .black, by: 0.08)
        for side in [-1.0, 1.0] {
            let far = side < 0 ? s.c.x : s.size.width - s.c.x, inner = far * 1.02 * open, folds = max(6, Int(far / (s.u * 0.062)))
            // The gathered cloth lags behind at the hem.
            let hem = s.u * 0.07 * sin(.pi * open)
            g.fill(Path(CGRect(x: s.c.x + side * inner - (side > 0 ? s.u * 0.09 : 0), y: 0, width: s.u * 0.09, height: s.size.height)),
                   with: shade([(.black.opacity(0), 0), (.black.opacity(0.55), 1)], CGPoint(x: s.c.x + side * (inner - s.u * 0.09), y: 0), CGPoint(x: s.c.x + side * inner, y: 0)))
            for i in 0..<folds {
                let sway = { (k: Int) in s.u * 0.005 * sin(t * 2.4 + Double(k) * 1.3) }
                let a = inner + (far - inner) * CGFloat(i) / CGFloat(folds) + sway(i), b = inner + (far - inner) * CGFloat(i + 1) / CGFloat(folds) + sway(i + 1) + 1
                let x0 = s.c.x + side * a, x1 = s.c.x + side * b
                // Neighbouring folds share an edge all the way down.
                let drag = { (k: Int) in -side * hem * (1 - CGFloat(k) / CGFloat(folds)) }
                let fold = Path { p in
                    p.move(to: CGPoint(x: x0, y: 0)); p.addLine(to: CGPoint(x: x1, y: 0))
                    p.addQuadCurve(to: CGPoint(x: x1 + drag(i + 1), y: s.size.height), control: CGPoint(x: x1, y: s.size.height * 0.6))
                    p.addLine(to: CGPoint(x: x0 + drag(i), y: s.size.height))
                    p.addQuadCurve(to: CGPoint(x: x0, y: 0), control: CGPoint(x: x0, y: s.size.height * 0.6))
                }
                g.fill(fold, with: shade([(deep, 0), (mid, 0.28), (light, 0.46 + 0.08 * rnd(i)), (mid, 0.72), (deep, 1)], CGPoint(x: x0, y: 0), CGPoint(x: x1, y: 0)))
                g.fill(fold, with: shade([(.black.opacity(0.55), 0), (.black.opacity(0.05), 0.4), (.black.opacity(0.6), 1)], .zero, CGPoint(x: 0, y: s.size.height)))
            }
        }
    }

    /// Specks of light drift out of a night sky and gather into the name.
    private func stardust(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        g.fill(Path(s.full), with: shade([(ink, 0), (ink.mix(with: accent, by: 0.35), 1)], .zero, CGPoint(x: 0, y: s.size.height)))
        for i in 0..<110 {
            let p = CGPoint(x: rnd(i, 1) * s.size.width, y: pow(rnd(i, 2), 1.4) * s.size.height)
            g.fill(circle(p, s.u * (0.0006 + 0.0011 * rnd(i, 3))), with: .color(.white.opacity(0.25 + 0.35 * sin(t * (1 + 3 * rnd(i, 4)) + Double(i)))))
        }
        let box = measure(g, s).size, lit = seg(t, 0.95, 1.5)
        g.drawLayer { l in
            l.blendMode = .plusLighter
            for i in 0..<240 {
                let late = rnd(i, 5) * 0.4, p = inOut(seg(t, late, late + 1.05)), after = seg(t, 1.35, 2.3)
                let from = CGPoint(x: rnd(i, 6) * s.size.width, y: s.size.height * (0.35 + 0.8 * rnd(i, 7)))
                let to = CGPoint(x: s.c.x + (rnd(i, 8) - 0.5) * box.width * 1.02, y: s.c.y + (rnd(i, 9) - 0.5) * box.height * 0.62)
                let swirl = sin(.pi * p) * (rnd(i, 10) - 0.5) * s.u * 0.32
                let at = CGPoint(x: mix(from.x, to.x, p) + swirl, y: mix(from.y, to.y, p) - abs(swirl) * 0.5 - after * s.u * 0.09 * rnd(i, 11))
                let r = s.u * (0.0009 + 0.0022 * pow(rnd(i, 12), 3)), a = seg(t, late * 0.5, late * 0.5 + 0.3) * (1 - after) * (0.5 + 0.5 * sin(t * 9 + Double(i)) * 0.5 + 0.25)
                l.fill(circle(at, r * 5), with: radial([accent.opacity(0.55 * a), accent.opacity(0)], at, r * 5))
                l.fill(circle(at, r), with: .color(.white.opacity(a)))
            }
        }
        word(g, s, accent, scale: 1.01, opacity: lit * (0.9 - 0.4 * seg(t, 1.5, 2.2)), blur: s.u * 0.022)
        word(g, s, opacity: lit)
    }

    /// A camera's iris opens.
    private func iris(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        g.fill(Path(s.full), with: radial([accent.mix(with: .white, by: 0.35), accent, ink.mix(with: accent, by: 0.4), ink], s.c, s.reach * mix(0.55, 1.15, out(seg(t, 0.3, 2)))))
        word(g, s, scale: mix(0.72, 1, out(seg(t, 0.3, 1.8))), opacity: seg(t, 0.35, 0.8), blur: s.u * 0.012 * (1 - out(seg(t, 0.4, 1.3))))
        let open = inOut(seg(t, 0.35, 1.75)), n = 9
        let r = s.u * 0.05 * out(seg(t, 0, 0.3)) * (1 + 0.12 * sin(t * 14) * (1 - seg(t, 0, 0.45))) + s.reach * 1.1 * open
        guard open < 1 else { return }
        let turn = 1.15 * (1 - open) - 0.4, far = s.reach * 3
        let corner = (0..<n).map { k -> CGPoint in let a = turn + Double(k) / Double(n) * 2 * .pi; return CGPoint(x: s.c.x + r * cos(a), y: s.c.y + r * sin(a)) }
        let edge = (0..<n).map { k -> CGPoint in
            // Along the opening's side, so blades overlap the way real ones do. With no opening, tangent to it.
            let a = turn + (Double(k) + 0.5) / Double(n) * 2 * .pi + .pi / 2
            return CGPoint(x: corner[k].x + cos(a) * far, y: corner[k].y + sin(a) * far)
        }
        for k in 0..<n {
            let next = (k + 1) % n, light = 0.5 + 0.5 * cos(turn + Double(k) / Double(n) * 2 * .pi + 0.9)
            let blade = Path { p in p.move(to: corner[k]); p.addLine(to: edge[k]); p.addLine(to: edge[next]); p.addLine(to: corner[next]); p.closeSubpath() }
            let dark = ink.mix(with: .black, by: 0.35), sheen = ink.mix(with: accent, by: 0.1 + 0.28 * light)
            g.fill(blade, with: .linearGradient(Gradient(colors: [sheen, dark]), startPoint: corner[k], endPoint: CGPoint(x: mix(corner[k].x, edge[next].x, 0.22), y: mix(corner[k].y, edge[next].y, 0.22))))
            g.stroke(Path { p in p.move(to: corner[k]); p.addLine(to: edge[k]) }, with: .color(accent.mix(with: .white, by: 0.3).opacity(0.25 + 0.35 * light)), lineWidth: max(0.75, s.u * 0.0014))
        }
    }

    /// Bands of light run past like water and leave the name behind.
    private func current(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        g.fill(Path(s.full), with: shade([(ink, 0.2), (ink.mix(with: accent, by: 0.4), 1)], .zero, CGPoint(x: 0, y: s.size.height)))
        let rise = out(seg(t, 0, 1.3)), settle = seg(t, 1.1, 2.2)
        g.drawLayer { l in
            l.blendMode = .plusLighter
            for k in 0..<9 {
                let d = Double(k), base = s.c.y + s.u * (0.2 + 0.03 * d - 0.62 * sin(.pi * min(1, rise)) * (0.5 - d / 16)) + (1 - rise) * s.size.height * 0.55
                let swell = s.u * (0.05 + 0.012 * d) * (1.25 - 0.6 * settle)
                func y(_ x: CGFloat, _ lift: Double) -> CGFloat { base + swell * sin(Double(x / s.u) * (3.1 + 0.32 * d) - t * (3.4 - 0.18 * d) + d * 0.62 + lift) }
                let steps = 60, xs = (0...steps).map { s.size.width * CGFloat($0) / CGFloat(steps) }
                let top = xs.map { CGPoint(x: $0, y: y($0, 0)) }, low = xs.reversed().map { CGPoint(x: $0, y: y($0, 0.55) + s.u * 0.045) }
                let band = Path { p in p.addLines(top + low); p.closeSubpath() }
                let hue = accent.mix(with: k % 3 == 0 ? .white : ink, by: k % 3 == 0 ? 0.35 : 0.15 * Double(k % 3))
                let head = min(1.35, 0.1 + 1.5 * seg(t, 0, 1.2))
                g.opacity = 1
                l.fill(band, with: shade([(hue.opacity(0.05), 0), (hue.opacity(0.38), min(1, max(0.01, head - 0.35))), (hue.opacity(0.1), 1)], .zero, CGPoint(x: s.size.width, y: 0)))
                l.stroke(Path { p in p.addLines(top) }, with: .color(hue.mix(with: .white, by: 0.4).opacity(0.35 * (1 - 0.5 * settle))), lineWidth: max(0.6, s.u * 0.0013))
            }
        }
        // The name is uncovered left to right with a soft edge.
        let box = measure(g, s).size, left = s.c.x - box.width / 2 - s.u * 0.05, edge = mix(left - s.u * 0.15, s.c.x + box.width / 2 + s.u * 0.2, inOut(seg(t, 0.55, 1.45)))
        g.drawLayer { l in
            l.clipToLayer { m in m.fill(Path(s.full), with: shade([(.black, 0), (.black.opacity(0), 1)], CGPoint(x: edge - s.u * 0.12, y: 0), CGPoint(x: edge, y: 0))) }
            word(l, s)
        }
    }

    /// The moon slides across the sun; the name appears in totality.
    private func eclipse(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        let night = ink.mix(with: .black, by: 0.6)
        g.fill(Path(s.full), with: .color(night))
        let slide = inOut(seg(t, 0, 1.1)), grow = out(seg(t, 1.1, 2.3)), box = measure(g, s).size
        let wide = min(max(s.u * 0.24, box.width * 0.6), s.size.height * 0.42), r = mix(s.u * 0.15, wide, grow), total = seg(t, 0.8, 1.15)
        let warm = accent.mix(with: Color(hex: "#FFD9A0"), by: 0.35)
        // Corona
        for (reach, strength) in [(2.6, 0.35), (1.7, 0.5), (1.22, 0.9)] {
            let R = r * reach, rim = r / R
            g.fill(circle(s.c, R), with: .radialGradient(Gradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: rim * 0.93), .init(color: warm.opacity(strength * total * (1 - 0.45 * grow)), location: rim), .init(color: warm.opacity(0), location: 1)]), center: s.c, startRadius: 0, endRadius: R))
        }
        g.drawLayer { l in
            l.opacity = seg(t, 0, 0.25) * (1 - seg(t, 1.0, 1.2))
            l.fill(circle(s.c, r * 1.5), with: radial([warm.opacity(0.5), warm.opacity(0)], s.c, r * 1.5))
            l.fill(circle(s.c, r), with: .color(.white))
        }
        let moon = CGPoint(x: s.c.x + r * 2.15 * (1 - slide), y: s.c.y - r * 0.55 * (1 - slide))
        g.fill(circle(moon, r * 1.005), with: .color(night))
        g.stroke(circle(s.c, r), with: .color(.white.opacity(total * (0.85 - 0.6 * grow))), lineWidth: max(1, s.u * 0.0022))
        // The last bead of sunlight
        let bead = sin(.pi * seg(t, 0.98, 1.55)), spot = CGPoint(x: s.c.x - r * 0.75, y: s.c.y + r * 0.66)
        if bead > 0 {
            g.drawLayer { l in
                l.blendMode = .plusLighter; l.opacity = bead
                l.fill(circle(spot, s.u * 0.2), with: radial([.white, warm.opacity(0.45), .clear], spot, s.u * 0.2))
                let streak = CGRect(x: spot.x - s.u * 0.55, y: spot.y - s.u * 0.0035, width: s.u * 1.1, height: s.u * 0.007)
                l.fill(Path(ellipseIn: streak), with: radial([.white.opacity(0.9), .clear], spot, s.u * 0.55))
            }
        }
        word(g, s, scale: mix(0.94, 1, out(seg(t, 1.25, 2.2))) * min(1, wide * 1.68 / box.width), opacity: seg(t, 1.3, 1.75), blur: s.u * 0.006 * (1 - seg(t, 1.3, 1.75)))
    }

    /// Letters drop in one after another and land with a wobble.
    private func bounce(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        g.fill(circle(s.c, s.reach * 1.05 * out(seg(t, 0, 0.42), 4)), with: .color(accent))
        let (cells, height, fit) = letters(g, s), dark = ink.mix(with: .black, by: 0.3)
        func row(_ l: GraphicsContext, _ color: Color) {
            for (i, cell) in cells.enumerated() {
                let k = t - 0.18 - Double(i) * 0.085
                guard k > 0 else { continue }
                let y = -s.size.height * 0.75 * exp(-6.5 * k) * abs(cos(9.5 * k)), press = 0.22 * exp(-7 * max(0, k - 0.16)) * (k > 0.16 ? cos(22 * (k - 0.16)) : 0)
                var c = l
                c.translateBy(x: s.c.x + cell.x * fit, y: s.c.y + y + height * fit * 0.32); c.scaleBy(x: fit * (1 + press), y: fit * (1 - press))
                c.draw(c.resolve(Text(cell.text).font(font(s)).foregroundStyle(color)), at: CGPoint(x: 0, y: -height * 0.32))
            }
        }
        row(g, dark)
        let flip = inOut(seg(t, 1.2, 1.75))
        if flip > 0 {
            g.drawLayer { l in
                l.clip(to: circle(s.c, s.reach * 1.02 * flip))
                l.fill(Path(s.full), with: .color(ink)); l.fill(Path(s.full), with: radial([accent.opacity(0.3), .clear], s.c, s.u * 0.6))
                row(l, accent)
            }
        }
    }

    /// The countdown at the head of a film reel, then the title card.
    private func leader(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        let frame = Int(t * 24), beat = 0.44, count = Int(t / beat), cream = accent
        let weave = CGPoint(x: (rnd(frame, 1) - 0.5) * s.u * 0.0035, y: (rnd(frame, 2) - 0.5) * s.u * 0.005), flicker = 0.9 + 0.1 * rnd(frame, 3)
        var c = g
        c.translateBy(x: weave.x, y: weave.y)
        let bleed = s.full.insetBy(dx: -s.u * 0.02, dy: -s.u * 0.02)
        if count < 3 {
            let part = t / beat - Double(count), dark = Color.black.opacity(0.78)
            c.fill(Path(bleed), with: .color(cream.mix(with: .black, by: 0.12 + 0.12 * (1 - flicker) * 10 * 0.1)))
            c.fill(Path { p in p.move(to: s.c); p.addArc(center: s.c, radius: s.reach * 1.2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * part), clockwise: false); p.closeSubpath() }, with: .color(.black.opacity(0.24)))
            let hand = Angle.degrees(-90 + 360 * part).radians, line = max(1, s.u * 0.0028)
            c.stroke(Path { p in p.move(to: s.c); p.addLine(to: CGPoint(x: s.c.x + cos(hand) * s.reach * 1.2, y: s.c.y + sin(hand) * s.reach * 1.2)) }, with: .color(dark), lineWidth: line)
            c.stroke(Path { p in
                p.move(to: CGPoint(x: bleed.minX, y: s.c.y)); p.addLine(to: CGPoint(x: bleed.maxX, y: s.c.y))
                p.move(to: CGPoint(x: s.c.x, y: bleed.minY)); p.addLine(to: CGPoint(x: s.c.x, y: bleed.maxY))
            }, with: .color(dark), lineWidth: line)
            for r in [0.235, 0.205] { c.stroke(circle(s.c, s.u * r), with: .color(dark), lineWidth: line * 1.4) }
            c.draw(c.resolve(Text("\(3 - count)").font(.system(size: s.u * 0.3, weight: .heavy)).foregroundStyle(Color.black.opacity(0.85))), at: s.c)
        } else {
            let k = t - 3 * beat, burn = 1 - out(seg(k, 0, 0.35))
            c.fill(Path(bleed), with: radial([ink.mix(with: cream, by: 0.2), ink], s.c, s.u * 0.75))
            word(c, s, cream, scale: 1 + 0.03 * seg(k, 0, 1.2), opacity: flicker)
            c.fill(Path(bleed), with: .color(cream.opacity(burn)))
        }
        // Dust and scratches, different on every frame
        for i in 0..<9 {
            let p = CGPoint(x: rnd(frame * 13 + i, 4) * s.size.width, y: rnd(frame * 13 + i, 5) * s.size.height)
            g.fill(circle(p, s.u * 0.0022 * rnd(frame + i, 6)), with: .color((count < 3 ? Color.black : cream).opacity(0.55)))
        }
        for i in 0..<2 where rnd(frame / 3 + i, 7) > 0.45 {
            let x = rnd(frame / 5 + i * 7, 8) * s.size.width
            g.fill(Path(CGRect(x: x, y: 0, width: max(0.5, s.u * 0.0009), height: s.size.height)), with: .color((count < 3 ? Color.black : cream).opacity(0.22)))
        }
        g.fill(Path(s.full), with: .radialGradient(Gradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.55), location: 1)]), center: s.c, startRadius: 0, endRadius: s.reach))
    }

    /// Paint blooms on paper and the name soaks in.
    private func watercolour(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        let paper = Color(hex: "#F5F0E4")
        g.fill(Path(s.full), with: .color(paper))
        let paints = [accent, accent.mix(with: Color(hex: "#3F8F6B"), by: 0.55), accent.mix(with: .white, by: 0.35), accent.mix(with: Color(hex: "#F2B45A"), by: 0.6)]
        g.drawLayer { l in
            l.blendMode = .multiply
            for i in 0..<11 {
                let late = 0.07 * Double(i), grow = out(seg(t, late, late + 1.5), 4), a = Double(i) * 2.4
                guard grow > 0 else { continue }
                let away = s.u * 0.075 * sqrt(Double(i)), at = CGPoint(x: s.c.x + cos(a) * away * 1.9, y: s.c.y + sin(a) * away)
                for ring in 0..<4 {
                    let r = s.u * (0.1 + 0.1 * rnd(i, 1)) * grow * (1 - 0.13 * Double(ring))
                    let blob = Path { p in
                        p.addLines((0..<96).map { n in
                            let v = Double(n) / 96 * 2 * .pi, w = Double(i * 5 + ring)
                            let edge = 1 + 0.1 * sin(3 * v + w) + 0.06 * sin(7 * v + w * 1.7 + t * 0.4) + 0.03 * sin(17 * v + w * 2.3) + 0.018 * sin(31 * v + w)
                            return CGPoint(x: at.x + cos(v) * r * edge * 1.25, y: at.y + sin(v) * r * edge)
                        })
                        p.closeSubpath()
                    }
                    l.fill(blob, with: .color(paints[i % paints.count].opacity(0.17)))
                    if ring == 0 { l.stroke(blob, with: .color(paints[i % paints.count].mix(with: .black, by: 0.2).opacity(0.22)), lineWidth: max(0.6, s.u * 0.0018)) }
                }
            }
        }
        let soak = seg(t, 0.75, 1.6)
        word(g, s, ink.mix(with: accent, by: 0.12), opacity: out(soak), blur: s.u * 0.014 * (1 - out(soak)))
    }

    /// Every letter spins on its own drum and stops in turn.
    private func rolling(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        g.fill(Path(s.full), with: radial([accent.opacity(0.4 + 0.2 * seg(t, 1.3, 1.6)), .clear], s.c, s.u * 0.62))
        let (cells, height, fit) = letters(g, s), abc = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ"), digits = Array("0123456789"), pitch = height * 0.92
        var c = g
        c.translateBy(x: s.c.x, y: s.c.y); c.scaleBy(x: fit, y: fit)
        for (i, cell) in cells.enumerated() where cell.text != " " {
            let turns = 9 + i * 2, stop = 0.75 + 0.95 * Double(i) / Double(max(1, cells.count - 1)), left = Double(turns) * pow(1 - seg(t, 0, stop), 2.6)
            let window = CGRect(x: cell.x - cell.width * 0.75, y: -height * 0.5, width: cell.width * 1.5, height: height)
            let drum = Character(cell.text).isNumber ? digits : abc
            c.drawLayer { l in
                l.clip(to: Path(window))
                l.opacity = seg(t, 0, 0.2)
                for step in [Int(floor(left)), Int(floor(left)) + 1] {
                    let glyph = step == 0 ? cell.text : String(drum[Int(rnd(i * 31 + step, 2) * Double(drum.count)) % drum.count])
                    let y = (left - Double(step)) * pitch, shown = max(0, 1 - abs(y) / pitch * 1.1)
                    l.draw(l.resolve(Text(glyph).font(font(s)).foregroundStyle((left < 0.02 ? Color.white : accent).opacity(shown))), at: CGPoint(x: cell.x, y: y))
                }
            }
        }
    }

    /// The name climbs past again and again until one stays.
    private func rising(_ g: inout GraphicsContext, _ s: Stage, _ t: Double) {
        g.fill(Path(s.full), with: shade([(ink, 0.3), (ink.mix(with: accent, by: 0.45), 1)], .zero, CGPoint(x: 0, y: s.size.height)))
        let step = measure(g, s).size.height * 0.86, climb = 11 * pow(1 - seg(t, 0, 1.35), 3), fade = 1 - seg(t, 1.05, 1.5), rows = Int(s.size.height / step / 2) + 2
        for i in -rows...(rows + 1) {
            // Row numbers count what has gone by, so one particular row ends up in the middle.
            let base = Int(floor(climb)), row = i - base, y = (Double(i) + climb - Double(base)) * step
            if row == 0 { word(g, s, scale: 1 + 0.03 * seg(t, 1.3, 1.9), dy: y) }
            else { word(g, s, accent, opacity: (0.5 - 0.055 * abs(y / step)) * fade * seg(t, 0, 0.15), dy: y) }
        }
    }
}

#if os(macOS)
/// Plays the viewer's own clip. It's shown whole, beside the sidebar, over a blurred copy of itself
/// that fills the rest of the window, so there are never bars around it.
private struct ClipOpening: NSViewRepresentable {
    let url: URL
    let covered: CGFloat
    let done: @MainActor @Sendable () -> Void

    final class Screen: NSView {
        let player: AVPlayer
        var covered: CGFloat = 0 { didSet { needsLayout = true } }
        private let front = AVPlayerLayer(), back = AVPlayerLayer()
        private var watch: [NSObjectProtocol] = []

        init(url: URL, done: @escaping @MainActor @Sendable () -> Void) {
            player = AVPlayer(url: url)
            // A local file: start at once instead of filling a buffer first.
            player.automaticallyWaitsToMinimizeStalling = false
            super.init(frame: .zero)
            wantsLayer = true; layerUsesCoreImageFilters = true
            layer?.backgroundColor = .black; layer?.masksToBounds = true
            front.player = player; back.player = player
            front.videoGravity = .resizeAspect; back.videoGravity = .resizeAspectFill
            if let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 40]) { back.filters = [blur] }
            layer?.addSublayer(back); layer?.addSublayer(front)
            for name in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
                watch.append(NotificationCenter.default.addObserver(forName: name, object: player.currentItem, queue: .main) { _ in MainActor.assumeIsolated { done() } })
            }
            player.play()
            // A file that has gone bad since it was chosen shouldn't leave the channel covered.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if let self, player.currentItem?.status != .readyToPlay { done() }
            }
        }
        required init?(coder: NSCoder) { nil }

        func stop() { player.pause(); watch.forEach(NotificationCenter.default.removeObserver); watch = [] }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            // Overscanned, so the blur doesn't darken towards the edges.
            back.frame = bounds.insetBy(dx: -80, dy: -80)
            front.frame = CGRect(x: covered, y: 0, width: max(0, bounds.width - covered), height: bounds.height)
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> Screen { Screen(url: url, done: done) }
    func updateNSView(_ view: Screen, context: Context) { view.covered = covered }
    static func dismantleNSView(_ view: Screen, coordinator: ()) { view.stop() }
}

#endif

/// Checks a file before it's accepted as an opening.
func isPlayableClip(_ url: URL) async -> Bool {
    let asset = AVURLAsset(url: url)
    guard (try? await asset.load(.isPlayable)) == true else { return false }
    return ((try? await asset.loadTracks(withMediaType: .video)) ?? []).isEmpty == false
}
