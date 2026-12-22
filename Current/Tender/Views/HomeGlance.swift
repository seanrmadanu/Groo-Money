import SwiftUI

/// The top of Home: a greeting, then weather, today's spending and the next bill, one swipe apart.
/// It only moves when swiped.
struct HomeGlance: View {
    private enum Page: Hashable { case greeting, weather, spending, bill }
    @Environment(LedgerStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    let now: Date
    let name: String?
    let openBudgets: () -> Void
    @State private var weather = HomeWeatherService()
    @State private var page: Page? = .greeting
    /// The card last chosen by a swipe. Turning the phone moves the scroll position, but not this.
    @State private var chosen = Page.greeting

    private var pages: [Page] {
        [.greeting] + (weather.status == .off ? [] : [.weather]) + [.spending] + (store.ledger.nextBill(at: now) == nil ? [] : [.bill])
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
                if new == .idle, old != .idle, let page { chosen = page }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { old, new in
                guard old > 0, old != new else { return }
                page = nil
                Task { page = chosen }
            }
            HStack(spacing: 5) {
                ForEach(pages, id: \.self) { item in
                    Capsule().fill(Ink.heading.opacity(item == page ? 0.9 : 0.35)).frame(width: item == page ? 14 : 5, height: 5)
                }
            }.accessibilityHidden(true)
        }
        .onChange(of: now) { _, now in if phase == .active { weather.refresh(now: now) } }
        .onChange(of: phase, initial: true) { _, phase in if phase == .active { weather.refresh() } }
        .onChange(of: pages) { _, pages in if let page, !pages.contains(page) { self.page = .greeting; chosen = .greeting } }
    }

    @ViewBuilder private func content(_ page: Page) -> some View {
        switch page {
        case .greeting: greeting
        case .weather: weatherPage
        case .spending: spending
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

    private var spending: some View {
        Button(action: openBudgets) {
            if let daily = store.ledger.dailySpending(at: now) {
                card(top: "Safe to spend today", title: Money.format(max(0, daily.today)), detail: detail(daily))
            } else {
                card(top: "Safe to spend today", title: "Set a budget", detail: "Then see your amount for each day")
            }
        }.accessibilityHint("Opens Budgets").accessibilityIdentifier("home-safe-to-spend")
    }
    private func detail(_ daily: DailySpending) -> String {
        if daily.monthLeft <= 0 { return "Nothing left this month after bills" }
        if daily.today < 0 { return Money.format(-daily.today) + " over today’s share" }
        return Money.format(daily.monthLeft) + (daily.days == 1 ? " left this month" : " left for \(daily.days) days")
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
