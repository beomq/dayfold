import Foundation
import XCTest
@testable import Dayfold

final class QuickRecordTests: XCTestCase {
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return result
    }

    private func time(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func workout(_ id: String, from start: Date, to end: Date) -> DayEvent {
        DayEvent(id: id, title: "산책", category: .exercise, start: start, end: end, allDay: false,
                 location: "공원", notes: "지난 메모", workout: WorkoutRecord(goalMinutes: 30),
                 checkIn: .partial, checkInReminder: true)
    }

    func testNewActivityCountsBackFromCaptureAcrossMidnightAndKeepsOneIdentifier() throws {
        let now = time(7, 0, 5)
        var draft = QuickRecordDraft(now: now, category: .exercise, calendar: calendar)
        XCTAssertNil(draft.event)
        draft.title = "  산책  "
        XCTAssertEqual(try XCTUnwrap(draft.event).start, time(7, 0, 4))
        draft.minutesText = "15"
        let event = try XCTUnwrap(draft.event)
        XCTAssertEqual(event.start, time(6, 23, 50))
        XCTAssertEqual(event.end, now)
        XCTAssertEqual(event.title, "산책")
        XCTAssertEqual(event.workout?.actualMinutes, 15)
        XCTAssertNil(event.workout?.goalMinutes)
        draft.category = .project
        draft.note = "  첫 화면 수정  "
        XCTAssertEqual(draft.event?.id, event.id)
        XCTAssertNil(draft.event?.workout)
        XCTAssertEqual(draft.event?.notes, "첫 화면 수정")
    }

    func testDurationAndFutureEndCannotProduceARecord() {
        let now = time(2, 9)
        var draft = QuickRecordDraft(now: now, category: .work, calendar: calendar)
        draft.title = "회의"
        for invalid in ["", "0", "-1", "1.5", "10081", String(repeating: "9", count: 40)] {
            draft.minutesText = invalid
            XCTAssertNil(draft.event, invalid)
        }
        draft.minutesText = String(WorkoutRecord.minuteRange.upperBound)
        XCTAssertNotNil(draft.event)
        draft.endedAt = now.addingTimeInterval(60)
        XCTAssertNil(draft.event)
    }

    func testManualExerciseTypeWorksWithoutTypingAndPreservesCustomTitle() throws {
        var draft = QuickRecordDraft(now: time(7, 18), category: .exercise, calendar: calendar)
        draft.manualActivityName = "근력 운동"
        draft.minutesText = "42"
        let fromType = try XCTUnwrap(draft.event)
        XCTAssertEqual(fromType.title, "근력 운동")
        XCTAssertEqual(fromType.workout?.activityName, "근력 운동")
        XCTAssertEqual(fromType.workout?.actualMinutes, 42)
        XCTAssertNil(fromType.workout?.healthMetrics)
        draft.title = "하체 데이"
        let named = try XCTUnwrap(draft.event)
        XCTAssertEqual(named.title, "하체 데이")
        XCTAssertEqual(named.workout?.activityName, "근력 운동")
    }

    func testWorkoutCandidatesUseTheLocalDayAndIgnoreReadOnlyOrMeasuredWorkouts() {
        let now = time(2, 0, 5)
        let overnight = workout("overnight", from: time(1, 23, 55), to: time(2, 0, 10))
        let atBoundary = workout("ends-at-midnight", from: time(1, 23, 30), to: time(2, 0))
        let evening = workout("evening", from: time(2, 19), to: time(2, 20))
        let tomorrow = workout("tomorrow", from: time(3, 0), to: time(3, 1))
        var external = evening
        external.external = true
        var manual = evening
        manual.workout?.actualMinutes = 30
        var health = manual
        health.workout?.healthWorkoutID = UUID().uuidString
        var project = evening
        project.category = .project
        let candidates = QuickRecordDraft.eligibleWorkouts(
            in: [external, tomorrow, evening, manual, atBoundary, project, health, overnight],
            endingAt: now, calendar: calendar
        )
        XCTAssertEqual(candidates.map(\.id), [overnight.id, evening.id])
    }

    func testSessionEndingAtMidnightLinksToThePreviousDayUntilTheEndMovesPastMidnight() {
        let midnight = time(2, 0)
        let fivePast = time(2, 0, 5)
        let previous = workout("previous", from: time(1, 23, 30), to: midnight)
        let next = workout("next", from: midnight, to: fivePast)
        let workouts = [previous, next]
        var draft = QuickRecordDraft(now: fivePast, category: .exercise, calendar: calendar)
        draft.endedAt = midnight
        XCTAssertEqual(QuickRecordDraft.dayForRecord(endingAt: midnight, calendar: calendar), midnight.addingTimeInterval(-1))
        XCTAssertEqual(QuickRecordDraft.eligibleWorkouts(in: workouts, endingAt: draft.endedAt, calendar: calendar), [previous])
        draft.selectedWorkout = previous
        XCTAssertEqual(draft.event?.id, previous.id)

        draft.endedAt = fivePast
        XCTAssertEqual(QuickRecordDraft.dayForRecord(endingAt: fivePast, calendar: calendar), fivePast)
        XCTAssertNil(draft.selectedWorkout)
        XCTAssertEqual(QuickRecordDraft.eligibleWorkouts(in: workouts, endingAt: draft.endedAt, calendar: calendar), [next])
        draft.selectedWorkout = next
        XCTAssertEqual(draft.event?.id, next.id)
    }

    func testConnectingToPlanOnlyAddsActualTimeAndOptionalNote() throws {
        var planned = workout("walk", from: time(2, 7), to: time(2, 7, 30))
        planned.workout?.manualActivityName = "걷기"
        var draft = QuickRecordDraft(now: time(2, 18), category: .exercise, calendar: calendar)
        draft.selectedWorkout = planned
        draft.minutesText = "10"
        var expected = planned
        expected.workout?.actualMinutes = 10
        XCTAssertEqual(draft.event, expected)
        draft.note = "  10분만 걸었음  "
        expected.notes += "\n10분만 걸었음"
        XCTAssertEqual(draft.event, expected)
        XCTAssertEqual(draft.selectedWorkout, planned)

        draft.endedAt = time(1, 18)
        XCTAssertNil(draft.selectedWorkout)
        XCTAssertNil(draft.event)
        draft.endedAt = time(2, 18)
        draft.selectedWorkout = planned
        draft.category = .work
        XCTAssertNil(draft.selectedWorkout)
    }

    func testRecordingAfterRestCountsMinutesAndChoosingRestAgainKeepsThem() throws {
        let now = time(2, 18)
        var walk = workout("walk", from: time(2, 7), to: time(2, 7, 30))
        walk.checkIn = .rest
        var draft = QuickRecordDraft(now: now, category: .exercise, calendar: calendar)
        draft.selectedWorkout = walk
        draft.minutesText = "15"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }

        let recorded = try XCTUnwrap(draft.event)
        try DayStore.save([recorded], to: url)
        let events = try DayStore.load(from: url)
        XCTAssertNil(events.first?.checkIn)
        XCTAssertEqual(WorkoutInsights(events: events, calendar: calendar, now: now).week(containing: now).minutes, 15)

        XCTAssertTrue(try DayStore.recordCheckIn(.rest, eventID: walk.id, now: now, at: url))
        let rested = try XCTUnwrap(DayStore.load(from: url).first)
        XCTAssertEqual(rested.checkIn, .rest)
        XCTAssertEqual(rested.workout?.actualMinutes, 15)
    }
}
