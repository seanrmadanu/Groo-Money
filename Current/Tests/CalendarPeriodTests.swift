import XCTest
@testable import TenderCore

final class CalendarPeriodTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    func testDayLabelsCountCalendarDaysAcrossDaylightSaving() {
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 23))!
        let labels = ["2 days ago", "Yesterday", "Today", "Tomorrow", "In 2 days"]
        for (offset, label) in zip(-2...2, labels) {
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            XCTAssertEqual(CalendarPeriod.day.label(for: day, relativeTo: today, calendar: calendar), label)
        }
    }

    func testMonthLabelsCompareWholeMonthsAcrossNewYear() {
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23))!
        let start = calendar.dateInterval(of: .month, for: today)!.start
        let labels = ["2 months ago", "Last month", "This month", "Next month", "In 2 months"]
        for (offset, label) in zip(-2...2, labels) {
            let month = calendar.date(byAdding: .month, value: offset, to: start)!
            XCTAssertEqual(CalendarPeriod.month.label(for: month, relativeTo: today, calendar: calendar), label)
        }
    }

    func testActivityWeekNavigationUsesNonoverlappingSevenDayRanges() {
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 13))!
        let current = CalendarPeriod.weekInterval(offset: 0, endingOn: today, calendar: calendar)
        let previous = CalendarPeriod.weekInterval(offset: -1, endingOn: today, calendar: calendar)
        XCTAssertEqual(previous.end, current.start)
        XCTAssertEqual(calendar.dateComponents([.day], from: current.start, to: current.end).day, 7)
        XCTAssertEqual(CalendarPeriod.week.label(offset: -2), "2 weeks ago")
    }
}
