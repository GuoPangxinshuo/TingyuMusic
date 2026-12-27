import SwiftUI

struct SpectralTrail: View {
    let data: SignalData
    let position: Double
    let reduced: Bool

    private static let light = Gradient(colors: [Color(0x83e6db), Color(0xa8b7ff), Color(0xffd394)])

    var body: some View {
        ZStack {
            TrailScale(edges: data.bandEdges).equatable()
            Canvas { context, size in
                guard position.isFinite, position >= 0, data.duration > 0 else { return }
                let plot = TrailPlot(size: size)
                let now = min(position, data.duration)
                let steps = reduced ? 5 : 13
                for row in (0...steps).reversed() {
                    let age = Double(row) / Double(steps)
                    let time = now - 1.3 * age
                    // Never stretch the first frame into nonexistent history.
                    guard time >= 0 else { continue }
                    let levels = data.frame(at: time).bands
                    guard levels.contains(where: { $0 > 0 }) else { continue }

                    let start = plot.point(0, age: age), end = plot.point(1, age: age)
                    let tint = GraphicsContext.Shading.linearGradient(Self.light, startPoint: start, endPoint: end)
                    let line = plot.ridge(levels, from: start)
                    var face = line
                    face.addLine(to: end)
                    face.addLine(to: start)
                    face.closeSubpath()
                    context.opacity = row == 0 ? 0.75 : 0.26
                    context.fill(face, with: .color(Color(0x0b1225)))
                    if row == 0 {
                        context.opacity = 0.13
                        context.fill(face, with: tint)
                        context.stroke(line, with: tint, lineWidth: 5)
                    }
                    context.opacity = row == 0 ? 1 : 0.56 - 0.4 * age
                    context.stroke(line, with: tint, lineWidth: row == 0 ? 1.9 : 1)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("频谱山峦，从左到右为低频到高频，前排为当前频谱")
    }
}

private struct TrailPlot {
    let size: CGSize
    var shift: CGFloat { size.width * 0.06 }
    var width: CGFloat { max(1, size.width - shift - 18) }
    var height: CGFloat { max(1, size.height - 23) }

    func point(_ fraction: CGFloat, age: CGFloat = 0) -> CGPoint {
        CGPoint(x: 9 + fraction * width + age * shift, y: 3 + height * (1 - 0.38 * age))
    }

    // Pass through each band centre. Horizontal tangents at extrema keep
    // interpolated peaks inside the measured range, including silent bins.
    func ridge(_ levels: [Float], from start: CGPoint) -> Path {
        let step = width / CGFloat(levels.count)
        func y(_ i: Int) -> CGFloat { start.y - CGFloat(levels[i]) * height * 0.62 }
        var path = Path()
        path.move(to: CGPoint(x: start.x, y: y(0)))
        var p = CGPoint(x: start.x + step / 2, y: y(0))
        path.addLine(to: p)
        var tangent: CGFloat = 0
        for i in 1..<levels.count {
            let q = CGPoint(x: p.x + step, y: y(i))
            let a = q.y - p.y, b = i + 1 < levels.count ? y(i + 1) - q.y : 0
            let next = a * b > 0 ? 2 * a * b / (a + b) : 0
            path.addCurve(to: q, control1: CGPoint(x: p.x + step / 3, y: p.y + tangent / 3),
                          control2: CGPoint(x: q.x - step / 3, y: q.y - next / 3))
            tangent = next
            p = q
        }
        path.addLine(to: CGPoint(x: start.x + width, y: p.y))
        return path
    }
}

private struct TrailScale: View, Equatable {
    let edges: [Double]

    // The FFT rounds band boundaries to bins, especially in the bass.
    // Interpolate inside that actual band, not an ideal log-frequency axis.
    private func fraction(_ hz: Double) -> CGFloat? {
        guard let i = edges.firstIndex(where: { $0 >= hz }), i > 0 else { return nil }
        let part = (hz - edges[i - 1]) / (edges[i] - edges[i - 1])
        return (Double(i - 1) + part) / Double(edges.count - 1)
    }

    var body: some View {
        Canvas { context, size in
            let plot = TrailPlot(size: size)
            let ink = Color(0xcbd9f2)
            var grid = Path(), ticks = Path()
            for i in 0...3 {
                let age = CGFloat(i) / 3
                grid.move(to: plot.point(0, age: age))
                grid.addLine(to: plot.point(1, age: age))
            }
            var rightEdge: CGFloat = -6
            for hz in [50, 200, 500, 1000, 2000, 4000, 8000, 16000] {
                guard let fraction = fraction(Double(hz)) else { continue }
                let p = plot.point(fraction)
                let label = hz < 1000 ? "\(hz) Hz" : "\(hz / 1000) kHz"
                let text = context.resolve(Text(verbatim: label)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(ink.opacity(0.86)))
                let half = text.measure(in: size).width / 2
                let x = min(size.width - half, max(half, p.x))
                guard x - half >= rightEdge + 6 else { continue }
                rightEdge = x + half
                context.draw(text, at: CGPoint(x: x, y: size.height - 7))
                grid.move(to: p)
                grid.addLine(to: plot.point(fraction, age: 1))
                ticks.move(to: p)
                ticks.addLine(to: CGPoint(x: p.x, y: p.y + 4))
            }
            context.stroke(grid, with: .color(ink.opacity(0.15)), lineWidth: 0.75)
            context.stroke(ticks, with: .color(ink.opacity(0.55)), lineWidth: 1)
        }
    }
}
