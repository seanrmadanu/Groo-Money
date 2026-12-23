import XCTest
@testable import TenderCore

final class HomeCardsTests: XCTestCase {
    private let calendar = MonthlyBudgetPlan.calendar
    private func date(_ day: Int, _ hour: Int = 10, month: Int = 6) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }
    private func bill(_ ledger: Ledger, _ name: String, _ amount: Int64, _ due: Date) -> RecurringBill {
        RecurringBill(name: name, amount: amount, categoryID: ledger.categories[0].id, nextDue: due)
    }

    func testGreetingFollowsTheClock() {
        let expected: [Int: DayPart] = [4: .night, 5: .morning, 11: .morning, 12: .afternoon, 16: .afternoon, 17: .evening, 20: .evening, 21: .night, 0: .night]
        for (hour, part) in expected { XCTAssertEqual(DayPart(at: date(1, hour), calendar: calendar), part, "\(hour)") }
    }

    func testNextBillPicksTheSoonestAndDropsOldOverdueOnes() {
        var ledger = Ledger.empty()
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
