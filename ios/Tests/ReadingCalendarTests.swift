import EventKit
import SwiftUI
import XCTest
@testable import Dayfold

final class ReadingCalendarTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return value
    }

    private func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    }

    private func readingRoutine(time: Int? = nil) -> DayRoutine {
        DayRoutine(title: "저녁 독서", weekdays: Set(1...7), startDay: "2026-12-01",
                   timeMinutes: time, isReading: true, bookTitle: "나의 책")
    }

    func testMarkIsIdempotentAndProtectsOtherJournalsWhenUndone() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let old = JournalEntry(day: date(2), kind: .reading, subject: "이전 책", timeZone: calendar.timeZone)
        _ = try JournalStore.save(old, replacing: nil, at: url)
        for _ in 0..<2 { try JournalStore.markReading(on: date(3), at: url, now: date(3), calendar: calendar) }
        let entries = try JournalStore.load(from: url)
        let mark = try XCTUnwrap(entries.first(where: \.isPlainReadingMark))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(mark.day(in: calendar.timeZone), date(3))
        XCTAssertTrue(mark.subject.isEmpty)
        XCTAssertNil(mark.page)
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(document["version"] as? Int, 6)
        let detailed = JournalEntry(day: date(3), kind: .reading, subject: "새 책", timeZone: calendar.timeZone)
        _ = try JournalStore.save(detailed, replacing: nil, at: url)
        let data = ReadingCalendarData(entries: try JournalStore.load(from: url), routines: RoutineState(),
                                       calendar: calendar, now: date(3))
        XCTAssertEqual(data.rows(on: date(3)).map(\.title), ["새 책"])
        XCTAssertEqual(data.quickMark(on: date(3))?.id, mark.id)
        try JournalStore.removeReadingMark(mark, at: url)
        try JournalStore.markReading(on: date(3), at: url, now: date(3), calendar: calendar)
        XCTAssertEqual(try JournalStore.load(from: url), [old, detailed])
        XCTAssertThrowsError(try JournalStore.removeReadingMark(detailed, at: url))
        XCTAssertThrowsError(try JournalStore.markReading(on: date(4), at: url, now: date(3), calendar: calendar))
    }

    func testStaleUndoCannotDeleteAnEnrichedDayMark() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        try JournalStore.markReading(on: date(3), at: url, now: date(3), calendar: calendar)
        let mark = try XCTUnwrap(JournalStore.load(from: url).first)
        var edited = mark
        edited.note = "오늘 기억하고 싶은 문장"
        edited.page = 14
        _ = try JournalStore.save(edited, replacing: mark, at: url)
        XCTAssertFalse(edited.isPlainReadingMark)
        XCTAssertThrowsError(try JournalStore.removeReadingMark(mark, at: url))
        XCTAssertThrowsError(try JournalStore.removeReadingMark(edited, at: url))
        XCTAssertEqual(try JournalStore.load(from: url), [edited])
    }

    func testReadingRoutineAndItsNoteShareOneDateAndOneCompletion() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let routine = readingRoutine(time: 8 * 60)
        _ = try JournalStore.saveRoutine(routine, replacing: nil, at: url)
        let state = try JournalStore.completeRoutine(routine, on: date(3), page: 14, note: "메모",
                                                     at: url, now: date(3), calendar: calendar)
        try JournalStore.markReading(on: date(3), at: url, now: date(3), calendar: calendar)
        let entries = try JournalStore.load(from: url)
        XCTAssertEqual(entries.count, 1)
        let data = ReadingCalendarData(entries: entries, routines: state, calendar: calendar, now: date(3))
        let rows = data.rows(on: date(3))
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.entry?.id, entries[0].id)
        XCTAssertEqual(rows.first?.routine?.id, routine.id)
        XCTAssertEqual(data.month(containing: date(3)).completed[date(3)], 1)
        XCTAssertTrue(data.extraRows(on: date(3), visibleEventIDs: []).isEmpty)
        XCTAssertTrue(data.month(containing: date(3)).planned.contains(date(4)))
    }

    func testUntimedPlanAndCalendarLinksUseTheVisibleDay() {
        let routine = readingRoutine()
        let skipped = RoutineCheck(routineID: routine.id, day: "2026-12-02", journalID: nil, snapshot: routine,
                                   outcome: .deferred, reason: "야근", deferredToDay: "2026-12-03")
        let journal = JournalEntry(day: date(4), kind: .reading, subject: "미리 정한 책",
                                   eventID: "meeting", timeZone: calendar.timeZone)
        let data = ReadingCalendarData(entries: [journal], routines: RoutineState(routines: [routine], checks: [skipped]),
                                       calendar: calendar, now: date(3))
        let month = data.month(containing: date(3))
        XCTAssertFalse(month.planned.contains(date(2)))
        XCTAssertTrue(month.planned.contains(date(3)))
        XCTAssertTrue(month.completed.isEmpty)
        XCTAssertEqual(data.rows(on: date(3)).count, 1)
        XCTAssertEqual(data.extraRows(on: date(4), visibleEventIDs: ["meeting"]).map(\.title), ["나의 책"])
        XCTAssertEqual(data.extraRows(on: date(4), visibleEventIDs: []).count, 2)
    }

    func testRowsOfTheSameBookSayWhatATapOpens() throws {
        let routine = readingRoutine()
        let journal = JournalEntry(day: date(4), kind: .reading, subject: "나의 책", page: 23, timeZone: calendar.timeZone)
        let state = RoutineState(routines: [routine], checks: [])
        let rows = ReadingCalendarData(entries: [journal], routines: state, calendar: calendar, now: date(4)).rows(on: date(4))
        XCTAssertEqual(rows.map(\.title), ["나의 책", "나의 책"])
        let plan = try XCTUnwrap(rows.first { $0.entry == nil }), record = try XCTUnwrap(rows.first { $0.entry != nil })
        XCTAssertTrue(plan.detail(opens: true).contains("루틴"))
        XCTAssertFalse(plan.detail(opens: false).contains("루틴"))
        XCTAssertTrue(record.detail(opens: true).contains("기록") && record.detail(opens: true).contains("23쪽"))
        let early = ReadingCalendarData(entries: [journal], routines: RoutineState(), calendar: calendar, now: date(3)).rows(on: date(4))
        XCTAssertTrue(try XCTUnwrap(early.first).detail(opens: true).contains("예정"))
    }

    func testThinCalendarMarksKeepThreeToOneOnPaperAndInTheSelectedDay() {
        func parts(_ color: UIColor) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return (r, g, b, a)
        }
        func light(_ color: UIColor, over base: UIColor) -> Double {
            let (r, g, b, a) = parts(color), (x, y, z, _) = parts(base)
            let linear = [(r, x), (g, y), (b, z)].map { top, under -> Double in
                let value = Double(top * a + under * (1 - a))
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        for dark in [false, true] {
            let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
            let paper = UIColor(Color.dayfoldPaper).resolvedColor(with: traits)
            for accent in [Color.teal, .orange, .dayfoldAccent] {
                let mark = light(UIColor(accent.calendarMark(onDark: dark)).resolvedColor(with: traits), over: paper)
                let fill = UIColor(accent).resolvedColor(with: traits).withAlphaComponent(dark ? 0.21 : 0.13)
                for ground in [light(paper, over: paper), light(fill, over: paper)] {
                    let ratio = (max(mark, ground) + 0.05) / (min(mark, ground) + 0.05)
                    XCTAssertGreaterThanOrEqual(ratio, 3, "\(accent), dark \(dark)")
                }
            }
        }
    }

    func testCalendarConnectionTellsAccessChoiceAndMissingCalendarsApart() {
        func summary(_ access: EKAuthorizationStatus, _ selected: Set<String>?, _ available: Set<String> = ["a", "b"]) -> String {
            DeviceCalendars.connectionSummary(access: access, selected: selected, available: available)
        }
        XCTAssertTrue(summary(.fullAccess, ["a"]).hasPrefix("1개"))
        XCTAssertTrue(summary(.fullAccess, ["a", "b"]).hasPrefix("2개"))
        XCTAssertTrue(summary(.fullAccess, ["a", "gone"]).contains("1개 확인"))
        let states = [summary(.fullAccess, []), summary(.fullAccess, nil), summary(.fullAccess, ["a", "b"]),
                      summary(.denied, ["a"]), summary(.restricted, ["a"]), summary(.notDetermined, ["a"])]
        XCTAssertEqual(Set(states).count, states.count)
        for state in states.suffix(3) { XCTAssertFalse(state.contains("선택"), state) }
        // Adding events without reading them is no connection.
        XCTAssertEqual(summary(.writeOnly, ["a"]), summary(.notDetermined, ["a"]))
    }
}
