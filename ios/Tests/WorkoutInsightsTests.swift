import Foundation
import XCTest
@testable import Dayfold

final class WorkoutInsightsTests: XCTestCase {
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Asia/Seoul")!
        result.firstWeekday = 2
        return result
    }

    private func dec(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func event(_ day: Int, hour: Int = 12, minutes: Int? = nil,
                       result: WorkoutCheckIn? = nil, healthID: String? = nil) -> DayEvent {
        let start = dec(day, hour: hour)
        return DayEvent(id: UUID().uuidString, title: "운동", category: .exercise, start: start,
                        end: start.addingTimeInterval(3600), allDay: false, location: "", notes: "",
                        workout: WorkoutRecord(goalMinutes: 60, actualMinutes: minutes, healthWorkoutID: healthID),
                        checkIn: result)
    }

    func testAttendedLessonCountsAsAnActiveDayWithoutDuplicatingMeasuredWorkouts() {
        let sunday = dec(6, hour: 0), monday = dec(7, hour: 0)
        let stats = WorkoutInsights(events: [event(6, minutes: 30)], calendar: calendar, now: dec(9),
                                   attendedLessons: [sunday: 1, monday: 1])
        let week = stats.week(containing: monday)
        XCTAssertEqual(week.days, 2)
        XCTAssertEqual(week.count, 1)
        XCTAssertEqual(week.attendedLessons, 2)
        XCTAssertEqual(week.minutes, 30)
        let lessonOnly = WorkoutInsights(events: [], calendar: calendar, now: dec(9), attendedLessons: [monday: 1])
        XCTAssertEqual(lessonOnly.streak(through: dec(9)), 1)
    }

    func testWeekCountsOnlyPerformedWorkoutsAndRecordedTime() {
        let morning = event(6, hour: 9, minutes: 23)
        let evening = event(6, hour: 20, result: .partial)
        let planned = event(7), rested = event(8, minutes: 30, result: .rest)
        let future = event(10, minutes: 30, result: .completed)
        let insights = WorkoutInsights(events: [event(5, minutes: 6), morning, evening, planned, rested, future],
                                      calendar: calendar, now: dec(9))
        let week = insights.week(containing: dec(7))
        XCTAssertEqual(week.interval.start, dec(6, hour: 0))
        XCTAssertEqual(week.count, 2)
        XCTAssertEqual(week.timedCount, 1)
        XCTAssertEqual(week.days, 1)
        XCTAssertEqual(week.minutes, 23)
        XCTAssertEqual(week.distribution.map(\.count), [2])
        XCTAssertEqual(insights.dayCounts[dec(6, hour: 0)], 2)
        XCTAssertEqual(insights.events(on: dec(6)).map(\.id), [morning.id, evening.id])
        XCTAssertTrue(insights.plannedDays.contains(dec(7, hour: 0)))
        XCTAssertFalse(insights.plannedDays.contains(dec(8, hour: 0)))
        XCTAssertEqual(insights.previousWeek(before: dec(7)).count, 1)
        XCTAssertEqual(insights.month(containing: dec(7)).minutes, 29)
    }

    func testStreakSurvivesAnUnfinishedWeekAndStopsAfterAWeekWithoutExercise() {
        let insights = WorkoutInsights(events: [event(1, minutes: 20), event(11, result: .completed),
                                               event(16, result: .partial)],
                                      calendar: calendar, now: dec(22))
        XCTAssertEqual(insights.streak(through: dec(22)), 3)
        XCTAssertEqual(insights.week(containing: dec(16)).count, 1)
        XCTAssertEqual(insights.week(containing: dec(16)).timedCount, 0)
        XCTAssertEqual(insights.week(containing: dec(22)).count, 0)
        XCTAssertEqual(insights.week(containing: dec(22)).timedCount, 0)
        XCTAssertEqual(insights.streak(through: dec(11)), 2)
        let next = WorkoutInsights(events: insights.recordedEvents, calendar: calendar, now: dec(29))
        XCTAssertEqual(next.streak(through: dec(29)), 0)
        XCTAssertEqual(next.streak(through: dec(26)), 0)
    }

    func testDuplicateSourceIDsAreCountedOnceAndOtherCalendarsStayOut() {
        let sample = UUID().uuidString
        let saved = event(3, minutes: 40, healthID: sample)
        let duplicate = event(3, minutes: 40, healthID: sample.lowercased())
        var other = event(3, minutes: 10)
        other.category = .work
        let insights = WorkoutInsights(events: [saved, saved, duplicate, other],
                                      calendar: calendar, now: dec(4))
        XCTAssertEqual(insights.events(on: dec(3)).count, 1)
        XCTAssertEqual(insights.month(containing: dec(4)).minutes, 40)
        XCTAssertEqual(insights.recordedEvents.count, 1)
    }

    func testHealthDurationsAreSummedBeforeRoundingAndNamedSportsStayDistinct() {
        var run = event(2, hour: 8, minutes: 1, healthID: UUID().uuidString)
        run.workout?.healthMetrics = HealthWorkoutMetrics(activityName: "달리기", durationSeconds: 89)
        var secondRun = event(3, hour: 8, minutes: 1, healthID: UUID().uuidString)
        secondRun.workout?.healthMetrics = HealthWorkoutMetrics(activityName: "달리기", durationSeconds: 89)
        var walk = event(3, hour: 13, minutes: 5)
        walk.workout?.manualActivityName = "걷기"
        let summary = WorkoutInsights(events: [run, secondRun, walk], calendar: calendar,
                                      now: dec(4)).week(containing: dec(4))
        XCTAssertEqual(summary.seconds, 478)
        XCTAssertEqual(summary.timedCount, 3)
        XCTAssertEqual(summary.minutes, 7)
        XCTAssertEqual(summary.distribution.map(\.name), ["달리기", "걷기"])
        XCTAssertEqual(summary.distribution.map(\.count), [2, 1])
    }
}
