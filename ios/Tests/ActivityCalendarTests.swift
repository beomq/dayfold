import Foundation
import XCTest
@testable import Dayfold

final class ActivityCalendarTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
    }

    func testDeferredActivityMovesAcrossMonthWithoutBecomingTwoPlans() {
        let routine = DayRoutine(title: "스터디", weekdays: [2], startDay: "2026-11-01")
        let carry = RoutineCheck(routineID: routine.id, day: "2026-11-30", journalID: nil,
                                 snapshot: routine, outcome: .deferred, deferredToDay: "2026-12-01")
        let state = RoutineState(routines: [routine], checks: [carry])
        let month = ActivityCalendarSummary(state: state, day: date(1), calendar: calendar)
        XCTAssertTrue(month.planned.contains(date(1)))
        XCTAssertTrue(month.planned.contains(date(7)))
        XCTAssertEqual(month.deferred, 0)

        let done = RoutineCheck(routineID: routine.id, day: "2026-12-01", journalID: nil, snapshot: routine)
        let finished = ActivityCalendarSummary(state: RoutineState(routines: [routine], checks: [carry, done]),
                                             day: date(1), calendar: calendar)
        XCTAssertEqual(finished.completed[date(1)], 1)
        XCTAssertFalse(finished.planned.contains(date(1)))
    }

    func testOnDemandActivityIsOfferedWithoutInventingPlansAndPreservesHistoryAfterArchive() {
        var activity = DayRoutine(title: "드라마", weekdays: [], startDay: "2026-12-01")
        activity.isOnDemand = true
        let check = RoutineCheck(routineID: activity.id, day: "2026-12-02", journalID: nil, snapshot: activity)
        activity.title = "영화"
        activity.archivedDay = "2026-12-04"
        let state = RoutineState(routines: [activity], checks: [check])
        let month = ActivityCalendarSummary(state: state, day: date(2), calendar: calendar)
        XCTAssertTrue(month.planned.isEmpty)
        XCTAssertEqual(month.completed, [date(2): 1])
        let logged = ActivityDayGroups(state: state, day: date(2), calendar: calendar)
        XCTAssertEqual(logged.optional.map(\.title), ["드라마"])
        XCTAssertEqual(logged.optional.first?.archivedDay, "2026-12-04")
        XCTAssertTrue(ActivityDayGroups(state: state, day: date(4), calendar: calendar).optional.isEmpty)
    }

    func testSkipAndDeferMarkersDoNotCountAsCompletionOrPlan() {
        let a = DayRoutine(title: "공부", weekdays: Set(1...7), startDay: "2026-12-01")
        let b = DayRoutine(title: "산책", weekdays: Set(1...7), startDay: "2026-12-01")
        let skip = RoutineCheck(routineID: a.id, day: "2026-12-02", journalID: nil,
                                snapshot: a, outcome: .skipped, reason: "야근")
        let carry = RoutineCheck(routineID: b.id, day: "2026-12-02", journalID: nil, snapshot: b,
                                 outcome: .deferred, deferredToDay: "2026-12-03")
        let state = RoutineState(routines: [a, b], checks: [skip, carry])
        let month = ActivityCalendarSummary(state: state, day: date(2), calendar: calendar)
        XCTAssertEqual(month.skipped, 1)
        XCTAssertEqual(month.deferred, 1)
        XCTAssertNil(month.completed[date(2)])
        XCTAssertFalse(month.planned.contains(date(2)))
        XCTAssertEqual(month.annotations[date(2)]?.accessibilityValue, "건너뜀 1건, 이월 1건")
    }

    func testNewOptionalActivityIsVisibleFromItsStartDayWithoutBecomingACommitment() {
        var future = DayRoutine(title: "그림", weekdays: [], startDay: "2026-12-24")
        future.isOnDemand = true
        let state = RoutineState(routines: [future])
        XCTAssertTrue(ActivityDayGroups(state: state, day: date(23), calendar: calendar).optional.isEmpty)
        let onStartDay = ActivityDayGroups(state: state, day: date(24), calendar: calendar)
        XCTAssertEqual(onStartDay.optional.map(\.id), [future.id])
        XCTAssertTrue(onStartDay.scheduled.isEmpty)
        XCTAssertTrue(ActivityCalendarSummary(state: state, day: date(24), calendar: calendar).planned.isEmpty)
    }

    func testVisibleWeekIncludesLastMonthAndExcludesNextWeek() {
        let routine = DayRoutine(title: "연습", weekdays: [2], startDay: "2026-11-01")
        let carry = RoutineCheck(routineID: routine.id, day: "2026-11-30", journalID: nil,
                                 snapshot: routine, outcome: .deferred, deferredToDay: "2026-12-01")
        let done = RoutineCheck(routineID: routine.id, day: "2026-12-01", journalID: nil, snapshot: routine)
        let state = RoutineState(routines: [routine], checks: [carry, done])
        let week = ActivityCalendarSummary(state: state, day: date(1), calendar: calendar, period: .weekOfYear)
        let monday = calendar.date(byAdding: .day, value: -1, to: date(1))!
        XCTAssertEqual(week.annotations[monday]?.deferred, 1)
        XCTAssertEqual(week.completed, [date(1): 1])
        XCTAssertTrue(week.planned.isEmpty)
        let month = ActivityCalendarSummary(state: state, day: date(1), calendar: calendar)
        XCTAssertNil(month.annotations[monday])
        XCTAssertTrue(month.planned.contains(date(7)))
    }
}
