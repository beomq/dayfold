import Foundation
import XCTest
@testable import Dayfold

final class DayRoutineTests: XCTestCase {
    private var seoul: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return result
    }

    private func day(_ value: Int, hour: Int = 0) -> Date {
        seoul.date(from: DateComponents(year: 2026, month: 12, day: value, hour: hour))!
    }

    private func reading() -> DayRoutine {
        DayRoutine(title: "아침 독서", weekdays: Set(1...7), startDay: "2026-12-01",
                   timeMinutes: 420, reminderMinutes: 510, isReading: true, bookTitle: "달리기")
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    }

    func testLocalCivilDatesWeekdaysAndTimeFieldsAreIndependent() {
        var routine = reading()
        routine.weekdays = [1, 3]
        XCTAssertTrue(routine.isValid)
        XCTAssertFalse(routine.occurs(on: day(1).addingTimeInterval(-1), calendar: seoul))
        XCTAssertTrue(routine.occurs(on: day(1), calendar: seoul))
        XCTAssertTrue(routine.occurs(on: day(6), calendar: seoul))
        XCTAssertFalse(routine.occurs(on: day(7), calendar: seoul))
        var travel = Calendar(identifier: .buddhist)
        travel.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(DayRoutine.dayKey(day(6), calendar: travel), "2026-12-05")
        XCTAssertFalse(routine.occurs(on: day(6), calendar: travel))
        routine.archivedDay = "2026-12-06"
        XCTAssertFalse(routine.occurs(on: day(6), calendar: seoul))
        routine.reminderMinutes = 1440
        XCTAssertFalse(routine.isValid)
        routine.reminderMinutes = 135
        routine.timeMinutes = nil
        XCTAssertTrue(routine.isValid)
        routine.startDay = "2026-02-30"
        XCTAssertFalse(routine.isValid)
    }

    func testLegacyJournalMigratesOnlyWhenARoutineIsAddedAndJournalEditsRetainChecks() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        struct Legacy: Codable { let version: Int; var entries: [JournalEntry] }
        var memo = JournalEntry(day: day(1), note: "회의")
        try JSONEncoder().encode(Legacy(version: 1, entries: [memo])).write(to: url)
        XCTAssertTrue(try JournalStore.routineState(at: url).routines.isEmpty)
        let original = memo
        memo.note = "첫 회의"
        _ = try JournalStore.save(memo, replacing: original, at: url)
        XCTAssertEqual(try JSONDecoder().decode(Legacy.self, from: Data(contentsOf: url)).version, 1)
        let routine = reading()
        _ = try JournalStore.saveRoutine(routine, replacing: nil, at: url)
        XCTAssertEqual(try JSONDecoder().decode(Legacy.self, from: Data(contentsOf: url)).version, 2)
        _ = try JournalStore.completeRoutine(routine, on: day(1), page: nil, note: "", at: url, now: day(3), calendar: seoul)
        XCTAssertEqual(try JournalStore.load(from: url), [memo])
        _ = try JournalStore.delete(memo, at: url)
        let state = try JournalStore.routineState(at: url)
        XCTAssertTrue(state.isCompleted(routine, on: day(1), calendar: seoul))
        XCTAssertNil(state.checks.first?.journalID)
    }

    func testConcurrentCompletionWritesOneReadingEntryAndDeletionKeepsTheCheck() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let routine = reading()
        let date = day(2)
        let now = day(3)
        let zone = seoul
        _ = try JournalStore.saveRoutine(routine, replacing: nil, at: url)
        DispatchQueue.concurrentPerform(iterations: 6) { _ in
            do {
                _ = try JournalStore.completeRoutine(routine, on: date, page: 25, note: "한 구절",
                                                     at: url, now: now, calendar: zone)
            } catch { XCTFail("완료 재시도 실패. \(error)") }
        }
        let entries = try JournalStore.load(from: url)
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.kind, .reading)
        XCTAssertEqual(entry.subject, routine.bookTitle)
        XCTAssertEqual(entry.page, 25)
        XCTAssertEqual(entry.note, "한 구절")
        XCTAssertEqual(entry.day(in: zone.timeZone), date)
        let state = try JournalStore.routineState(at: url)
        XCTAssertEqual(state.checks.count, 1)
        XCTAssertEqual(state.checks.first?.journalID, entry.id)
        _ = try JournalStore.delete(entry, at: url)
        XCTAssertThrowsError(try JournalStore.completeRoutine(routine, on: date, page: 25, note: "한 구절",
                                                              at: url, now: now, calendar: zone))
        let retried = try JournalStore.completeRoutine(routine, on: date, page: nil, note: "",
                                                       at: url, now: now, calendar: zone)
        XCTAssertEqual(retried, state)
        XCTAssertTrue(try JournalStore.load(from: url).isEmpty)
    }

    func testASecondWindowCannotSilentlyLoseDifferentReadingDetails() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let routine = reading()
        _ = try JournalStore.saveRoutine(routine, replacing: nil, at: url)
        func complete(_ date: Date, page: Int?, note: String) throws -> RoutineState {
            try JournalStore.completeRoutine(routine, on: date, page: page, note: note, at: url, now: day(3), calendar: seoul)
        }
        let empty = try complete(day(1), page: nil, note: "")
        XCTAssertThrowsError(try complete(day(1), page: 8, note: ""))
        XCTAssertEqual(try complete(day(1), page: nil, note: ""), empty)
        XCTAssertTrue(try JournalStore.load(from: url).isEmpty)
        let full = try complete(day(2), page: 10, note: "첫 구절")
        XCTAssertThrowsError(try complete(day(2), page: 12, note: "다른 구절"))
        XCTAssertEqual(try complete(day(2), page: 10, note: "첫 구절"), full)
        XCTAssertEqual(try complete(day(2), page: nil, note: ""), full)
        XCTAssertEqual(try JournalStore.load(from: url).map(\.page), [10])
    }

    func testReschedulingAndArchivingPreserveCompletedDaysAndRejectStaleEdits() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let routine = reading()
        _ = try JournalStore.saveRoutine(routine, replacing: nil, at: url)
        _ = try JournalStore.completeRoutine(routine, on: day(2), page: nil, note: "한 줄", at: url, now: day(3), calendar: seoul)
        var weekly = routine
        weekly.weekdays = [5]
        weekly.title = "저녁 독서"
        weekly.bookTitle = "두 번째 책"
        weekly.timeMinutes = 1200
        let rescheduled = try JournalStore.saveRoutine(weekly, replacing: routine, at: url)
        XCTAssertEqual(rescheduled.routines(on: day(2), calendar: seoul), [routine])
        XCTAssertEqual(rescheduled.routines(on: day(3), calendar: seoul), [weekly])
        var stale = routine
        stale.bookTitle = "다른 책"
        XCTAssertThrowsError(try JournalStore.saveRoutine(stale, replacing: routine, at: url))
        XCTAssertThrowsError(try JournalStore.archiveRoutine(routine, on: day(3), at: url, calendar: seoul))
        let state = try JournalStore.archiveRoutine(weekly, on: day(3), at: url, calendar: seoul)
        let archived = try XCTUnwrap(state.routines.first)
        XCTAssertFalse(archived.occurs(on: day(2), calendar: seoul))
        var previous = routine
        previous.archivedDay = archived.archivedDay
        XCTAssertEqual(state.routines(on: day(2), calendar: seoul), [previous])
        XCTAssertEqual(archived.title, weekly.title)
        XCTAssertTrue(state.routines(on: day(3), calendar: seoul).isEmpty)
        XCTAssertTrue(state.routines(on: day(10), calendar: seoul).isEmpty)
        XCTAssertEqual(try JournalStore.completeRoutine(routine, on: day(2), page: nil, note: "한 줄",
                                                        at: url, now: day(3), calendar: seoul), state)
        XCTAssertThrowsError(try JournalStore.completeRoutine(archived, on: day(3), page: nil, note: "",
                                                              at: url, now: day(3), calendar: seoul))
    }

    func testLegacyCompletionKeepsLastKnownAppearanceWhenEditingItsRoutine() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let routine = reading()
        let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(routine))
        let check = ["day": "2026-12-02", "routineID": routine.id.uuidString]
        let legacy: [String: Any] = ["version": 2, "entries": [], "state": ["routines": [stored], "checks": [check]]]
        try JSONSerialization.data(withJSONObject: legacy).write(to: url)
        var changed = routine
        changed.title = "퇴근 독서"
        changed.bookTitle = "새 책"
        _ = try JournalStore.saveRoutine(changed, replacing: routine, at: url)
        let state = try JournalStore.routineState(at: url)
        XCTAssertEqual(state.routines, [changed])
        XCTAssertEqual(state.routines(on: day(2), calendar: seoul), [routine])
        XCTAssertEqual(state.routines(on: day(3), calendar: seoul), [changed])
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(file["version"] as? Int, 3)
    }

    func testDeferralKeepsSourceReasonAndMergesWithRegularOccurrences() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        var study = reading()
        study.weekdays = [5]
        _ = try JournalStore.saveRoutine(study, replacing: nil, at: url)
        func deferDay(_ from: Int, _ to: Int) throws -> RoutineState {
            try JournalStore.recordMissedRoutine(study, on: day(from), reason: " 야근 ", deferTo: day(to),
                                                 at: url, now: day(10), calendar: seoul)
        }
        let saturday = try deferDay(3, 5)
        let first = try XCTUnwrap(saturday.check(study, on: day(3), calendar: seoul))
        XCTAssertEqual(first.outcome, .deferred)
        XCTAssertEqual(first.reason, "야근")
        XCTAssertEqual(first.deferredToDay, "2026-12-05")
        XCTAssertTrue(first.activityStatusText.hasPrefix("12월 5일로 미룸"))
        XCTAssertFalse(saturday.isCompleted(study, on: day(3), calendar: seoul))
        XCTAssertEqual(saturday.routines(on: day(5), calendar: seoul), [study])
        XCTAssertEqual(try deferDay(3, 5), saturday)
        XCTAssertThrowsError(try deferDay(3, 8))
        let thursday = try deferDay(5, 10)
        XCTAssertEqual(thursday.routines(on: day(10), calendar: seoul), [study])
        XCTAssertThrowsError(try JournalStore.undoRoutineCheck(first, at: url))
        let done = try JournalStore.completeRoutine(study, on: day(10), page: nil, note: "",
                                                    at: url, now: day(10), calendar: seoul)
        XCTAssertEqual(done.checks.filter { $0.outcome == .completed }.count, 1)
        XCTAssertThrowsError(try JournalStore.completeRoutine(study, on: day(3), page: nil, note: "",
                                                               at: url, now: day(10), calendar: seoul))
        XCTAssertEqual(try JournalStore.routineState(at: url), done)
    }

    func testSkippedDayAndUndoKeepHeldReadingJournalAndProtectANewerCheck() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let item = reading()
        _ = try JournalStore.saveRoutine(item, replacing: nil, at: url)
        let skipped = try JournalStore.recordMissedRoutine(item, on: day(2), reason: "", deferTo: nil,
                                                           at: url, now: day(3), calendar: seoul)
        let skip = try XCTUnwrap(skipped.checks.first)
        XCTAssertEqual(skip.outcome, .skipped)
        XCTAssertNil(skip.reason)
        _ = try JournalStore.undoRoutineCheck(skip, at: url)
        let done = try JournalStore.completeRoutine(item, on: day(2), page: 10, note: "문장",
                                                    at: url, now: day(3), calendar: seoul)
        let check = try XCTUnwrap(done.checks.first)
        XCTAssertThrowsError(try JournalStore.undoRoutineCheck(skip, at: url))
        _ = try JournalStore.undoRoutineCheck(check, at: url)
        XCTAssertEqual(try JournalStore.load(from: url).map(\.id), [try XCTUnwrap(check.journalID)])
        XCTAssertTrue(try JournalStore.undoRoutineCheck(check, at: url).checks.isEmpty)
        let again = try JournalStore.completeRoutine(item, on: day(2), page: nil, note: "",
                                                     at: url, now: day(3), calendar: seoul)
        XCTAssertThrowsError(try JournalStore.undoRoutineCheck(check, at: url))
        XCTAssertEqual(try JournalStore.routineState(at: url), again)
    }

    func testUnscheduledHobbyAppearsOnlyOnLoggedDaysAndCannotCreateDebts() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        var drama = DayRoutine(title: "드라마", weekdays: [], startDay: "2026-12-02")
        XCTAssertFalse(drama.isValid)
        drama.isOnDemand = true
        let saved = try JournalStore.saveRoutine(drama, replacing: nil, at: url)
        XCTAssertTrue(saved.routines(on: day(2), calendar: seoul).isEmpty)
        XCTAssertThrowsError(try JournalStore.completeRoutine(drama, on: day(1), page: nil, note: "",
                                                               at: url, now: day(3), calendar: seoul))
        XCTAssertThrowsError(try JournalStore.recordMissedRoutine(drama, on: day(2), reason: "", deferTo: day(3),
                                                                   at: url, now: day(3), calendar: seoul))
        let watched = try JournalStore.completeRoutine(drama, on: day(2), page: nil, note: "",
                                                       at: url, now: day(3), calendar: seoul)
        XCTAssertEqual(watched.routines(on: day(2), calendar: seoul), [drama])
        XCTAssertTrue(watched.routines(on: day(3), calendar: seoul).isEmpty)
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(file["version"] as? Int, 5)
        XCTAssertEqual(try JournalStore.routineState(at: url), watched)
    }

    func testInvalidReadingAndFutureCompletionLeaveBothEntriesAndChecksUntouched() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let routine = reading()
        _ = try JournalStore.saveRoutine(routine, replacing: nil, at: url)
        let before = try Data(contentsOf: url)
        XCTAssertThrowsError(try JournalStore.completeRoutine(routine, on: day(3), page: 0, note: "",
                                                              at: url, now: day(3), calendar: seoul))
        XCTAssertThrowsError(try JournalStore.completeRoutine(routine, on: day(4), page: nil, note: "",
                                                              at: url, now: day(3), calendar: seoul))
        XCTAssertEqual(try Data(contentsOf: url), before)
        let missingState = Data(#"{"version":2,"entries":[]}"#.utf8)
        try missingState.write(to: url)
        XCTAssertThrowsError(try JournalStore.saveRoutine(routine, replacing: nil, at: url))
        XCTAssertEqual(try Data(contentsOf: url), missingState)
    }
}
