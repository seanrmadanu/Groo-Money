import SwiftUI

extension EnvironmentValues {
    @Entry var novaWeaveOrigin: CGPoint? = nil
}

struct WovenThreads: View {
    @Environment(\.novaWeaveOrigin) private var origin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var center = CGPoint.zero
    @State private var active = false

    var body: some View {
        GeometryReader { proxy in
            ThreadField(strands: Self.weave(in: proxy.size), center: center,
                        progress: active ? 1 : 0)
                .onChange(of: origin != nil, initial: true) { _, enabled in
                    if let origin {
                        let frame = proxy.frame(in: .global)
                        center = CGPoint(x: origin.x - frame.minX, y: origin.y - frame.minY)
                    }
                    let sweep = Animation.timingCurve(0.22, 0.35, 0.5, 1, duration: 1.85)
                    withAnimation(enabled && !reduceMotion ? sweep : nil) {
                        active = enabled
                    }
                }
        }
    }

    // Keep the path outside the animating view so only its ink changes per frame.
    private static func weave(in size: CGSize) -> Path {
        let pitch: CGFloat = 11
        var strands = Path()
        for row in 0...Int(ceil(size.height / pitch)) {
            let dy = row.isMultiple(of: 2) ? pitch - 1.6 : 1.6 - pitch
            for column in stride(from: row % 2, through: Int(ceil(size.width / pitch)), by: 2) {
                let x = CGFloat(column) * pitch, y = CGFloat(row) * pitch
                strands.move(to: CGPoint(x: x - pitch + 1.6, y: y - dy))
                strands.addLine(to: CGPoint(x: x + pitch - 1.6, y: y + dy))
            }
        }
        return strands
    }
}

private struct ThreadField: View, Animatable {
    let strands: Path
    let center: CGPoint
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private static let resting = Ink.accent.opacity(0.105)
    private static let blue = Color(light: 0x176DA7, dark: 0x54C7FF).opacity(0.16)

    var body: some View {
        Canvas(rendersAsynchronously: true) { context, size in
            context.stroke(strands, with: ink(in: size),
                           style: StrokeStyle(lineWidth: 0.85, lineCap: .round))
        }
    }

    private func ink(in size: CGSize) -> GraphicsContext.Shading {
        guard progress > 0 else { return .color(Self.resting) }
        guard progress < 1 else { return .color(Self.blue) }
        let reach = max(1, hypot(max(center.x, size.width - center.x),
                                 max(center.y, size.height - center.y)))
        let width = reach * 0.34
        let radius = progress * (reach + width)
        let transition = Gradient(colors: [Self.blue, Self.resting])
        return .radialGradient(transition, center: center,
                               startRadius: max(0, radius - width), endRadius: radius)
    }
}
