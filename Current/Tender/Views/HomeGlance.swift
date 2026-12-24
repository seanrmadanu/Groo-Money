import SwiftUI

/// The top of Home: a greeting, then weather and the next bill. The cards take turns by themselves
/// and wait after a touch. They stay still for Reduce Motion, VoiceOver and Switch Control.
struct HomeGlance: View {
    private enum Page: Hashable { case greeting, weather, bill }
    /// Anything here changing starts the wait for the next card again.
    private struct Turn: Equatable { var moves: Bool; var pages: [Page] }
    @Environment(LedgerStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    let now: Date
    let name: String?
    @State private var weather = HomeWeatherService()
    @State private var page: Page? = .greeting
    /// The card last shown by a swipe or its turn. Turning the phone moves the scroll position, but not this.
    @State private var chosen = Page.greeting
    @State private var touching = false
    @State private var justTouched = false

    /// Screen tests stay still unless they ask for movement.
    private static let still: Bool = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--still-cards") || (arguments.contains("--ui-testing") && !arguments.contains("--moving-cards"))
        #else
        return false
        #endif
    }()
    private var moves: Bool { !Self.still && phase == .active && !touching && !reduceMotion && !voiceOver && !switchControl }

    private var pages: [Page] {
        [.greeting] + (weather.status == .off ? [] : [.weather]) + (store.ledger.nextBill(at: now) == nil ? [] : [.bill])
    }

    var body: some View {
        let pages = pages
        VStack(alignment: .leading, spacing: 7) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(pages, id: \.self) { item in
                        content(item).padding(.trailing, 10)
                            .containerRelativeFrame(.horizontal, alignment: .leading)
                    }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollPosition(id: $page).scrollIndicators(.hidden)
            .accessibilityIdentifier("home-glance")
            .onScrollPhaseChange { old, new in
                if new == .tracking || new == .interacting { touching = true; justTouched = true }
                guard new == .idle, old != .idle else { return }
                touching = false
                if let page { chosen = page }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { old, new in
                guard old > 0, old != new else { return }
                page = nil
                Task { page = chosen }
            }
            if pages.count > 1 {
                HStack(spacing: 5) {
                    ForEach(pages, id: \.self) { item in
                        Capsule().fill(Ink.heading.opacity(item == page ? 0.9 : 0.35)).frame(width: item == page ? 14 : 5, height: 5)
                    }
                }.accessibilityHidden(true)
            }
        }
        .onAppear { touching = false }
        .task(id: Turn(moves: moves, pages: pages)) { await takeTurns(pages) }
        .onChange(of: now) { _, now in if phase == .active { weather.refresh(now: now) } }
        .onChange(of: phase, initial: true) { _, phase in if phase == .active { weather.refresh() } }
        .onChange(of: pages) { _, pages in if let page, !pages.contains(page) { self.page = .greeting; chosen = .greeting } }
    }

    /// Ends by itself when Home is left, because the task belongs to this view.
    private func takeTurns(_ pages: [Page]) async {
        guard moves, pages.count > 1 else { return }
        do {
            if justTouched { try await Task.sleep(for: .seconds(10)); justTouched = false }
            while true {
                // Larger text takes longer to read.
                try await Task.sleep(for: .seconds(textSize.isAccessibilitySize ? 10 : 6))
                let next = pages[((pages.firstIndex(of: chosen) ?? -1) + 1) % pages.count]
                chosen = next
                withAnimation(.easeInOut(duration: 0.6)) { page = next }
            }
        } catch { }
    }

    @ViewBuilder private func content(_ page: Page) -> some View {
        switch page {
        case .greeting: greeting
        case .weather: weatherPage
        case .bill: bill
        }
    }

    private var greeting: some View {
        let hour = weather.weather?.hour(at: now)
        return card(top: now.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()),
                    title: "Good " + DayPart(at: now).rawValue + (name.map { ", " + $0 } ?? ""),
                    detail: hour.map { temperature($0) + " · " + $0.summary }, symbol: hour?.symbol, heading: true)
    }

    @ViewBuilder private var weatherPage: some View {
        if weather.status == .needsPermission {
            Button { weather.requestPermission() } label: {
                card(top: "Today’s weather", title: "Turn on weather", detail: "Uses your approximate location")
            }.accessibilityIdentifier("home-weather-allow")
        } else if let forecast = weather.weather, let hour = forecast.hour(at: now) {
            card(top: forecast.place.map { "Weather near " + $0 } ?? "Today’s weather",
                 title: temperature(hour) + " " + hour.summary, detail: conditions(forecast, hour), symbol: hour.symbol)
        } else if weather.status == .unsupported {
            card(top: "Today’s weather", title: "Not available here", detail: "Weather covers the United States")
        } else if weather.status == .failed {
            Button { weather.refresh(force: true) } label: {
                card(top: "Today’s weather", title: "Couldn’t get weather", detail: "Tap to try again")
            }
        } else {
            card(top: "Today’s weather", title: "Checking…", detail: nil)
        }
    }

    @ViewBuilder private var bill: some View {
        if let next = store.ledger.nextBill(at: now) {
            NavigationLink { SubscriptionsView() } label: {
                card(top: "Coming up", title: next.headline, detail: next.detail)
            }.accessibilityHint("Opens subscriptions").accessibilityIdentifier("home-next-bill")
        }
    }

    private func temperature(_ hour: HomeWeather.Hour) -> String {
        Measurement<UnitTemperature>(value: hour.temperature, unit: hour.temperatureUnit == "C" ? .celsius : .fahrenheit)
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
    private func conditions(_ forecast: HomeWeather, _ hour: HomeWeather.Hour) -> String {
        let wind = hour.windSpeed.map { "Wind " + $0 }
        let wet = forecast.wetChance(at: now).map { "\($0.percent)% \($0.snow ? "snow" : "rain") today" }
        return [wind, wet].compactMap { $0 }.joined(separator: " · ")
    }

    private func card(top: String, title: String, detail: String?, symbol: String? = nil, heading: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(top).font(.subheadline.weight(.medium)).foregroundStyle(SkyInk.muted)
            Text(title).font(.title2.bold().monospacedDigit()).foregroundStyle(Ink.heading).minimumScaleFactor(0.6)
                .accessibilityAddTraits(heading ? .isHeader : [])
            if let detail {
                HStack(spacing: 5) {
                    if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
                    Text(detail).minimumScaleFactor(0.8)
                }.font(.subheadline).foregroundStyle(SkyInk.muted)
            }
        }
        .lineLimit(textSize.isAccessibilitySize ? nil : 1).multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
