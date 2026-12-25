import XCTest
@testable import Dayfold

final class PaymentRecordTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_800_000_000)

    private func expense(_ offset: TimeInterval = 0, fingerprint: String? = nil) -> JournalEntry {
        let paidAt = noon.addingTimeInterval(offset)
        return JournalEntry(day: paidAt, kind: .expense, subject: "시청커피", amount: 48_000,
                            payment: PaymentRecord(paidAt: paidAt, fingerprint: fingerprint))
    }

    private func event(_ id: String, _ start: TimeInterval, _ end: TimeInterval,
                       category: EventCategory = .personal, location: String = "") -> DayEvent {
        DayEvent(id: id, title: id, category: category, start: noon.addingTimeInterval(start),
                 end: noon.addingTimeInterval(end), allDay: false, location: location, notes: "")
    }

    func testAutoLinkUsesPaidTimeAndOnlyOneActiveTimedAppointment() {
        let window = PaymentMatching.calendarSearchWindow(around: noon)
        XCTAssertLessThan(window.start, noon.addingTimeInterval(-1800))
        XCTAssertGreaterThan(window.end, noon.addingTimeInterval(1800))
        let meeting = event("모임", 0, 3600)
        var holiday = meeting
        holiday.id = "종일"
        holiday.allDay = true
        var free = event("참고", 0, 3600)
        free.external = true
        free.isFree = true
        let events = [holiday, free, event("운동", 0, 3600, category: .exercise),
                      event("바로 전 약속", -3600, 0), meeting]
        XCTAssertEqual(PaymentMatching.autoLink(expense(), events: events).eventID, meeting.id)
        XCTAssertEqual(PaymentMatching.autoLink(expense(3599), events: events).eventTitle, meeting.title)
        XCTAssertNil(PaymentMatching.autoLink(expense(3600), events: events).eventID)
        XCTAssertEqual(PaymentMatching.candidates(for: expense(5400), events: events).map(\.id), [meeting.id])
        XCTAssertTrue(PaymentMatching.candidates(for: expense(5401), events: events).isEmpty)
        XCTAssertEqual(PaymentMatching.candidates(for: expense(-1800), events: [meeting]).map(\.id), [meeting.id])
        XCTAssertTrue(PaymentMatching.candidates(for: expense(-1801), events: [meeting]).isEmpty)
    }

    func testOverlapPrefersMerchantAndUserCanDismissOrUnlinkPermanently() {
        let a = event("다른 약속", -100, 100)
        let b = event("잘 맞는 약속", -200, 200, category: .date, location: "시청 커피 · 서울")
        let events = [a, b]
        var entry = PaymentMatching.autoLink(expense(), events: events)
        XCTAssertNil(entry.eventID)
        XCTAssertEqual(PaymentMatching.candidates(for: entry, events: events).map(\.id), [b.id, a.id])
        entry.setPaymentEvent(b)
        XCTAssertEqual(entry.eventID, b.id)
        XCTAssertTrue(PaymentMatching.candidates(for: entry, events: events).isEmpty)
        entry.setPaymentEvent(nil)
        XCTAssertNil(PaymentMatching.autoLink(entry, events: [a]).eventID)
        XCTAssertTrue(PaymentMatching.candidates(for: entry, events: events).isEmpty)
    }

    func testPaymentCalendarMustIncludeAllSelectedSourcesEvenWhenNoExternalEventWasFound() {
        let none = DeviceCalendars.Snapshot(events: [], selected: [], readAll: true)
        XCTAssertTrue(none.isComplete(for: [], hasAccess: false))
        let empty = DeviceCalendars.Snapshot(events: [], selected: ["work"], readAll: true)
        XCTAssertTrue(empty.isComplete(for: ["work"], hasAccess: true))
        XCTAssertFalse(empty.isComplete(for: ["work"], hasAccess: false))
        XCTAssertFalse(empty.isComplete(for: ["work", "home"], hasAccess: true))
        let partial = DeviceCalendars.Snapshot(events: [], selected: ["work", "home"], readAll: false)
        XCTAssertFalse(partial.isComplete(for: ["work", "home"], hasAccess: true))
    }

    func testAdvancePartialReimbursementAndLegacyExpense() {
        var entry = expense()
        entry.payment?.personalShare = 24_000
        XCTAssertEqual(entry.personalExpense, 24_000)
        XCTAssertEqual(entry.outstandingReimbursement, 24_000)
        entry.payment?.reimbursed = 10_000
        XCTAssertEqual(entry.outstandingReimbursement, 14_000)
        entry.payment?.reimbursed = 24_001
        XCTAssertFalse(entry.isValid)
        entry.payment?.personalShare = 0
        entry.payment?.reimbursed = 48_000
        XCTAssertTrue(entry.isValid)
        XCTAssertEqual(entry.personalExpense, 0)
        XCTAssertEqual(entry.outstandingReimbursement, 0)
        entry.payment = nil
        XCTAssertEqual(entry.personalExpense, 48_000)
        XCTAssertTrue(PaymentMatching.candidates(for: entry, events: [event("모임", -50, 50)]).isEmpty)
    }

    func testImportRetriesKeepEditedEntryAndPreserveLegacyRecords() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let legacy = JournalEntry(day: noon, kind: .memo, note: "기존 기록")
        _ = try JournalStore.save(legacy, replacing: nil, at: url)
        let originalBytes = try Data(contentsOf: url)
        XCTAssertFalse(String(decoding: originalBytes, as: UTF8.self).contains("\"payment\""))
        let entry = expense(fingerprint: String(repeating: "a", count: 64))
        let saved = try JournalStore.saveImportedPayment(entry, at: url)
        var edited = saved
        edited.note = "선물"
        edited.payment?.personalShare = 0
        _ = try JournalStore.save(edited, replacing: saved, at: url)
        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            var duplicate = entry
            duplicate.id = UUID()
            XCTAssertEqual(try? JournalStore.saveImportedPayment(duplicate, at: url), edited)
        }
        XCTAssertEqual(try JournalStore.load(from: url), [legacy, edited])
        var collision = entry
        collision.id = UUID()
        XCTAssertThrowsError(try JournalStore.save(collision, replacing: nil, at: url))
    }

    func testConcurrentFirstImportsKeepDistinctReceiptsAndNeverWriteRawTextAsFingerprint() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let entries = [expense(fingerprint: String(repeating: "a", count: 64)),
                       expense(fingerprint: String(repeating: "b", count: 64))]
        DispatchQueue.concurrentPerform(iterations: 12) { iteration in
            var receipt = entries[iteration % entries.count]
            receipt.id = UUID()
            do { _ = try JournalStore.saveImportedPayment(receipt, at: url) }
            catch { XCTFail("동시 결제 저장 실패: \(error)") }
        }
        let stored = try JournalStore.load(from: url)
        XCTAssertEqual(stored.count, 2)
        XCTAssertEqual(Set(stored.compactMap { $0.payment?.fingerprint }),
                       Set(entries.compactMap { $0.payment?.fingerprint }))
        let raw = expense(fingerprint: "카드 결제 알림 원문")
        XCTAssertThrowsError(try JournalStore.saveImportedPayment(raw, at: url))
        XCTAssertEqual(try JournalStore.load(from: url), stored)
    }
}
