import Foundation
import XCTest
@testable import Dayfold

final class JournalEntryTests: XCTestCase {
    private var seoul: Calendar { calendar("Asia/Seoul") }

    private func calendar(_ zone: String) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: zone)!
        return result
    }

    private func date(_ day: Int, in calendar: Calendar, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    }

    func testKindSpecificValidationAllowsMinimalEntries() {
        let day = date(6, in: seoul)
        var entry = JournalEntry(day: day)
        XCTAssertFalse(entry.isValid)
        entry.note = "퇴근 후 산책"
        XCTAssertTrue(entry.isValid)
        entry.kind = .interview
        XCTAssertTrue(entry.isValid)
        entry.note = "  "
        XCTAssertFalse(entry.isValid)
        entry.subject = "면접 회사"
        XCTAssertTrue(entry.isValid)
        entry.kind = .reading
        XCTAssertTrue(entry.isValid)
        entry.page = 0
        XCTAssertFalse(entry.isValid)
        entry.page = 25
        XCTAssertTrue(entry.isValid)
        entry.subject = ""
        XCTAssertFalse(entry.isValid)
        entry.kind = .expense
        XCTAssertFalse(entry.isValid)
        entry.amount = 0
        XCTAssertFalse(entry.isValid)
        entry.amount = 4200
        XCTAssertTrue(entry.isValid)
    }

    func testRoundTripRetainsTheWrittenDayAfterTravelAndOptionalEventLink() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let travel = calendar("America/Los_Angeles")
        let entry = JournalEntry(day: date(6, in: seoul, hour: 1), kind: .reading,
                                 subject: "달리기", note: "한 문단", page: 7, eventID: "book",
                                 eventTitle: "독서 모임", starred: true, timeZone: seoul.timeZone)
        _ = try JournalStore.save(entry, replacing: nil, at: url)
        let loaded = try XCTUnwrap(JournalStore.load(from: url).first)
        XCTAssertEqual(loaded, entry)
        XCTAssertEqual(loaded.day(in: travel.timeZone), date(6, in: travel))
        XCTAssertEqual(loaded.day(in: seoul.timeZone), date(6, in: seoul))
    }

    func testEditingOneExpensePreservesOtherEntriesAndRejectsStaleEditsOrDeletion() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let day = Date()
        let original = JournalEntry(day: day, kind: .expense, subject: "커피", amount: 4500)
        let memo = JournalEntry(day: day, note: "책 주문")
        XCTAssertTrue(try JournalStore.load(from: url).isEmpty)
        _ = try JournalStore.save(original, replacing: nil, at: url)
        _ = try JournalStore.save(memo, replacing: nil, at: url)
        var edit = original
        edit.amount = 4000
        let saved = try JournalStore.save(edit, replacing: original, at: url)
        XCTAssertEqual(saved.count, 2)
        XCTAssertTrue(saved.contains(memo))
        XCTAssertTrue(saved.contains(edit))
        var stale = original
        stale.amount = 5000
        XCTAssertThrowsError(try JournalStore.save(stale, replacing: original, at: url))
        XCTAssertThrowsError(try JournalStore.delete(original, at: url))
        XCTAssertEqual(try JournalStore.delete(edit, at: url), [memo])
    }

    func testCorruptFileCannotBeOverwritten() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let broken = Data("bad journal".utf8)
        try broken.write(to: url)
        let entry = JournalEntry(day: Date(), note: "메모")
        XCTAssertThrowsError(try JournalStore.load(from: url))
        XCTAssertThrowsError(try JournalStore.save(entry, replacing: nil, at: url))
        XCTAssertThrowsError(try JournalStore.delete(entry, at: url))
        XCTAssertEqual(try Data(contentsOf: url), broken)
    }

    func testParallelAndRetriedAddsKeepExactlyOneOfEachEntry() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let entries = (1...8).map { JournalEntry(day: Date(), note: "기록 \($0)") }
        DispatchQueue.concurrentPerform(iterations: entries.count) { index in
            do {
                _ = try JournalStore.save(entries[index], replacing: nil, at: url)
            } catch {
                XCTFail("동시에 추가한 기록을 저장할 수 없습니다. \(error)")
            }
        }
        _ = try JournalStore.save(entries[0], replacing: nil, at: url)
        let reloaded = try JournalStore.load(from: url)
        XCTAssertEqual(reloaded.count, entries.count)
        XCTAssertEqual(Set(reloaded.map(\.id)), Set(entries.map(\.id)))
    }

    func testSundaySelectsMostRecentStarAcrossWeekAndRejectsOtherDates() {
        func entry(_ day: Int, starred: Bool = true, hour: Int = 9) -> JournalEntry {
            JournalEntry(day: date(day, in: seoul), note: "기록", starred: starred,
                         createdAt: date(day, in: seoul, hour: hour), timeZone: seoul.timeZone)
        }
        let sunday = date(13, in: seoul)
        let monday = entry(7)
        let saturday = entry(12)
        let last = entry(12, hour: 22)
        let otherDays = [entry(6), entry(14), entry(13, starred: false)]
        XCTAssertNil(JournalEntry.weeklyMoment(in: otherDays, on: sunday, calendar: seoul))
        XCTAssertEqual(JournalEntry.weeklyMoment(in: otherDays + [monday], on: sunday, calendar: seoul), monday)
        let entries = [last, saturday, monday] + otherDays
        XCTAssertEqual(JournalEntry.weeklyMoment(in: entries, on: sunday, calendar: seoul), last)
        XCTAssertNil(JournalEntry.weeklyMoment(in: entries, on: date(12, in: seoul), calendar: seoul))
        let sundayEntry = entry(13)
        XCTAssertEqual(JournalEntry.weeklyMoment(in: [sundayEntry] + entries, on: sunday, calendar: seoul), sundayEntry)
    }

    func testMonthlySummaryKeepsLegacyExpenseAndSeparatesPaidShareAndOutstanding() {
        let day = date(2, in: seoul)
        let legacy = JournalEntry(day: day, kind: .expense, detail: "교통", amount: 2_000)
        var lunch = JournalEntry(day: day, kind: .expense, detail: "식비", amount: 48_000)
        lunch.payment = PaymentRecord(paidAt: day, personalShare: 24_000, reimbursed: 4_000)
        var advance = JournalEntry(day: day, kind: .expense, detail: "식비", amount: 6_000)
        advance.payment = PaymentRecord(paidAt: day, personalShare: 0, reimbursed: 6_000)
        let totals = ExpenseTotals([legacy, lunch, advance, JournalEntry(day: day, note: "식사 모임")])
        XCTAssertEqual(totals.personal, 26_000)
        XCTAssertEqual(totals.paid, 56_000)
        XCTAssertEqual(totals.outstanding, 20_000)
        XCTAssertEqual(totals.categories, ["교통": 2_000, "식비": 24_000])
    }

    func testSettlementInputPreservesCustomSharesAndRejectsUnrepresentableReceipts() throws {
        let day = date(2, in: seoul)
        var entry = JournalEntry(day: day, kind: .expense, amount: 100)
        entry.payment = PaymentRecord(paidAt: day, fingerprint: "abc", personalShare: 50, reimbursed: 10,
                                      suggestionsDismissed: true)
        let original = try XCTUnwrap(entry.payment)
        var split = ExpenseSettlementInput(entry: entry)
        XCTAssertEqual(split.mode, .custom)
        let resized = try XCTUnwrap(split.applying(to: original, total: 200))
        XCTAssertEqual(resized.personalShare, 50)
        XCTAssertEqual(resized.fingerprint, original.fingerprint)
        XCTAssertTrue(resized.suggestionsDismissed)
        split.mode = .half
        let half = try XCTUnwrap(split.applying(to: original, total: 101))
        XCTAssertEqual(half.personalShare, 51)
        XCTAssertEqual(half.reimbursed, 10)
        entry.payment = half
        XCTAssertEqual(ExpenseSettlementInput(entry: entry).mode, .half)
        split.received = "51"
        XCTAssertNil(split.applying(to: original, total: 101))
        split.received = "1,00"
        XCTAssertNil(split.applying(to: original, total: 101))
        split.mode = .advance
        split.received = "101"
        XCTAssertEqual(split.applying(to: original, total: 101)?.reimbursed, 101)
        split.mode = .personal
        XCTAssertNil(split.applying(to: original, total: 101))
    }

    func testReadingHistoryIncludesMorningPagesOnlyWhenEditingALaterRecord() {
        func reading(_ day: Int, hour: Int, page: Int) -> JournalEntry {
            JournalEntry(day: date(day, in: seoul), kind: .reading, subject: "달리기", page: page,
                         createdAt: date(day, in: seoul, hour: hour), timeZone: seoul.timeZone)
        }
        let yesterday = reading(5, hour: 18, page: 10)
        let morning = reading(6, hour: 8, page: 20)
        let evening = reading(6, hour: 20, page: 80)
        let laterDay = reading(7, hour: 9, page: 90)
        let differentKind = JournalEntry(day: yesterday.day, kind: .interview, subject: "회사")
        var blank = yesterday
        blank.id = UUID()
        blank.subject = " "
        let entries = [laterDay, evening, yesterday, blank, differentKind, morning]
        XCTAssertEqual(JournalEntry.history(in: entries, before: morning), [yesterday])
        XCTAssertEqual(JournalEntry.history(in: entries, before: evening), [morning, yesterday])
    }

    func testInterviewHistoryBreaksTimestampTiesAndExcludesTheRecordBeingMoved() throws {
        let day = date(6, in: seoul)
        func interview(_ suffix: Int) throws -> JournalEntry {
            let id = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-00000000000\(suffix)"))
            return JournalEntry(id: id, day: day, kind: .interview, subject: "회사 \(suffix)", createdAt: day)
        }
        let first = try interview(1), second = try interview(2), draft = try interview(3), later = try interview(4)
        var original = draft
        original.day = date(5, in: seoul)

        let history = JournalEntry.history(in: [first, original, later, second], before: draft)
        XCTAssertEqual(history, [second, first])
    }

    func testDeletionNoticeSeparatesOtherRecordsExpensesAndLinkedPasses() {
        let day = date(6, in: seoul)
        let memo = JournalEntry(day: day, note: "퇴근 후 산책\n두 번째 줄", timeZone: seoul.timeZone)
        let memoNotice = memo.deletionNotice(lessonTitle: nil)
        for part in ["2026년 12월 6일", "‘퇴근 후 산책’"] { XCTAssertTrue(memoNotice.contains(part), memoNotice) }
        for part in ["가계부", "이용권"] { XCTAssertFalse(memoNotice.contains(part), memoNotice) }

        var expense = JournalEntry(day: day, kind: .expense, amount: 450_000, timeZone: seoul.timeZone)
        XCTAssertTrue(expense.deletionNotice(lessonTitle: nil).contains("‘450,000원’"))
        expense.subject = "체육관"
        let plain = expense.deletionNotice(lessonTitle: nil)
        for part in ["‘체육관’", "가계부"] { XCTAssertTrue(plain.contains(part), plain) }
        XCTAssertFalse(plain.contains("이용권"))
        XCTAssertTrue(expense.deletionNotice(lessonTitle: "근력 수업").contains("이용권 ‘근력 수업’"))
    }
}
