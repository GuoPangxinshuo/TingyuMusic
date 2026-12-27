import SwiftUI

struct SignalDial: View {
    let notes: SongNotes
    let side: CGFloat
    let frame: SignalFrame?
    let fraction: Double
    let playing: Bool

    var body: some View {
        ZStack {
            DialScale().equatable()
            // Crop just inside the sleeve's square paper edge. Only the
            // readout below depends on the audio clock.
            Sleeve(notes: notes, side: side * 0.72 + 4)
                .frame(width: side * 0.72, height: side * 0.72)
                .clipShape(Circle())
            DialReadout(bands: frame?.bands ?? [], fraction: fraction, playing: playing)
        }
        .frame(width: side, height: side)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Both canvases use the same 1000-unit square, with twelve o'clock at zero.
private enum Dial {
    static let center = CGPoint(x: 500, y: 500)
    static let mint = Color(0x83e6db)
    static let apricot = Color(0xffd394)
    static let iris = Color(0x9dacf8)
    static let light = Gradient(colors: [apricot, Color(0xffbfa7), iris, iris, mint, mint, apricot])
    static let rays: [CGPoint] = (0..<128).map { i in
        let theta = CGFloat(i) * .pi / 64
        return CGPoint(x: sin(theta), y: -cos(theta))
    }

    static func circle(_ radius: CGFloat, at p: CGPoint = center) -> Path {
        Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius,
                               width: radius * 2, height: radius * 2))
    }

    static func tick(_ path: inout Path, _ i: Int, _ start: CGFloat, _ end: CGFloat) {
        let ray = rays[i]
        path.move(to: CGPoint(x: center.x + ray.x * start, y: center.y + ray.y * start))
        path.addLine(to: CGPoint(x: center.x + ray.x * end, y: center.y + ray.y * end))
    }
}

private struct DialScale: View, Equatable {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 1000, y: size.height / 1000)
            let glow = Gradient(stops: [
                .init(color: Color(0x0b1022).opacity(0.90), location: 0),
                .init(color: Dial.iris.opacity(0.15), location: 0.36),
                .init(color: Dial.iris.opacity(0), location: 1)
            ])
            context.fill(Dial.circle(500), with: .radialGradient(glow, center: Dial.center,
                                                                 startRadius: 360, endRadius: 500))
            context.stroke(Dial.circle(364), with: .color(Dial.iris.opacity(0.32)), lineWidth: 2)
            context.stroke(Dial.circle(376), with: .color(Dial.mint.opacity(0.20)), lineWidth: 4)
            context.stroke(Dial.circle(477), with: .color(Dial.iris.opacity(0.28)), lineWidth: 2)

            var minor = Path(), major = Path(), baseline = Path()
            for i in Dial.rays.indices {
                Dial.tick(&baseline, i, 395, 401)
                if i.isMultiple(of: 8) {
                    Dial.tick(&major, i, 477, i.isMultiple(of: 32) ? 496 : 488)
                } else if i.isMultiple(of: 2) {
                    Dial.tick(&minor, i, 477, 483)
                }
            }
            context.stroke(minor, with: .color(Dial.iris.opacity(0.54)), lineWidth: 2.4)
            let tint = GraphicsContext.Shading.conicGradient(Dial.light, center: Dial.center)
            context.opacity = 0.80
            context.stroke(major, with: tint, lineWidth: 4)
            context.opacity = 0.48
            context.stroke(baseline, with: tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
        }
    }
}

private struct DialReadout: View {
    let bands: [Float]
    let fraction: Double
    let playing: Bool

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 1000, y: size.height / 1000)
            let tint = GraphicsContext.Shading.conicGradient(Dial.light, center: Dial.center)
            var bars = Path()
            for i in Dial.rays.indices {
                // Mirror the bass at nine and three, the treble at twelve and six.
                let band = min(31, abs(i % 64 - 32))
                guard bands.indices.contains(band), bands[band].isFinite, bands[band] > 0 else { continue }
                let amplitude = CGFloat(min(1, bands[band]))
                Dial.tick(&bars, i, 395, 401 + 63 * amplitude)
            }
            context.opacity = playing ? 0.94 : 0.55
            context.stroke(bars, with: tint, style: StrokeStyle(lineWidth: 8, lineCap: .round))

            let angle = (fraction.isFinite ? min(1, max(0, fraction)) : 0) * 2 * Double.pi
            context.opacity = 1
            if angle > 0 {
                var played = Path()
                played.addRelativeArc(center: Dial.center, radius: 376,
                                      startAngle: .degrees(-90), delta: .radians(angle))
                context.stroke(played, with: tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            let head = CGPoint(x: 500 + 376 * sin(angle), y: 500 - 376 * cos(angle))
            let glow = Gradient(colors: [Dial.apricot.opacity(0.56), Dial.apricot.opacity(0)])
            context.fill(Dial.circle(36, at: head), with: .radialGradient(glow, center: head,
                                                                          startRadius: 6, endRadius: 36))
            context.fill(Dial.circle(13, at: head), with: .color(Color(0x201e35)))
            context.fill(Dial.circle(10, at: head), with: .color(Dial.apricot))
            context.fill(Dial.circle(5, at: head), with: .color(Color(0xfff8da)))
        }
    }
}
