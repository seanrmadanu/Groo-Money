import SwiftUI
import UserNotifications

/// A short walk through the real screens for someone new. It starts by itself once for an empty
/// account, and again whenever it's asked for in Settings.
@MainActor @Observable
final class AppTour {
    enum Stop: Int, CaseIterable {
        case home, budgets, groceries, activity, nova, connect, reminders
        /// The screen shown behind the card, by its tab number.
        var tab: Int {
            switch self {
            case .home, .nova, .reminders: 0
            case .budgets: 1
            case .groceries: 3
            case .activity: 2
            case .connect: 4
            }
        }
        var symbol: String {
            switch self {
            case .home: "square.grid.2x2"
            case .budgets: "chart.pie"
            case .groceries: "basket"
            case .activity: "chart.xyaxis.line"
            case .nova: "waveform"
            case .connect: "link"
            case .reminders: "bell"
            }
        }
        var title: String {
            switch self {
            case .home: "Welcome to \(AppName.text)"
            case .budgets: "Plan with envelopes"
            case .groceries: "Know the price before you pay"
            case .activity: "See where it went"
            case .nova: "Ask Nova"
            case .connect: "Connect your accounts"
            case .reminders: "Get a heads-up before bills"
            }
        }
        var text: String {
            switch self {
            case .home: "Home shows your accounts, cash and latest purchases. Tap + at the top to record a purchase."
            case .budgets: "Give each kind of spending a share of your month, then see what’s left in it."
            case .groceries: "Plan your shopping by day and keep prices. Shopping Mode checks a purchase against your budget."
            case .activity: "Look back at your spending by month or for the last 7 days."
            case .nova: "Tap Nova to talk, or swipe up on it to chat. Try “Add milk to groceries.”"
            case .connect: "Tap your picture on Home to open Settings. Add a bank or cash there, or connect Claude or ChatGPT to budget for you."
            case .reminders: "\(AppName.text) can remind you before a subscription renews, a free trial ends or a shopping trip starts. You choose which ones."
            }
        }
    }
    private(set) var stop: Stop?
    var active: Bool { stop != nil }

    func start() { stop = .home }
    func next() { stop = stop.flatMap { Stop(rawValue: $0.rawValue + 1) } }
    func back() { if let stop, let earlier = Stop(rawValue: stop.rawValue - 1) { self.stop = earlier } }
    func end() { stop = nil }

    /// Remembered for each account on this iPhone.
    static func seenKey(_ store: LedgerStore) -> String { "appTourSeen." + store.root.lastPathComponent }
    static func shouldStart(for store: LedgerStore) -> Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--app-tour-test") { return true }
        if arguments.contains("--ui-testing") || arguments.contains("--test-accounts") { return false }
        #endif
        return store.storageHealthy && store.ledger.isUntouched && !UserDefaults.standard.bool(forKey: seenKey(store))
    }
}

/// Dims the page and explains it. The menu bar stays visible below, so people see where each screen lives.
struct AppTourOverlay: View {
    let tour: AppTour
    let dockHeight: CGFloat
    @Environment(LedgerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var asking = false

    var body: some View {
        if let stop = tour.stop {
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.35).ignoresSafeArea().contentShape(Rectangle()).onTapGesture {}
                    .accessibilityHidden(true)
                // Large text can make the card taller than the screen.
                ViewThatFits(in: .vertical) {
                    card(stop)
                    ScrollView { card(stop) }.scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxWidth: 520).padding(.horizontal, Gap.card).padding(.top, Gap.item).padding(.bottom, dockHeight + 12)
            }
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { tour.end() }
            .transition(.opacity)
            .onChange(of: stop, initial: true) { _, _ in titleFocused = true }
        }
    }

    private func card(_ stop: AppTour.Stop) -> some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            HStack {
                Image(systemName: stop.symbol).font(.title3.weight(.semibold)).foregroundStyle(Tone.ink)
                    .frame(width: 44, height: 44).background(Tone.home, in: Circle()).accessibilityHidden(true)
                Spacer()
                if stop != AppTour.Stop.allCases.last {
                    Button("Skip") { tour.end() }.font(.subheadline.weight(.semibold)).foregroundStyle(Ink.muted)
                        .frame(minWidth: 44, minHeight: 44).accessibilityLabel("Skip tour").accessibilityIdentifier("tour-skip")
                }
            }
            VStack(alignment: .leading, spacing: Gap.small) {
                Text(stop.title).font(.title3.weight(.bold)).foregroundStyle(Ink.heading)
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($titleFocused).accessibilityIdentifier("tour-title")
                Text(stop.text).font(.body).foregroundStyle(Ink.green)
            }.fixedSize(horizontal: false, vertical: true)
            progress(stop)
            buttons(stop)
        }
        .buttonStyle(.plain).padding(Gap.card).frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Round.card))
        .overlay { RoundedRectangle(cornerRadius: Round.card).strokeBorder(Ink.rule).allowsHitTesting(false) }
        .shadow(color: Tone.shade, radius: 16, y: 8)
    }

    private func progress(_ stop: AppTour.Stop) -> some View {
        HStack(spacing: 5) {
            ForEach(AppTour.Stop.allCases, id: \.self) { item in
                Capsule().fill(Ink.heading.opacity(item == stop ? 0.9 : 0.25)).frame(width: item == stop ? 16 : 6, height: 6)
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("Step \(stop.rawValue + 1) of \(AppTour.Stop.allCases.count)")
    }

    @ViewBuilder private func buttons(_ stop: AppTour.Stop) -> some View {
        if stop == .reminders && store.notificationPermission == .notDetermined {
            VStack(spacing: 4) {
                main("Turn On Notifications", id: "tour-notifications") {
                    asking = true
                    Task { _ = await store.enableReminders(); asking = false; tour.end() }
                }.disabled(asking)
                Button { tour.end() } label: {
                    Text("Not Now").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.muted).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.disabled(asking).accessibilityIdentifier("tour-done")
            }
        } else {
            HStack(spacing: Gap.item) {
                if stop != .home {
                    Button { tour.back() } label: {
                        Text("Back").font(.headline).foregroundStyle(Ink.heading).padding(.horizontal, 20).frame(minHeight: 50)
                            .background(Ink.raised, in: Capsule()).contentShape(Capsule())
                    }.accessibilityIdentifier("tour-back")
                }
                if stop == AppTour.Stop.allCases.last { main("Done", id: "tour-done") { tour.end() } }
                else { main(stop == .home ? "Show Me Around" : "Next", id: "tour-next") { tour.next() } }
            }
        }
    }
    private func main(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(Ink.onAction).frame(maxWidth: .infinity, minHeight: 50)
                .background(Ink.action, in: Capsule()).contentShape(Capsule())
        }.accessibilityIdentifier(id)
    }
}
