import XCTest
@testable import Dayfold

final class ExpenseCalendarTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func date(_ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    func testCalendarWonKeepsTheAmountInItsActualKoreanUnit() {
        let cases: [(Int, String)] = [
            (0, "0"), (6_000, "6,000"), (9_999, "9,999"), (10_000, "1만"),
            (12_999, "1.2만"), (99_999_999, "9999만"), (100_000_000, "1억"),
            (2_000_000_000, "20억"), (2_019_999_999, "20.1억"),
            (1_000_000_000_000, "1조"), (Int.max, "922경")
        ]
        for (amount, expected) in cases {
            XCTAssertEqual(compactCalendarWon(Decimal(amount)), expected, "원금 \(amount)")
        }
    }

    func testDailyAndMonthlyTotalsStayExactPastIntMax() {
        let day = date(12, 5)
        let entries = (0..<2).map { _ in
            JournalEntry(day: day, kind: .expense, amount: Int.max, timeZone: calendar.timeZone)
        }
        let month = ExpenseCalendarMonth(entries: entries, day: day, calendar: calendar)
        let total = month.totals.personal
        XCTAssertEqual(month.personalByDay[day], total)
        XCTAssertEqual(won(total), "18,446,744,073,709,551,614원")
        XCTAssertEqual(compactCalendarWon(total), "1844경")
        XCTAssertEqual(won(2_000_000_000), "2,000,000,000원")
    }

    func testCombinesLegacyAndSharedPaymentsAndPreservesTheOriginalRecord() {
        let day = date(12, 1)
        let legacy = JournalEntry(day: day, kind: .expense, subject: "교통", amount: 2_000,
                                  createdAt: date(12, 1, hour: 7), timeZone: calendar.timeZone)
        let dinner = JournalEntry(day: day, kind: .expense, subject: "저녁", amount: 40_000,
                                  eventID: "date", eventTitle: "저녁 약속", timeZone: calendar.timeZone,
                                  payment: PaymentRecord(paidAt: date(12, 1, hour: 18),
                                                         personalShare: 15_000, reimbursed: 5_000))
        let earlier = JournalEntry(day: date(11, 30), kind: .expense, amount: 8_000,
                                   timeZone: calendar.timeZone)
        let memo = JournalEntry(day: day, kind: .memo, note: "메모", timeZone: calendar.timeZone)
        let month = ExpenseCalendarMonth(entries: [legacy, earlier, memo, dinner], day: day, calendar: calendar)

        XCTAssertEqual(month.entriesByDay[day], [dinner, legacy])
        XCTAssertEqual(month.entriesByDay.count, 1)
        XCTAssertEqual(month.personalByDay[day], 17_000)
        XCTAssertEqual(month.totals.personal, 17_000)
        XCTAssertEqual(month.totals.paid, 42_000)
        XCTAssertEqual(month.totals.outstanding, 20_000)
    }

    func testRetainsPaidForOthersAtZeroAndKeepsStoredDayAcrossTimeZones() {
        let day = date(12, 1)
        let abroad = TimeZone(identifier: "America/Los_Angeles")!
        let paidAt = date(12, 1, hour: 1)
        let november = JournalEntry(day: paidAt, kind: .expense, amount: 14_000, timeZone: abroad,
                                    payment: PaymentRecord(paidAt: paidAt))
        let advance = JournalEntry(day: day, kind: .expense, amount: 30_000, timeZone: calendar.timeZone,
                                   payment: PaymentRecord(paidAt: paidAt, personalShare: 0, reimbursed: 30_000))
        let month = ExpenseCalendarMonth(entries: [november, advance], day: day, calendar: calendar)
        let previous = ExpenseCalendarMonth(entries: [november], day: date(11, 30), calendar: calendar)

        XCTAssertEqual(month.entriesByDay[day], [advance])
        XCTAssertEqual(month.personalByDay[day], 0)
        XCTAssertEqual(month.totals.paid, 30_000)
        XCTAssertEqual(month.totals.outstanding, 0)
        XCTAssertEqual(previous.entriesByDay[date(11, 30)], [november])
    }
}
