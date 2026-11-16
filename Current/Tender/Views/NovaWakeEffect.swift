import SwiftUI

struct NovaWakeEffect: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var waveExpanded = false
    @State private var borderVisible = false
    let listening: Bool
    let orb: CGRect

    private let accent = Color(red: 0.37, green: 0.82, blue: 1.0)
    private let blue = Color(red: 0.24, green: 0.40, blue: 1.0)
    private var glow: LinearGradient {
        LinearGradient(colors: [accent, blue, accent], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        GeometryReader { geometry in
            if listening {
                if !orb.isEmpty, !reduceMotion {
                    let origin = geometry.frame(in: .global).origin
                    let frame = orb.offsetBy(dx: -origin.x, dy: -origin.y)
                    let radius = hypot(max(frame.midX, geometry.size.width - frame.midX),
                                       max(frame.midY, geometry.size.height - frame.midY))
                    Circle().strokeBorder(glow, lineWidth: 2)
                        .frame(width: frame.width, height: frame.height)
                        .scaleEffect(waveExpanded ? max(1, radius * 2 / max(1, frame.width)) : 1)
                        .opacity(waveExpanded ? 0 : 0.95)
                        .position(x: frame.midX, y: frame.midY)
                }
                let edge = RoundedRectangle(cornerRadius: min(54, geometry.size.width * 0.14))
                edge.strokeBorder(glow, lineWidth: 4)
                    .shadow(color: accent.opacity(0.85), radius: 7)
                    .padding(2)
                    .opacity(borderVisible ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: listening) {
            waveExpanded = false
            borderVisible = false
            guard listening else { return }
            if reduceMotion {
                borderVisible = true
                return
            }
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.8)) { waveExpanded = true }
            do { try await Task.sleep(for: .milliseconds(470)) } catch { return }
            withAnimation(.easeOut(duration: 0.25)) { borderVisible = true }
        }
    }
}
