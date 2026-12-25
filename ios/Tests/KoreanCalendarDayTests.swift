import Foundation
import XCTest
@testable import Dayfold

final class KoreanCalendarDayTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = agendaCalendar
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testSundayStartsTheWeekAcrossNewYear() {
        let expected = (27...31).map { date(2026, 12, $0) } + [date(2027, 1, 1), date(2027, 1, 2)]
        for day in expected {
            XCTAssertEqual(agendaWeek(containing: day, calendar: calendar), expected)
        }
        XCTAssertEqual(agendaWeek(containing: date(2027, 1, 3), calendar: calendar).first, date(2027, 1, 3))
    }

    func testWeekendAndWeekdayHolidayColorsHaveDistinctRoles() {
        func kind(_ day: Int) -> KoreanCalendarDay.Kind {
            KoreanCalendarDay(date(2026, 12, day), calendar: calendar).kind
        }
        XCTAssertEqual(kind(24), .ordinary)
        XCTAssertEqual(kind(25), .holiday)
        XCTAssertEqual(kind(26), .saturday)
        XCTAssertEqual(kind(27), .sunday)
        let saturdayHoliday = KoreanCalendarDay(date(2026, 6, 6), calendar: calendar)
        XCTAssertEqual(saturdayHoliday.kind, .holiday)
        XCTAssertNotNil(saturdayHoliday.holidayName)
    }

    func testSubstituteLunarAndNewlyDesignatedHolidaysAreBundled() {
        for date in [date(2026, 2, 17), date(2026, 3, 2), date(2026, 5, 1), date(2026, 7, 17),
                     date(2027, 5, 3), date(2027, 7, 19)] {
            XCTAssertEqual(KoreanCalendarDay(date, calendar: calendar).kind, .holiday, "\(date)")
        }
    }

    func testHolidayUsesTheCivilDateDisplayedByTheAgenda() {
        let seoulMidnight = date(2026, 12, 25)
        var utc = calendar
        utc.timeZone = .gmt
        XCTAssertEqual(KoreanCalendarDay(seoulMidnight, calendar: calendar).kind, .holiday)
        XCTAssertEqual(KoreanCalendarDay(seoulMidnight, calendar: utc).kind, .ordinary)
    }
}
