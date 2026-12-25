import UserNotifications
import XCTest
@testable import Dayfold

final class RoutineNotificationTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func routine(start: String = "2026-12-01", minute: Int? = 540) -> DayRoutine {
        DayRoutine(title: "책 읽기", weekdays: [2, 5], startDay: start, timeMinutes: 1140, reminderMinutes: minute)
    }

    func testWeeklySlotsFollowLocalTimeAndIgnoreRoutineTime() throws {
        let item = routine()
        let plan = RoutineReminderPlan(state: RoutineState(routines: [item, routine(minute: nil)]),
                                      now: date(3, 7), calendar: calendar, capacity: 64)
        XCTAssertEqual(plan.slots.map(\.next), [date(3, 9), date(7, 9)])
        for slot in plan.slots {
            let trigger = try XCTUnwrap(slot.request.trigger as? UNCalendarNotificationTrigger)
            XCTAssertTrue(trigger.repeats)
            XCTAssertEqual(trigger.dateComponents.hour, 9)
            XCTAssertNil(trigger.dateComponents.timeZone)
            XCTAssertTrue(slot.matches(slot.request))
        }
    }

    func testDistantStartAndTodaysCompletedSlotNeverRingEarly() {
        var item = routine(start: "2026-12-17")
        item.weekdays = [5]
        let future = RoutineReminderPlan(state: RoutineState(routines: [item]), now: date(3, 7),
                                        calendar: calendar, capacity: 3)
        XCTAssertEqual(future.slots.map(\.next), [date(17, 9), date(24, 9), date(31, 9)])
        XCTAssertTrue(future.slots.allSatisfy { $0.day != nil })
        item.startDay = "2026-12-01"
        let state = RoutineState(routines: [item], checks: [RoutineCheck(routineID: item.id, day: "2026-12-03", journalID: nil)])
        let completed = RoutineReminderPlan(state: state, now: date(3, 8), calendar: calendar, capacity: 2)
        XCTAssertEqual(completed.slots.map(\.next), [date(10, 9), date(17, 9)])
        let reopened = RoutineReminderPlan(state: state, now: date(4), calendar: calendar, capacity: 2)
        XCTAssertEqual(reopened.slots.count, 1)
        XCTAssertNil(reopened.slots.first?.day)
    }

    func testArchiveIsExclusiveAndNoDuplicateRequestsFitUnderQuota() {
        var temporary = routine()
        temporary.archivedDay = "2026-12-07"
        var weekly = routine()
        weekly.weekdays = [6]
        var archived = routine()
        archived.archivedDay = "2026-12-03"
        let state = RoutineState(routines: [temporary, archived, weekly])
        let plan = RoutineReminderPlan(state: state, now: date(3, 7), calendar: calendar, capacity: 3)
        XCTAssertEqual(plan.slots.map(\.next), [date(3, 9), date(4, 9)])
        XCTAssertEqual(Set(plan.slots.map(\.identifier)).count, plan.slots.count)
        let full = RoutineReminderPlan(state: state, now: date(3, 7), calendar: calendar, capacity: 1)
        XCTAssertEqual(full.unscheduled, 1)
        XCTAssertEqual(full.slots.map(\.next), [date(3, 9)])
    }

    func testDeferredOffWeekdayReminderFollowsChangesToTheDestination() throws {
        let item = routine()
        let original = RoutineCheck(routineID: item.id, day: "2026-12-03", journalID: nil,
                                    outcome: .deferred, deferredToDay: "2026-12-05")
        var state = RoutineState(routines: [item], checks: [original])
        let sameDay = RoutineReminderPlan(state: state, now: date(3, 8), calendar: calendar, capacity: 2)
        XCTAssertEqual(sameDay.slots.map(\.next), [date(5, 9), date(7, 9)])
        XCTAssertEqual(sameDay.slots.first?.day, "2026-12-05")
        let trigger = try XCTUnwrap(sameDay.slots.first?.request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.day, 5)
        XCTAssertEqual(trigger.dateComponents.hour, 9)
        let reopened = RoutineReminderPlan(state: state, now: date(4), calendar: calendar, capacity: 1)
        XCTAssertEqual(reopened.slots.map(\.next), [date(5, 9)])
        state.checks.append(RoutineCheck(routineID: item.id, day: "2026-12-05", journalID: nil,
                                         outcome: .deferred, deferredToDay: "2026-12-07"))
        let movedAgain = RoutineReminderPlan(state: state, now: date(5, 8), calendar: calendar, capacity: 8)
        // Monday is already covered by the ordinary weekly request.
        XCTAssertEqual(movedAgain.slots.map(\.next), [date(7, 9), date(10, 9)])
        XCTAssertTrue(movedAgain.slots.allSatisfy { $0.day == nil })
    }

    func testSkippedAndCompletedDeferredDatesDoNotSendUpcomingReminders() {
        let item = routine()
        let source = RoutineCheck(routineID: item.id, day: "2026-12-03", journalID: nil,
                                  outcome: .deferred, deferredToDay: "2026-12-05")
        for outcome: RoutineOutcome in [.skipped, .completed] {
            let target = RoutineCheck(routineID: item.id, day: "2026-12-05", journalID: nil, outcome: outcome)
            let state = RoutineState(routines: [item], checks: [source, target])
            let plan = RoutineReminderPlan(state: state, now: date(5, 8), calendar: calendar, capacity: 3)
            XCTAssertEqual(plan.slots.map(\.next), [date(7, 9), date(10, 9)])
        }
    }

    func testDSTGapSkipsMissingMinuteWhileRepeatedHourUsesFirstOccurrence() throws {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var item = routine(start: "2026-01-01", minute: 150)
        item.weekdays = [1]
        let start = try XCTUnwrap(pacific.date(from: DateComponents(year: 2026, month: 3, day: 7)))
        let gap = RoutineReminderPlan(state: RoutineState(routines: [item]), now: start, calendar: pacific, capacity: 1)
        let next = try XCTUnwrap(gap.slots.first?.next)
        XCTAssertEqual(DayRoutine.dayKey(next, calendar: pacific), "2026-03-15")
        item.reminderMinutes = 90
        let autumn = try XCTUnwrap(pacific.date(from: DateComponents(year: 2026, month: 10, day: 31)))
        let overlap = RoutineReminderPlan(state: RoutineState(routines: [item]), now: autumn, calendar: pacific, capacity: 1)
        XCTAssertEqual(overlap.slots.first?.next, ISO8601DateFormatter().date(from: "2026-11-01T08:30:00Z"))
    }
}
