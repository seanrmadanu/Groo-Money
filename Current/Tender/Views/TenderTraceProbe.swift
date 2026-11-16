#if DEBUG
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

struct TenderTraceProbe: UIViewRepresentable {
    @Environment(\.scenePhase) private var phase

    func makeUIView(context: Context) -> UIView {
        guard TenderTrace.enabled else { return UIView() }
        let probe = TraceWindowProbe()
        probe.isUserInteractionEnabled = false
        probe.accessibilityElementsHidden = true
        return probe
    }

    func updateUIView(_ view: UIView, context: Context) {
        (view as? TraceWindowProbe)?.active = phase == .active
    }
}

private final class TraceWindowProbe: UIView {
    private let observer = TraceTouchObserver()
    private weak var observedWindow: UIWindow?
    private var timer: Timer?
    private var lastTick: DispatchTime?
    var active = false {
        didSet { if !active { lastTick = nil } }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window !== observedWindow else { return }
        observedWindow?.removeGestureRecognizer(observer)
        timer?.invalidate()
        timer = nil
        lastTick = nil
        observedWindow = window
        guard let window else { return }

        observer.cancelsTouchesInView = false
        observer.delaysTouchesBegan = false
        observer.delaysTouchesEnded = false
        window.addGestureRecognizer(observer)

        let probeTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                if let self { self.sampleMainLoop() } else { timer.invalidate() }
            }
        }
        probeTimer.tolerance = 0.05
        RunLoop.main.add(probeTimer, forMode: .common)
        timer = probeTimer
    }

    private func sampleMainLoop() {
        guard active, window?.windowScene?.activationState == .foregroundActive else { lastTick = nil; return }
        let now = DispatchTime.now()
        defer { lastTick = now }
        guard let lastTick else { return }
        let elapsedMs = Double(now.uptimeNanoseconds - lastTick.uptimeNanoseconds) / 1_000_000
        if elapsedMs >= 500 { TenderTrace.point(.mainDelay, durationMs: elapsedMs - 250) }
    }
}

/// Observes an entire contact without recognizing or delaying app gestures.
private final class TraceTouchObserver: UIGestureRecognizer {
    private var activeTouches: Set<ObjectIdentifier> = []
    private var span: TenderTrace.Span?

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if activeTouches.isEmpty { span = TenderTrace.begin(.touch) }
        activeTouches.formUnion(touches.map { ObjectIdentifier($0) })
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, outcome: .success)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, outcome: .cancelled)
    }

    override func reset() {
        span?.end(.cancelled)
        span = nil
        activeTouches.removeAll()
        super.reset()
    }

    private func finish(_ touches: Set<UITouch>, outcome: TenderTraceOutcome) {
        activeTouches.subtract(touches.map { ObjectIdentifier($0) })
        if activeTouches.isEmpty {
            span?.end(outcome)
            span = nil
            state = .failed
        }
    }
}
#endif
