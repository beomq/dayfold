import SwiftUI
import XCTest
@testable import Dayfold

private final class SeenTexts {
    var isCut: [Bool] = []
}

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

    private func sentence(_ insights: WorkoutInsights) -> (text: String, week: WorkoutPeriodSummary) {
        let week = insights.week(containing: dec(9))
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.interval.start) }
        return (workoutWeekSentence(week, restDays: insights.restDays(among: days)), week)
    }

    func testWeekSentenceUsesTheSameTotalsAndCountsOnlyAnsweredRestDays() {
        // Two rest answers on one day, one workout without any answer, and days without a record.
        let full = sentence(WorkoutInsights(events: [event(6, hour: 9, minutes: 30), event(6, hour: 20, minutes: 15, result: .partial),
                                                     event(7, result: .rest), event(7, hour: 15, result: .rest), event(8)],
                                            calendar: calendar, now: dec(12)))
        XCTAssertEqual([full.week.count, full.week.timedCount, full.week.minutes], [2, 2, 45])
        XCTAssertTrue(full.text.contains("\(full.week.count)번"))
        XCTAssertTrue(full.text.contains(full.week.durationText))
        XCTAssertTrue(full.text.contains("하루는 쉬었다고"))
        XCTAssertEqual(full.week.distribution.map(\.count).reduce(0, +), full.week.count)

        let partly = sentence(WorkoutInsights(events: [event(6, minutes: 30), event(8, result: .completed)],
                                              calendar: calendar, now: dec(12)))
        XCTAssertTrue(partly.text.contains("2번 운동"))
        XCTAssertTrue(partly.text.contains("1번은 총 30분"))
        XCTAssertFalse(partly.text.contains("쉬었다고"))

        let untimed = sentence(WorkoutInsights(events: [event(8, result: .completed)], calendar: calendar, now: dec(12)))
        XCTAssertTrue(untimed.text.contains("1번"))
        XCTAssertFalse(untimed.text.contains("0분"))
    }

    func testWeekWithOnlyRestOrLessonsIsNotCalledEmpty() {
        let rest = sentence(WorkoutInsights(events: [event(7, result: .rest), event(8, result: .rest)],
                                            calendar: calendar, now: dec(12)))
        XCTAssertTrue(rest.text.contains("2일은 쉬었다고"))
        let lesson = sentence(WorkoutInsights(events: [], calendar: calendar, now: dec(12), attendedLessons: [dec(7, hour: 0): 1]))
        XCTAssertTrue(lesson.text.contains("레슨에 1번"))
        XCTAssertEqual(lesson.week.count, 0)
        let empty = sentence(WorkoutInsights(events: [event(8)], calendar: calendar, now: dec(12)))
        XCTAssertTrue(empty.text.contains("없어요"))
        for text in [rest.text, lesson.text] { XCTAssertFalse(text.contains("없어요")) }
    }

    func testWeekRangeEndsOnSaturdayAndShowsYearsOnlyWhenTheyDiffer() {
        let insights = WorkoutInsights(events: [], calendar: calendar, now: dec(31))
        XCTAssertEqual(workoutRangeText(insights.week(containing: dec(7)).interval, calendar: calendar), "12월 6일 – 12월 12일")
        XCTAssertEqual(workoutRangeText(insights.week(containing: dec(30)).interval, calendar: calendar),
                       "2026년 12월 27일 – 2027년 1월 2일")
    }

    func testDayStatusKeepsWorkoutsAttendanceAndPlansApart() {
        XCTAssertEqual(workoutDayStatus(count: 1, lessons: 2, scheduledLessons: 0, planned: false), "운동 1회, 레슨 출석 2회")
        XCTAssertEqual(workoutDayStatus(count: 0, lessons: 0, scheduledLessons: 1, planned: false), "레슨 1회 예정")
        XCTAssertEqual(workoutDayStatus(count: 0, lessons: 0, scheduledLessons: 0, planned: false), "운동 기록 없음")
    }

    func testMonthKeepsTheWorkoutCheckAndShortensItsMarkForLargerText() {
        for size in DynamicTypeSize.allCases {
            for planned in [false, true] {
                let both = workoutMonthMark(hasWorkout: true, planned: planned, typeSize: size)
                XCTAssertTrue(both.hasPrefix("✓"), "\(size)")
                XCTAssertEqual(both.count == 1, size > .xLarge, "\(size)")
                let lesson = workoutMonthMark(hasWorkout: false, planned: planned, typeSize: size)
                XCTAssertTrue(lesson.hasPrefix("출"), "\(size)")
                XCTAssertFalse(lesson.contains("✓"), "\(size)")
            }
        }
    }

    /// Phones of 320 (display zoom), 375 and 402 points, without the margins around the card.
    private let cardWidths = [288.0, 343, 370]

    /// With and without lessons: two long weeks, a short one, an empty one and, on a Monday, the one that crosses the year.
    @MainActor
    private func weekCards() -> [[WorkoutWeekCard]] {
        let events = [event(8, minutes: 765), event(11), event(15, minutes: 75), event(20, minutes: 10_080)]
        let lessons = Dictionary(uniqueKeysWithValues: (6...11).map { (dec($0, hour: 0), 2) })
        return [lessons, [:]].map { attended in
            let insights = WorkoutInsights(events: events, calendar: calendar, now: dec(28), attendedLessons: attended)
            return [dec(2), dec(8), dec(15), dec(20), dec(28)].map { day in
                WorkoutWeekCard(insights: insights, calendar: calendar, scheduledLessons: [dec(8, hour: 0): 1],
                                now: dec(28), day: .constant(day), onReview: {})
            }
        }
    }

    @MainActor
    func testWeekCardKeepsItsHeightSoTheMonthBelowStaysInPlace() {
        for size in DynamicTypeSize.allCases {
            for width in cardWidths {
                for cards in weekCards() {
                    let sizes = cards.map { card in
                        UIHostingController(rootView: card.environment(\.dynamicTypeSize, size))
                            .sizeThatFits(in: CGSize(width: width, height: 5_000))
                    }
                    XCTAssertGreaterThan(sizes[0].height, 100)
                    for card in sizes {
                        XCTAssertEqual(card.height, sizes[0].height, accuracy: 0.5, "\(size) \(width)")
                        // UIKit rounds the last digits of a full-width card up to the next point.
                        XCTAssertLessThanOrEqual(card.width, width + 1, "\(size)")
                    }
                }
            }
        }
    }

    /// Whether SwiftUI left out a part of any text, and how many texts it placed.
    @available(iOS 18.0, *)
    @MainActor
    private func cutTexts(in view: some View, width: Double) -> (cut: Int, all: Int) {
        let seen = SeenTexts()
        let renderer = ImageRenderer(content: view.overlayPreferenceValue(Text.LayoutKey.self) { texts in
            let _ = seen.isCut = texts.map(\.layout.isTruncated)
            Color.clear
        })
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        XCTAssertNotNil(renderer.cgImage)
        return (seen.isCut.filter { $0 }.count, seen.isCut.count)
    }

    @MainActor
    func testWeekCardNeverCutsATextShort() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("잘림은 iOS 18부터 확인할 수 있다") }
        XCTAssertEqual(cutTexts(in: Text("12시간 45분").lineLimit(1), width: 30).cut, 1, "잘린 글자를 알아채야 한다")
        for size in DynamicTypeSize.allCases {
            for width in cardWidths {
                for card in weekCards().joined() {
                    let texts = cutTexts(in: card.environment(\.dynamicTypeSize, size), width: width)
                    XCTAssertGreaterThan(texts.all, 8)
                    XCTAssertEqual(texts.cut, 0, "\(size) \(width) \(card.day)")
                }
            }
        }
    }

    @MainActor
    private func scrollingRow(in view: UIView) -> UIScrollView? {
        view as? UIScrollView ?? view.subviews.lazy.compactMap { self.scrollingRow(in: $0) }.first
    }

    /// The first and the last column of what the row shows, in points from its left edge, that hold a white pixel.
    @MainActor
    private func whiteEdges(of row: UIScrollView) throws -> ClosedRange<Double> {
        let scale = 3
        let width = Int(row.bounds.width) * scale, height = Int(row.bounds.height) * scale
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            context.translateBy(x: -row.bounds.minX, y: -row.bounds.minY)
            row.layer.render(in: context)
            return true
        }
        XCTAssertTrue(drawn)
        let white = (0..<width).filter { x in
            (0..<height).contains { y in pixels[(y * width + x) * 4..<(y * width + x) * 4 + 3].allSatisfy { $0 > 240 } }
        }
        return Double(try XCTUnwrap(white.first)) / Double(scale)...Double(try XCTUnwrap(white.last) + 1) / Double(scale)
    }

    @MainActor
    func testScrollingDaysCanBeTappedAndShowTheWholeSelectionRing() throws {
        let insights = WorkoutInsights(events: [], calendar: calendar, now: dec(28))
        var scrolling = Set<String>()
        for size in DynamicTypeSize.allCases {
            for width in cardWidths {
                for (selected, isFirst) in [(dec(6), true), (dec(12), false)] {
                    let card = WorkoutWeekCard(insights: insights, calendar: calendar, scheduledLessons: [:], now: dec(28),
                                               day: .constant(selected), onReview: {})
                    let host = UIHostingController(rootView: card.environment(\.dynamicTypeSize, size))
                    host.safeAreaRegions = []
                    let height = host.sizeThatFits(in: CGSize(width: width, height: 5_000)).height
                    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
                    window.rootViewController = host
                    window.isHidden = false
                    defer { window.isHidden = true }
                    window.layoutIfNeeded()
                    guard let row = scrollingRow(in: host.view) else { continue }
                    let name = "\(size) \(Int(width))"
                    scrolling.insert(name)
                    // Seven equal days with six gaps of 2 points.
                    XCTAssertGreaterThanOrEqual((row.contentSize.width - 12) / 7, 43.99, name)
                    row.contentOffset.x = isFirst ? 0 : row.contentSize.width - row.bounds.width
                    row.layoutIfNeeded()
                    let ring = try whiteEdges(of: row)
                    if isFirst {
                        XCTAssertGreaterThan(ring.lowerBound, 0.5, name)
                    } else {
                        XCTAssertLessThan(ring.upperBound, Double(row.bounds.width) - 0.5, name)
                    }
                }
            }
        }
        XCTAssertTrue(scrolling.contains("xLarge 288"), "\(scrolling.sorted())")
    }

    func testRecentScopeTellsHowManyMatchBeforeTheListIsCut() {
        XCTAssertEqual(workoutRecentScope(kind: "달리기", matching: 6, shown: 5), "달리기 6건 중 최근 5건")
        XCTAssertEqual(workoutRecentScope(kind: nil, matching: 2, shown: 2), "전체 2건")
    }

    func testLargeTextMayBreakOnlyBetweenHoursAndMinutes() {
        let text = workoutUnbroken("1시간 15분")
        XCTAssertEqual(text.split(separator: " ").count, 2)
        XCTAssertTrue(text.contains("1\u{2060}5\u{2060}분"))
        XCTAssertEqual(text.replacingOccurrences(of: "\u{2060}", with: ""), "1시간 15분")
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
