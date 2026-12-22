import XCTest
@testable import TenderCore

final class HomeCardsTests: XCTestCase {
    private let calendar = MonthlyBudgetPlan.calendar
    private func date(_ day: Int, _ hour: Int = 10, month: Int = 6) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }
    /// $300 budget and $1,000 in one account.
    private func ledger(budget: Int64 = 30_000, cash: Int64 = 100_000) -> Ledger {
        var ledger = Ledger.empty()
        ledger.monthlyAllocation = budget
        ledger.accounts = [Account(name: "Checking", available: cash)]
        return ledger
    }
    private func expense(_ ledger: Ledger, _ amount: Int64, _ date: Date) -> Expense {
        Expense(merchant: "Shop", amount: amount, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id, date: date)
    }
    private func bill(_ ledger: Ledger, _ name: String, _ amount: Int64, _ due: Date) -> RecurringBill {
        RecurringBill(name: name, amount: amount, categoryID: ledger.categories[0].id, nextDue: due)
    }

    func testGreetingFollowsTheClock() {
        let expected: [Int: DayPart] = [4: .night, 5: .morning, 11: .morning, 12: .afternoon, 16: .afternoon, 17: .evening, 20: .evening, 21: .night, 0: .night]
        for (hour, part) in expected { XCTAssertEqual(DayPart(at: date(1, hour), calendar: calendar), part, "\(hour)") }
    }

    func testDailyShareTakesOutBillsDueThisMonthOnly() {
        var ledger = ledger()
        ledger.recurring = [bill(ledger, "In June", 6_000, date(28)), bill(ledger, "In July", 5_000, date(2, month: 7))]
        // June 21 to 30 is ten days, and $240 is left after the June bill.
        XCTAssertEqual(ledger.dailySpending(at: date(21)), DailySpending(today: 2_400, monthLeft: 24_000, days: 10))
    }

    func testTodaysPurchaseComesOffToday() {
        var ledger = ledger()
        ledger.expenses = [expense(ledger, 10_000, date(3)), expense(ledger, 500, date(21, 9))]
        XCTAssertEqual(ledger.dailySpending(at: date(21)), DailySpending(today: 1_500, monthLeft: 19_500, days: 10))
        ledger.expenses.append(expense(ledger, 2_500, date(21, 9)))
        XCTAssertEqual(ledger.dailySpending(at: date(21))?.today, -1_000)
    }

    func testCashLimitsTheShareAndFixedExpensesAreSetAside() {
        var ledger = ledger(cash: 15_000)
        ledger.fixedExpenses = [FixedExpense(name: "Rent", amount: 5_000)]
        XCTAssertEqual(ledger.dailySpending(at: date(21)), DailySpending(today: 1_000, monthLeft: 10_000, days: 10))
    }

    func testNothingLeftAndNoBudget() {
        var ledger = ledger()
        ledger.expenses = [expense(ledger, 40_000, date(3))]
        XCTAssertEqual(ledger.dailySpending(at: date(30)), DailySpending(today: 0, monthLeft: -10_000, days: 1))
        XCTAssertNil(self.ledger(budget: 0).dailySpending(at: date(21)))
    }

    func testReserveKeepsItsThirtyDayDefault() {
        var ledger = ledger()
        ledger.recurring = [bill(ledger, "Weeks away", 700, date(15, month: 7))]
        XCTAssertEqual(ledger.upcomingReserve(at: date(21), calendar: calendar), 700)
        XCTAssertEqual(ledger.upcomingReserve(at: date(21), calendar: calendar, until: date(1, 0, month: 7)), 0)
    }

    func testNextBillPicksTheSoonestAndDropsOldOverdueOnes() {
        var ledger = ledger()
        var trial = bill(ledger, "Trial", 0, date(29)); trial.trialEndsAt = date(22, 1); trial.renewalAmountUnknown = true
        var cancelled = bill(ledger, "Cancelled", 100, date(21)); cancelled.cancelledAt = date(2)
        ledger.recurring = [bill(ledger, "Netflix", 1_549, date(23, 1)), trial, cancelled, bill(ledger, "Forgotten", 100, date(2))]
        let next = ledger.nextBill(at: date(21, 23), calendar: calendar)
        XCTAssertEqual(next?.headline, "Trial tomorrow")
        XCTAssertEqual(next?.detail, "Trial ends, check the price")
        ledger.recurring.remove(at: 1)
        XCTAssertEqual(ledger.nextBill(at: date(21, 23), calendar: calendar)?.headline, "Netflix in 2 days")
        XCTAssertEqual(ledger.nextBill(at: date(24), calendar: calendar)?.headline, "Netflix was due yesterday")
        XCTAssertNil(ledger.nextBill(at: date(31, month: 7), calendar: calendar))
    }

    func testCoordinatesAreRoundedBeforeTheyAreSent() {
        XCTAssertEqual(WeatherGov.pointURL(latitude: 37.80412, longitude: -122.27108)?.absoluteString, "https://api.weather.gov/points/37.8,-122.27")
        XCTAssertEqual(WeatherGov.pointURL(latitude: -0.0612, longitude: 100.001)?.absoluteString, "https://api.weather.gov/points/-0.06,100")
        XCTAssertNil(WeatherGov.pointURL(latitude: .nan, longitude: 0))
    }

    func testForecastReadsTheCurrentHourAndExpires() throws {
        let json = #"{"properties":{"periods":[{"startTime":"2026-06-21T10:00:00-07:00","endTime":"2026-06-21T11:00:00-07:00","isDaytime":true,"temperature":62,"temperatureUnit":"F","probabilityOfPrecipitation":{"unitCode":"wmoUnit:percent","value":10},"windSpeed":"8 mph","windDirection":"W","shortForecast":"Partly Sunny"},{"startTime":"2026-06-21T11:00:00-07:00","endTime":"2026-06-21T12:00:00-07:00","isDaytime":true,"temperature":64,"temperatureUnit":"F","probabilityOfPrecipitation":{"unitCode":"wmoUnit:percent","value":40},"windSpeed":"5 to 10 mph","windDirection":"W","shortForecast":"Chance Rain Showers"}]}}"#
        let start = ISO8601DateFormatter().date(from: "2026-06-21T10:00:00-07:00")!
        var pacific = Calendar(identifier: .gregorian); pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let weather = try WeatherGov.weather(Data(json.utf8), place: "Oakland", fetchedAt: start)
        XCTAssertEqual(weather.hour(at: start)?.symbol, "cloud.sun")
        XCTAssertEqual(weather.hour(at: start.addingTimeInterval(3600))?.temperature, 64)
        XCTAssertNil(weather.hour(at: start.addingTimeInterval(7200)))
        XCTAssertEqual(weather.wetChance(at: start, calendar: pacific)?.percent, 40)
        var storm = try XCTUnwrap(weather.hours.first); storm.shortForecast = "Slight Chance Showers And Thunderstorms"
        XCTAssertEqual(storm.summary, "Slight Chance Showers & Storms")
        var old = weather; old.fetchedAt = start.addingTimeInterval(-HomeWeather.maximumAge)
        XCTAssertNil(old.hour(at: start))
    }

    func testForecastAddressMustStayOnTheWeatherService() {
        let reply = #"{"properties":{"forecastHourly":"https://example.com/x","relativeLocation":{"properties":{"city":"Oakland"}}}}"#
        XCTAssertThrowsError(try WeatherGov.point(Data(reply.utf8)))
    }
}
