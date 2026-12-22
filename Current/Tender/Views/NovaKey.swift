import SwiftUI
import UIKit

/// Shared by Nova's place in the menu bar and the voice screen that does the work.
@MainActor @Observable
final class NovaControl {
    enum Phase: String { case ready = "Nova", starting = "Starting", listening = "Listening", thinking = "Thinking", speaking = "Speaking", review = "Check this" }
    /// Voice mode is on.
    var on = false
    var phase = Phase.ready
    /// The chat page should be open.
    var chat = false
    /// The chat page still covers the app, also while it slides away.
    var chatCovers = false
    /// Nothing of Nova's is in the way of another screen.
    var idle: Bool { !on && !chat && !chatCovers }
    let haptics = NovaHaptics()

    func toggle() {
        on.toggle()
        haptics.play(on ? .on : .off)
    }
}

@MainActor
final class NovaHaptics {
    enum Kind { case on, off, chatPoint }
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let tick = UISelectionFeedbackGenerator()

    /// Called as the finger lands, so the tap that follows isn't late.
    func prepare() { medium.prepare(); light.prepare(); tick.prepare() }
    func play(_ kind: Kind) {
        // The recording is silent for this moment, so the buzz isn't heard as speech.
        SpeechHardware.silenceInput(for: 0.09)
        switch kind {
        case .on: medium.impactOccurred()
        case .off: light.impactOccurred()
        case .chatPoint: tick.selectionChanged()
        }
    }
}

/// Nova in the menu bar. Tap for voice, swipe up for chat.
struct NovaKey: View {
    let nova: NovaControl
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touching = false
    @State private var pressed = false
    @State private var lift: CGFloat = 0
    @State private var hint = false
    @State private var pastChatPoint = false
    @State private var ticked = false
    @State private var held = false
    @State private var offersChat = false
    @State private var burst = 0
    @State private var hold: Task<Void, Never>?

    private static let blue = Color(fixed: 0x7EB0D6)
    private var scale: CGFloat { reduceMotion ? 1 : pressed ? 0.86 : nova.on ? 1.3 : 1 }

    var body: some View {
        VStack(spacing: 3) {
            orb
            Text(nova.on ? (nova.phase == .ready ? "Nova" : nova.phase.rawValue) : "Nova")
                .font(.caption2.weight(nova.on ? .bold : .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.opacity).animation(.easeOut(duration: 0.15), value: nova.phase)
        }
        .frame(maxWidth: .infinity, minHeight: 60).contentShape(Rectangle())
        .gesture(touch)
        .onChange(of: touching) { _, touching in if !touching { release() } }
        .onChange(of: nova.on) { _, on in if on { burst += 1 } }
        .confirmationDialog("Nova", isPresented: $offersChat) {
            Button("Open chat") { nova.chat = true }
            Button("Cancel", role: .cancel) {}
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Nova")
        .accessibilityValue(nova.on ? "On, " + nova.phase.rawValue.lowercased() : "Off")
        .accessibilityHint(nova.on ? "Turns voice off" : "Turns voice on")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { nova.toggle() }
        .accessibilityAction(named: "Open chat") { nova.chat = true }
        .accessibilityIdentifier("open-voice")
    }

    private var orb: some View {
        AssistantOrb(size: 29, isPlaying: nova.on)
            .background {
                if nova.on { NovaPulse(color: Self.blue, beating: nova.phase == .listening && !reduceMotion) }
            }
            .background {
                if !reduceMotion, burst > 0 { NovaBurst(color: Self.blue).id(burst) }
            }
            .scaleEffect(scale)
            .animation(reduceMotion ? nil : pressed ? .easeOut(duration: 0.08) : .spring(duration: 0.28, bounce: 0.3), value: scale)
            .offset(y: (nova.on && !reduceMotion ? -3 : 0) - lift)
            .animation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.3), value: nova.on)
            .frame(height: 25)
            .overlay(alignment: .top) {
                Text("Chat").font(.caption.weight(.bold)).foregroundStyle(pastChatPoint ? Tone.ink : Ink.heading)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(pastChatPoint ? Self.blue : Ink.card, in: Capsule())
                    .overlay { Capsule().strokeBorder(Self.blue.opacity(0.7)) }
                    .fixedSize().offset(y: -38 - lift).opacity(hint ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: hint).animation(.easeOut(duration: 0.12), value: pastChatPoint)
            }
    }

    private var touch: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($touching) { _, touching, _ in touching = true }
            .onChanged { value in
                if !pressed { begin() }
                let up = -value.translation.height
                if max(abs(up), abs(value.translation.width)) > 10 { hold?.cancel() }
                guard !held else { return }
                lift = reduceMotion ? 0 : NovaTouch.lift(up: up)
                hint = up >= NovaTouch.hintDistance
                pastChatPoint = up >= NovaTouch.chatDistance
                if pastChatPoint, !ticked { ticked = true; nova.haptics.play(.chatPoint) }
            }
            .onEnded { value in
                hold?.cancel()
                guard !held else { return }
                switch NovaTouch.finished(x: value.translation.width, up: -value.translation.height, speed: -value.velocity.height) {
                case .tap: nova.toggle()
                case .chat: nova.chat = true
                case .nothing: break
                }
            }
    }
    private func begin() {
        pressed = true; held = false; ticked = false
        nova.haptics.prepare()
        hold?.cancel()
        hold = Task {
            do { try await Task.sleep(for: .seconds(0.55)) } catch { return }
            held = true; offersChat = true
        }
    }
    /// Also runs when iOS takes the touch away, so the orb never stays lifted.
    private func release() {
        hold?.cancel()
        pressed = false; hint = false; pastChatPoint = false
        withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.25)) { lift = 0 }
    }
}

/// One ring that spreads as Nova turns on.
private struct NovaBurst: View {
    let color: Color
    @State private var spread = false
    var body: some View {
        Circle().strokeBorder(color, lineWidth: 2).scaleEffect(spread ? 1.9 : 1).opacity(spread ? 0 : 0.9)
            .onAppear { withAnimation(.easeOut(duration: 0.34)) { spread = true } }
    }
}
/// A steady ring while Nova is on. It breathes while listening.
private struct NovaPulse: View {
    let color: Color
    let beating: Bool
    var body: some View {
        ZStack {
            Circle().strokeBorder(color, lineWidth: 1.5).padding(-2)
            if beating {
                Circle().stroke(color, lineWidth: 1.5)
                    .phaseAnimator([false, true]) { ring, out in ring.scaleEffect(out ? 1.4 : 1.08).opacity(out ? 0 : 0.6) }
                        animation: { out in out ? .easeOut(duration: 1.1) : .linear(duration: 0.01) }
            }
        }
    }
}
