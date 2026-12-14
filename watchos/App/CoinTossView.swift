import SwiftUI
import WatchKit

/// The pre-match coin toss: one face is a goal ("KALE"), the other a ball ("TOP").
/// A tap flips it; the coin narrows and widens as if turning in the air.
struct CoinTossView: View {
    static let coin = Color(red: 0.83, green: 0.63, blue: 0.09)
    static let rim = Color(red: 0.54, green: 0.40, blue: 0.03)
    static let ink = Color(red: 0.23, green: 0.16, blue: 0.02)
    /// Four half turns per toss: the face flips on each and lands on the result.
    private static let halfTurns = 4.0
    private static let duration = 1.1

    @State private var goal = true
    @State private var tossed = false
    @State private var startedAt: Date?

    var body: some View {
        TimelineView(.animation(paused: startedAt == nil)) { context in
            let progress = startedAt.map { min(1, context.date.timeIntervalSince($0) / Self.duration) } ?? 1
            let spinning = progress < 1
            VStack(spacing: 6) {
                Text("YAZI TURA")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                coinFace(progress: progress, spinning: spinning)
                    .frame(width: 100, height: 100)
                Group {
                    if !tossed {
                        Text("Atmak için dokun").font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
                    } else {
                        Text(spinning ? " " : (goal ? "KALE" : "TOP")).font(.system(size: 22, weight: .bold, design: .rounded))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { if !spinning { toss() } }
            .onChange(of: spinning) { _, nowSpinning in
                if !nowSpinning && tossed {
                    startedAt = nil
                    WKInterfaceDevice.current().play(.success)
                }
            }
        }
    }

    private func toss() {
        goal = Bool.random()
        tossed = true
        startedAt = Date()
    }

    private func coinFace(progress: Double, spinning: Bool) -> some View {
        let turn = progress * Self.halfTurns
        let squeeze = spinning ? abs(cos(Double.pi * turn)) : 1
        let face = spinning ? ((Int(turn) % 2 == 0) == goal) : goal
        return Canvas { context, size in
            let r = min(size.width, size.height) / 2
            let cx = size.width / 2
            let cy = size.height / 2
            let rx = max(2, r * squeeze)
            context.fill(Path(ellipseIn: CGRect(x: cx - rx, y: cy - r, width: rx * 2, height: r * 2)), with: .color(Self.rim))
            let inset = 3.0
            let ix = max(1, rx - inset * squeeze)
            context.fill(Path(ellipseIn: CGRect(x: cx - ix, y: cy - r + inset, width: ix * 2, height: (r - inset) * 2)), with: .color(Self.coin))
            guard squeeze > 0.35 else { return }
            if face { drawGoal(context, cx: cx, cy: cy, size: r * 0.62, s: squeeze) } else { drawBall(context, cx: cx, cy: cy, radius: r * 0.5, s: squeeze) }
        }
    }

    /// Posts, crossbar and a net grid; `s` narrows it with the turning coin.
    private func drawGoal(_ context: GraphicsContext, cx: Double, cy: Double, size: Double, s: Double) {
        let half = size * s
        let top = cy - size * 0.42
        let bottom = cy + size * 0.38
        var net = Path()
        for i in 1..<6 {
            let x = cx - half + 2 * half * Double(i) / 6
            net.move(to: CGPoint(x: x, y: top)); net.addLine(to: CGPoint(x: x, y: bottom))
        }
        for j in 1..<4 {
            let y = top + (bottom - top) * Double(j) / 4
            net.move(to: CGPoint(x: cx - half, y: y)); net.addLine(to: CGPoint(x: cx + half, y: y))
        }
        context.stroke(net, with: .color(Self.ink), lineWidth: 1)
        var frame = Path()
        frame.move(to: CGPoint(x: cx - half, y: bottom))
        frame.addLine(to: CGPoint(x: cx - half, y: top))
        frame.addLine(to: CGPoint(x: cx + half, y: top))
        frame.addLine(to: CGPoint(x: cx + half, y: bottom))
        context.stroke(frame, with: .color(Self.ink), lineWidth: 3)
        var ground = Path()
        ground.move(to: CGPoint(x: cx - half * 1.25, y: bottom)); ground.addLine(to: CGPoint(x: cx + half * 1.25, y: bottom))
        context.stroke(ground, with: .color(Self.ink), lineWidth: 2)
    }

    /// A white ball with a dark centre pentagon and five spokes to the rim.
    private func drawBall(_ context: GraphicsContext, cx: Double, cy: Double, radius: Double, s: Double) {
        let ball = Path(ellipseIn: CGRect(x: cx - radius * s, y: cy - radius, width: radius * s * 2, height: radius * 2))
        context.fill(ball, with: .color(.white))
        var pentagon = Path()
        var spokes = Path()
        for i in 0..<5 {
            let a = -Double.pi / 2 + 2 * Double.pi * Double(i) / 5
            let point = CGPoint(x: cx + cos(a) * radius * 0.38 * s, y: cy + sin(a) * radius * 0.38)
            if i == 0 { pentagon.move(to: point) } else { pentagon.addLine(to: point) }
            spokes.move(to: point)
            spokes.addLine(to: CGPoint(x: cx + cos(a) * radius * s, y: cy + sin(a) * radius))
        }
        pentagon.closeSubpath()
        context.stroke(ball, with: .color(Self.ink), lineWidth: 2)
        context.stroke(spokes, with: .color(Self.ink), lineWidth: 2)
        context.fill(pentagon, with: .color(Self.ink))
    }
}
