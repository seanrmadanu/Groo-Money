import Foundation

/// The part of the day used by Home's greeting.
enum DayPart: String {
    case morning, afternoon, evening, night
    init(at date: Date, calendar: Calendar = .current) {
        switch calendar.component(.hour, from: date) {
        case 5..<12: self = .morning
        case 12..<17: self = .afternoon
        case 17..<21: self = .evening
        default: self = .night
        }
    }
}

/// Today's share of what is left this month, after bills.
struct DailySpending: Equatable {
    /// What is left of today's share. Below zero means today went past it.
    var today: Int64
    /// What is left for the whole month after bills.
    var monthLeft: Int64
    /// Days left this month, counting today.
    var days: Int
}

struct NextBill: Equatable {
    var name: String
    /// Nil when a trial's renewal price isn't known.
    var amount: Int64?
    var isTrial: Bool
    /// Whole days from today. Below zero means it is overdue.
    var days: Int

    var headline: String {
        switch days {
        case ..<(-1): "\(name) was due \(-days) days ago"
        case -1: "\(name) was due yesterday"
        case 0: "\(name) today"
        case 1: "\(name) tomorrow"
        default: "\(name) in \(days) days"
        }
    }
    var detail: String {
        guard isTrial else { return amount.map(Money.format) ?? "" }
        let verb = days < 0 ? "Trial ended" : "Trial ends"
        return verb + (amount.map { ", then " + Money.format($0) } ?? ", check the price")
    }
}

extension Ledger {
    /// Uses the same budget, spending and bill figures as Budgets and Shopping Mode.
    /// The smaller of budget left and cash left wins. Nil until this month has a budget.
    func dailySpending(at now: Date = Date()) -> DailySpending? {
        let calendar = MonthlyBudgetPlan.calendar
        let month = month(at: now, calendar: calendar), dayStart = calendar.startOfDay(for: now)
        let budget = budgetPlan(at: month.start, now: now).total
        guard budget > 0 else { return nil }
        let entries = spendingEntries(in: month).filter { $0.fixedExpenseID == nil }
        let spent = entries.reduce(0) { $0 + $1.amount }
        let spentToday = entries.filter { $0.date >= dayStart }.reduce(0) { $0 + $1.amount }
        let bills = upcomingReserve(at: now, calendar: calendar, until: month.end)
        var left = budget - spent - bills
        if !activeAccounts.isEmpty { left = min(left, available - fixedReserve(at: now) - bills) }
        let days = max(1, calendar.dateComponents([.day], from: dayStart, to: month.end).day ?? 1)
        // Share out what the day started with, so a purchase comes off today and not off every day.
        let share = max(0, left + spentToday) / Int64(days)
        return DailySpending(today: min(share - spentToday, max(0, left)), monthLeft: left, days: days)
    }

    /// The next bill or trial ending. An overdue one stays for a week, then gives way to the next.
    func nextBill(at now: Date = Date(), calendar: Calendar = .current) -> NextBill? {
        let today = calendar.startOfDay(for: now)
        return activeRecurring.compactMap { bill -> NextBill? in
            let due = calendar.startOfDay(for: bill.trialEndsAt ?? bill.nextDue)
            guard let days = calendar.dateComponents([.day], from: today, to: due).day, days >= -7 else { return nil }
            return NextBill(name: bill.name, amount: bill.renewalAmountUnknown == true ? nil : bill.amount,
                            isTrial: bill.trialEndsAt != nil, days: days)
        }.min { ($0.days, $0.name) < ($1.days, $1.name) }
    }
}

/// An hourly forecast from the US National Weather Service. Kept in memory only.
struct HomeWeather: Equatable {
    struct Hour: Decodable, Equatable {
        struct Chance: Decodable, Equatable { var value: Double? }
        var startTime: Date
        var endTime: Date
        var isDaytime: Bool
        var temperature: Double
        var temperatureUnit: String
        var probabilityOfPrecipitation: Chance?
        var windSpeed: String?
        var windDirection: String?
        var shortForecast: String

        /// The forecast in fewer letters, so the longest ones fit on one line.
        var summary: String {
            shortForecast.replacingOccurrences(of: "Thunderstorms", with: "Storms").replacingOccurrences(of: " And ", with: " & ")
        }
        var symbol: String {
            let text = shortForecast.lowercased()
            func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }
            if has("thunder") { return "cloud.bolt.rain" }
            if has("snow", "flurries", "blizzard") { return "cloud.snow" }
            if has("sleet", "ice", "freezing") { return "cloud.sleet" }
            if has("rain", "shower") { return "cloud.rain" }
            if has("drizzle") { return "cloud.drizzle" }
            if has("fog") { return "cloud.fog" }
            if has("smoke", "haze") { return "smoke" }
            if has("partly", "mostly sunny", "mostly clear") { return isDaytime ? "cloud.sun" : "cloud.moon" }
            if has("cloud", "overcast") { return "cloud" }
            if has("wind", "breezy") { return "wind" }
            return isDaytime ? "sun.max" : "moon.stars"
        }
    }
    static let maximumAge: TimeInterval = 6 * 3600

    var place: String?
    var hours: [Hour]
    var fetchedAt: Date

    /// The forecast for this hour, or nil once the forecast is too old to trust.
    func hour(at now: Date) -> Hour? {
        guard now.timeIntervalSince(fetchedAt) < Self.maximumAge else { return nil }
        return hours.first { $0.startTime <= now && now < $0.endTime }
    }

    /// The highest chance of rain or snow for the rest of today.
    func wetChance(at now: Date, calendar: Calendar = .current) -> (percent: Int, snow: Bool)? {
        let rest = hours.filter { $0.endTime > now && calendar.isDate($0.startTime, inSameDayAs: now) }
        guard let top = rest.max(by: { ($0.probabilityOfPrecipitation?.value ?? -1) < ($1.probabilityOfPrecipitation?.value ?? -1) }),
              let value = top.probabilityOfPrecipitation?.value else { return nil }
        return (Int(value.rounded()), top.symbol == "cloud.snow")
    }
}

/// Requests and replies for api.weather.gov, which covers the United States.
enum WeatherGov {
    struct Point: Decodable {
        struct Properties: Decodable {
            struct Location: Decodable {
                struct Properties: Decodable { var city: String? }
                var properties: Properties
            }
            var forecastHourly: URL
            var relativeLocation: Location?
        }
        var properties: Properties
    }
    private struct Forecast: Decodable {
        struct Properties: Decodable { var periods: [HomeWeather.Hour] }
        var properties: Properties
    }

    /// Two decimals is about a kilometer: enough for weather, too coarse to find a home.
    static func pointURL(latitude: Double, longitude: Double) -> URL? {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        func short(_ value: Double) -> String {
            let hundredths = Int((value * 100).rounded())
            // The service redirects trailing zeros, so 37.80 is written 37.8.
            var text = (hundredths < 0 ? "-" : "") + "\(abs(hundredths) / 100)." + String(format: "%02d", abs(hundredths) % 100)
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text
        }
        return URL(string: "https://api.weather.gov/points/\(short(latitude)),\(short(longitude))")
    }
    static func point(_ data: Data) throws -> Point {
        let point = try JSONDecoder().decode(Point.self, from: data)
        let url = point.properties.forecastHourly
        guard url.scheme == "https", url.host == "api.weather.gov" else { throw URLError(.badServerResponse) }
        return point
    }
    static func weather(_ data: Data, place: String?, fetchedAt: Date) throws -> HomeWeather {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let hours = try decoder.decode(Forecast.self, from: data).properties.periods
        guard !hours.isEmpty else { throw URLError(.cannotParseResponse) }
        return HomeWeather(place: place, hours: hours, fetchedAt: fetchedAt)
    }
}
