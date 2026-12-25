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
}
