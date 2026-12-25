import Foundation
import XCTest
@testable import Dayfold

final class DayPlanningTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        return cal
    }

    private func time(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    private func event(_ start: Date, _ end: Date, _ category: EventCategory = .work,
                       allDay: Bool = false, external: Bool = false) -> DayEvent {
        DayEvent(id: UUID().uuidString, title: "일정", category: category, start: start, end: end,
                 allDay: allDay, location: "", notes: "", external: external)
    }

    func testCategoryTotalsClipToDayAndCountOverlapsOnlyOnceWithinCategory() {
        let events = [
            event(time(1, 23), time(2, 1)), event(time(2, 0, 30), time(2, 2)),
            event(time(2, 23, 45), time(3, 1)), event(time(2, 0, 15), time(2, 0, 45), .exercise),
            event(time(2), time(3), .personal, allDay: true), event(time(1, 12), time(1, 13))
        ]
        XCTAssertEqual(DayPlanning.plannedSeconds(on: time(2), events: events, calendar: calendar),
                       [.work: 135 * 60, .exercise: 30 * 60])
    }

    func testFirstFreeSlotIncludesExternalEventsAndSkipsSmallGaps() {
        let events = [
            event(time(2, 9, 35), time(2, 9, 50), .personal, external: true),
            event(time(2, 9, 15), time(2, 9, 30)), event(time(2, 10, 15), time(2, 11), .exercise)
        ]
        let slot = DayPlanning.nextBlock(on: time(2), after: time(1, 13), events: events, calendar: calendar)
        XCTAssertEqual(slot, DateInterval(start: time(2, 9, 50), end: time(2, 10, 15)))
    }

    func testRoutineStartReservesOnlyItsMinuteAndAccountsForNearbyEvents() {
        let start = time(2, 9, 15)
        let first = DayPlanning.nextBlock(on: time(2), after: time(1), events: [],
                                         routineStarts: [start], calendar: calendar)
        XCTAssertEqual(first, DateInterval(start: time(2, 9, 16), end: time(2, 9, 41)))

        let busy = event(time(2, 9, 35), time(2, 9, 55))
        let next = DayPlanning.nextBlock(on: time(2), after: time(1), events: [busy],
                                        routineStarts: [time(2, 9, 55), start], calendar: calendar)
        XCTAssertEqual(next, DateInterval(start: time(2, 9, 56), end: time(2, 10, 21)))
    }

    func testDeferredRoutineReleasesItsOriginalMinuteAndReservesTheNewDay() {
        let routine = DayRoutine(title: "공부", weekdays: [calendar.component(.weekday, from: time(2))],
                                 startDay: "2026-12-01", timeMinutes: 9 * 60 + 10)
        let deferred = RoutineCheck(routineID: routine.id, day: "2026-12-02", journalID: nil, snapshot: routine,
                                    outcome: .deferred, reason: "야근", deferredToDay: "2026-12-03")
        let state = RoutineState(routines: [routine], checks: [deferred])
        let slots = AgendaSlot.grouped(on: [time(2), time(3)], routines: state, passes: [], calendar: calendar)
        XCTAssertEqual(slots[time(2)]?.map(\.start), [time(2, 9, 10)])
        XCTAssertEqual(slots[time(2)]?.compactMap(\.reservedStart), [])
        XCTAssertEqual(slots[time(3)]?.compactMap(\.reservedStart), [time(3, 9, 10)])
    }

    func testCalendarReflectsMovedLessonAndReleasesCancelledOrMissedStarts() {
        let days = [time(2), time(3)]
        let attended = LessonSession(date: time(2, 15), status: .attended)
        let missed = LessonSession(date: time(2, 9, 15), status: .chargedAbsence)
        let cancelled = LessonSession(date: time(2, 9, 20), status: .cancelled)
        let reservation = LessonSession(date: time(2, 9, 10))
        let purchase = LessonPurchase(id: UUID(), date: time(1), count: 30)
        var pass = LessonPass(id: UUID(), title: "PT", purchases: [purchase],
                              sessions: [attended, missed, cancelled, reservation], initialUsed: 0)
        let before = AgendaSlot.grouped(on: days, routines: RoutineState(), passes: [pass], calendar: calendar)
        XCTAssertEqual(before[time(2)]?.compactMap(\.reservedStart).sorted(), [reservation.date, attended.date])

        pass.sessions[3].date = time(3, 10)
        let after = AgendaSlot.grouped(on: days, routines: RoutineState(), passes: [pass], calendar: calendar)
        XCTAssertEqual(after[time(2)]?.map(\.start).sorted(), [missed.date, attended.date])
        XCTAssertEqual(after[time(3)]?.map(\.start), [time(3, 10)])
        XCTAssertEqual(before[time(2)]?.first { $0.start == reservation.date }?.id, after[time(3)]?.first?.id)
        let starts = after[time(2)]?.compactMap(\.reservedStart) ?? []
        XCTAssertEqual(DayPlanning.nextBlock(on: time(2), after: time(1), events: [],
                                             routineStarts: starts, calendar: calendar)?.start, time(2, 9))
    }

    func testRoutineAtBlockEndAllowsFullBlockAndRoutineAtBlockStartExcludesIt() {
        let exact = DayPlanning.nextBlock(on: time(2), after: time(1), events: [],
                                          routineStarts: [time(2, 9, 25)], calendar: calendar)
        XCTAssertEqual(exact, DateInterval(start: time(2, 9), end: time(2, 9, 25)))

        let closing = DayPlanning.nextBlock(on: time(2), after: time(2, 20, 35), events: [],
                                            routineStarts: [time(2, 20, 35)], calendar: calendar)
        XCTAssertNil(closing)
    }

    func testTodayStartsAtNextWholeMinuteAndRespectsClosingTime() {
        let events = [event(time(2, 9), time(2, 9, 2, 13))]
        func slot(_ now: Date) -> DateInterval? {
            DayPlanning.nextBlock(on: time(2), after: now, events: events, calendar: calendar)
        }
        XCTAssertEqual(slot(time(1))?.start, time(2, 9, 3))
        XCTAssertEqual(slot(time(2, 13, 4, 16))?.start, time(2, 13, 5))
        XCTAssertEqual(slot(time(2, 20, 35))?.end, time(2, 21))
        XCTAssertNil(slot(time(2, 20, 35, 1)))
        XCTAssertNil(slot(time(3)))
    }

    func testRecommendationRequestsNoTicksBeforeItsFirstAvailableStart() throws {
        let day = time(2)
        let busy = event(time(2, 9), time(2, 18))
        let availability = DayPlanning.Availability(on: day, events: [busy], calendar: calendar)
        let deadline = try XCTUnwrap(availability.nextChange(after: time(1, 12)))
        XCTAssertGreaterThan(deadline, time(2, 18))
        XCTAssertLessThan(deadline, time(2, 18, 0, 1))
        for instant in [time(1, 23, 59), day, time(2, 12), time(2, 17, 59), time(2, 18)] {
            XCTAssertEqual(availability.nextBlock(after: instant)?.start, time(2, 18))
            XCTAssertEqual(availability.nextChange(after: instant), deadline)
        }
        XCTAssertEqual(availability.nextBlock(after: deadline)?.start, time(2, 18, 1))
    }

    func testFinalBlockExpiresAndNoFurtherUpdatesAreScheduled() throws {
        let availability = DayPlanning.Availability(on: time(2), events: [], calendar: calendar)
        let last = time(2, 20, 35)
        XCTAssertEqual(availability.nextBlock(after: last)?.start, last)
        let expiry = try XCTUnwrap(availability.nextChange(after: last))
        XCTAssertNil(availability.nextBlock(after: expiry))
        XCTAssertNil(availability.nextChange(after: expiry))
        XCTAssertNil(availability.nextChange(after: time(3)))

        let full = DayPlanning.Availability(on: time(2), events: [event(time(2), time(3))], calendar: calendar)
        XCTAssertNil(full.nextChange(after: time(1)))
    }

    func testFreeCalendarEventsRemainInCategoryTotalsButPermitNewBlock() {
        var freeMeeting = event(time(2, 9), time(2, 13), .personal, external: true)
        var freeAllDay = event(time(2), time(3), .personal, allDay: true, external: true)
        freeMeeting.isFree = true
        freeAllDay.isFree = true
        let busy = event(time(2, 9, 20), time(2, 10), .personal, external: true)
        let events = [freeMeeting, freeAllDay, busy]
        XCTAssertEqual(DayPlanning.plannedSeconds(on: time(2), events: events, calendar: calendar)[.personal],
                       4 * 3600)
        XCTAssertEqual(DayPlanning.nextBlock(on: time(2), after: time(1), events: events, calendar: calendar),
                       DateInterval(start: time(2, 10), end: time(2, 10, 25)))
    }

    func testAllDayAndOvernightEventsBlockAvailability() {
        let day = time(2)
        XCTAssertNil(DayPlanning.nextBlock(on: day, after: time(1),
                                           events: [event(time(1), time(3), allDay: true)], calendar: calendar))
        let slot = DayPlanning.nextBlock(on: day, after: time(1), events: [
            event(time(1, 23), time(2, 15)), event(time(2, 15, 25), time(3, 9))
        ], calendar: calendar)
        XCTAssertEqual(slot?.start, time(2, 15))
    }
}
