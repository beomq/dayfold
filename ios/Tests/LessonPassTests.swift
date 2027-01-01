import Foundation
import XCTest
@testable import Dayfold

final class LessonPassTests: XCTestCase {
    private let passID = UUID()
    private let purchaseDay = Date(timeIntervalSince1970: 1_700_000_000)
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try super.tearDownWithError()
    }

    private func buy(_ count: Int, payment: LessonPayment = .none, creating: Bool = true,
                     id: UUID = UUID(), date: Date? = nil) throws {
        try JournalStore.purchaseLessons(passID: passID, title: "PT", creating: creating, purchaseID: id,
                                         date: date ?? purchaseDay, count: count, payment: payment, at: url)
    }

    private func pass() throws -> LessonPass {
        try XCTUnwrap(JournalStore.lessonPasses(at: url).first { $0.id == passID })
    }

    private func session(_ id: UUID) throws -> LessonSession {
        try XCTUnwrap(pass().sessions.first { $0.id == id })
    }

    private func save(_ session: LessonSession, replacing original: LessonSession? = nil) throws {
        try JournalStore.saveLessonSession(session, in: passID, replacing: original, at: url)
    }

    func testFirstPurchasePreservesV1JournalAndRenewalRetriesKeepOneExpensePerPurchase() throws {
        struct OldJournal: Encodable {
            let version = 1
            let entries: [JournalEntry]
        }
        let memo = JournalEntry(day: purchaseDay, note: "기존 메모", createdAt: purchaseDay)
        try JSONEncoder().encode(OldJournal(entries: [memo])).write(to: url)
        XCTAssertTrue(try JournalStore.lessonPasses(at: url).isEmpty)

        let initialPurchase = UUID()
        try buy(30, payment: .newExpense(900_000), id: initialPurchase)
        try buy(30, payment: .newExpense(900_000), id: initialPurchase)
        for day in 1...8 {
            let attended = LessonSession(date: purchaseDay.addingTimeInterval(Double(day) * 86_400), status: .attended)
            try save(attended)
        }
        XCTAssertEqual(try pass().remaining, 22)

        let renewal = UUID()
        let renewalDay = purchaseDay.addingTimeInterval(9 * 86_400)
        try buy(10, payment: .newExpense(300_000), creating: false, id: renewal, date: renewalDay)
        try buy(10, payment: .newExpense(300_000), creating: false, id: renewal, date: renewalDay)
        let current = try pass()
        XCTAssertEqual(current.total, 40)
        XCTAssertEqual(current.used, 8)
        XCTAssertEqual(current.remaining, 32)
        XCTAssertEqual(current.purchases.count, 2)
        let extensionPurchase = try XCTUnwrap(current.purchases.first { $0.id == renewal })
        XCTAssertEqual(extensionPurchase.date, renewalDay)
        XCTAssertEqual(extensionPurchase.count, 10)
        XCTAssertEqual(extensionPurchase.amount, 300_000)
        let journal = try JournalStore.load(from: url)
        XCTAssertTrue(journal.contains(memo))
        let expenses = journal.filter { $0.kind == .expense }
        XCTAssertEqual(expenses.compactMap(\.amount).sorted(), [300_000, 900_000])
        XCTAssertEqual(Set(current.purchases.compactMap(\.expenseID)), Set(expenses.map(\.id)))
    }

    func testPartlyUsedPassHasOpeningBalanceAndRejectsNewUsedCreditsOnRenewal() throws {
        let initial = UUID()
        func register(used: Int) throws {
            try JournalStore.purchaseLessons(passID: passID, title: "PT", creating: true, purchaseID: initial,
                                             date: purchaseDay, count: 30, payment: .none, initialUsed: used, at: url)
        }
        XCTAssertThrowsError(try register(used: -1))
        XCTAssertThrowsError(try register(used: 31))
        try register(used: 8)
        try register(used: 8)
        XCTAssertThrowsError(try register(used: 3))
        XCTAssertEqual(try pass().remaining, 22)
        XCTAssertTrue(try pass().sessions.isEmpty)

        let renewal = UUID()
        XCTAssertThrowsError(try JournalStore.purchaseLessons(passID: passID, title: "PT", creating: false,
                                                             purchaseID: renewal, date: purchaseDay, count: 10,
                                                             payment: .newExpense(50_000), initialUsed: 1, at: url))
        XCTAssertTrue(try JournalStore.load(from: url).isEmpty)
        try buy(10, creating: false, id: renewal)
        XCTAssertEqual(try pass().used, 8)
        XCTAssertEqual(try pass().remaining, 32)
    }

    func testWorkoutCalendarOptInCanChangeIndependentlyOfAttendanceAndPurchaseRetries() throws {
        let purchase = UUID()
        func register() throws {
            try JournalStore.purchaseLessons(passID: passID, title: "PT", creating: true, purchaseID: purchase,
                                             date: purchaseDay, count: 4, payment: .newExpense(120_000),
                                             showOnWorkoutCalendar: true, at: url)
        }
        try register()
        XCTAssertTrue(try pass().isWorkoutPass)
        try save(LessonSession(date: purchaseDay, status: .attended))
        try JournalStore.setLessonWorkoutCalendar(false, for: passID, at: url)
        try register()
        XCTAssertFalse(try pass().isWorkoutPass)
        try JournalStore.setLessonWorkoutCalendar(true, for: passID, at: url)
        try buy(2, creating: false)
        let renewed = try pass()
        XCTAssertTrue(renewed.isWorkoutPass)
        XCTAssertEqual(renewed.remaining, 5)
        XCTAssertEqual(renewed.sessions.count, 1)
        XCTAssertEqual(try JournalStore.load(from: url).map(\.amount), [120_000])
    }

    func testPassWithoutWorkoutCalendarFieldIsOptedOutEvenWhenNamedPT() throws {
        try buy(3)
        let data = try JSONEncoder().encode(pass())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["workoutCalendar"])
        XCTAssertFalse(try JSONDecoder().decode(LessonPass.self, from: data).isWorkoutPass)
    }

    func testMovingAndCancellingKeepsCreditsAndUndoRestoresOnlyOne() throws {
        try buy(1)
        let booking = LessonSession(date: purchaseDay)
        try save(booking)
        let booked = try session(booking.id)
        let overlapping = LessonSession(date: booked.date.addingTimeInterval(15))
        XCTAssertThrowsError(try save(overlapping))
        XCTAssertEqual(try pass().sessions.map(\.id), [booked.id])
        var move = booked
        move.date = purchaseDay.addingTimeInterval(86_400)
        try save(move, replacing: booked)
        let moved = try session(booked.id)
        XCTAssertEqual(try pass().remaining, 1)

        var stale = booked
        stale.status = .attended
        XCTAssertThrowsError(try save(stale, replacing: booked))
        var cancel = moved
        cancel.status = .cancelled
        try save(cancel, replacing: moved)
        let cancelled = try session(booked.id)
        XCTAssertEqual(try pass().remaining, 1)
        var restore = cancelled
        restore.status = .scheduled
        try save(restore, replacing: cancelled)
        let scheduled = try session(booked.id)

        var markAbsent = scheduled
        markAbsent.status = .chargedAbsence
        try save(markAbsent, replacing: scheduled)
        try save(markAbsent, replacing: scheduled)
        let absent = try session(booked.id)
        XCTAssertEqual(try pass().used, 1)
        XCTAssertThrowsError(try save(LessonSession(date: purchaseDay, status: .attended)))
        XCTAssertEqual(try pass().remaining, 0)

        try JournalStore.undoLessonSession(absent, in: passID, at: url)
        try JournalStore.undoLessonSession(absent, in: passID, at: url)
        XCTAssertEqual(try pass().remaining, 1)
        XCTAssertEqual(try pass().sessions.count, 1)
        XCTAssertEqual(try session(booked.id).date, moved.date)
        XCTAssertEqual(try session(booked.id).status, .scheduled)
    }

    func testQuickAttendancePrefersEarliestBookingAndLeavesSecondClassForExplicitCheckIn() throws {
        try buy(2)
        let day = Calendar.current.startOfDay(for: purchaseDay)
        let morning = LessonSession(date: day.addingTimeInterval(9 * 3600))
        let afternoon = LessonSession(date: day.addingTimeInterval(14 * 3600))
        try save(afternoon)
        try save(morning)
        let now = day.addingTimeInterval(17 * 3600)
        try JournalStore.attendLessonToday(in: passID, now: now, at: url)
        try JournalStore.attendLessonToday(in: passID, now: now.addingTimeInterval(120), at: url)
        XCTAssertEqual(try pass().sessions.count, 2)
        XCTAssertEqual(try session(morning.id).status, .attended)
        let secondClass = try session(afternoon.id)
        XCTAssertEqual(secondClass.status, .scheduled)
        XCTAssertEqual(try pass().remaining, 1)

        var attended = secondClass
        attended.status = .attended
        try save(attended, replacing: secondClass)
        XCTAssertEqual(try pass().remaining, 0)
        XCTAssertThrowsError(try JournalStore.attendLessonToday(in: passID, now: now.addingTimeInterval(86_400), at: url))
        XCTAssertEqual(try pass().sessions.count, 2)
    }

    func testConcurrentQuickAttendanceCreatesOneChargeAndUndoRemovesUnbookedSession() throws {
        try buy(3)
        let now = purchaseDay
        let id = passID
        let destination = url
        DispatchQueue.concurrentPerform(iterations: 6) { offset in
            do {
                try JournalStore.attendLessonToday(in: id, now: now.addingTimeInterval(Double(offset)), at: destination)
            } catch {
                XCTFail("같은 날짜의 출석을 다시 처리할 수 없어요. \(error)")
            }
        }
        let charged = try XCTUnwrap(pass().sessions.first)
        XCTAssertEqual(try pass().sessions.count, 1)
        XCTAssertEqual(charged.status, .attended)
        XCTAssertEqual(try pass().remaining, 2)

        try JournalStore.undoLessonSession(charged, in: passID, at: url)
        try JournalStore.undoLessonSession(charged, in: passID, at: url)
        XCTAssertTrue(try pass().sessions.isEmpty)
        XCTAssertEqual(try pass().remaining, 3)
    }

    func testRetriedUndoOfOldAttendancePreservesTheLaterAttendanceOnSameBooking() throws {
        try buy(1)
        let booking = LessonSession(date: purchaseDay)
        try save(booking)
        try JournalStore.attendLessonToday(in: passID, now: purchaseDay, at: url)
        let firstAttendance = try session(booking.id)
        try JournalStore.undoLessonSession(firstAttendance, in: passID, at: url)
        try JournalStore.undoLessonSession(firstAttendance, in: passID, at: url)
        XCTAssertEqual(try session(booking.id).status, .scheduled)
        XCTAssertEqual(try pass().remaining, 1)

        try JournalStore.attendLessonToday(in: passID, now: purchaseDay, at: url)
        XCTAssertThrowsError(try JournalStore.undoLessonSession(firstAttendance, in: passID, at: url))
        let laterAttendance = try session(booking.id)
        XCTAssertEqual(laterAttendance.status, .attended)
        XCTAssertEqual(laterAttendance.date, booking.date)
        XCTAssertEqual(try pass().remaining, 0)
        try JournalStore.undoLessonSession(laterAttendance, in: passID, at: url)
        XCTAssertEqual(try pass().remaining, 1)
    }

    func testImportedPaymentLinksOnceAndKeepsLastAmountAfterExpenseDeletion() throws {
        let card = JournalEntry(day: purchaseDay, kind: .expense, subject: "체육관", amount: 200_000,
                                createdAt: purchaseDay,
                                payment: PaymentRecord(paidAt: purchaseDay, fingerprint: String(repeating: "a", count: 64)))
        _ = try JournalStore.saveImportedPayment(card, at: url)
        try buy(5, payment: .existingExpense(card.id))
        XCTAssertEqual(try pass().purchases.first?.expenseID, card.id)
        XCTAssertEqual(try JournalStore.load(from: url), [card])
        XCTAssertThrowsError(try JournalStore.purchaseLessons(passID: UUID(), title: "수영", creating: true,
                                                             purchaseID: UUID(), date: purchaseDay, count: 5,
                                                             payment: .existingExpense(card.id), at: url))
        XCTAssertEqual(try JournalStore.lessonPasses(at: url).count, 1)

        var corrected = card
        corrected.amount = 190_000
        _ = try JournalStore.save(corrected, replacing: card, at: url)
        XCTAssertEqual(try pass().purchases.first?.amount, 190_000)
        XCTAssertEqual(try JournalStore.saveImportedPayment(card, at: url), corrected)
        _ = try JournalStore.delete(corrected, at: url)
        let retained = try XCTUnwrap(pass().purchases.first)
        XCTAssertNil(retained.expenseID)
        XCTAssertEqual(retained.amount, 190_000)
        XCTAssertEqual(try pass().remaining, 5)
        XCTAssertTrue(try JournalStore.load(from: url).isEmpty)
    }

    func testRejectedPurchaseLeavesBothCreditsAndExpensesUnchanged() throws {
        try buy(2)
        let originalPurchase = try XCTUnwrap(pass().purchases.first)
        let before = try Data(contentsOf: url)
        XCTAssertThrowsError(try buy(3, id: originalPurchase.id))
        XCTAssertThrowsError(try buy(0, payment: .newExpense(80_000), creating: false))
        XCTAssertThrowsError(try buy(2, payment: .newExpense(0), creating: false))
        XCTAssertThrowsError(try buy(2, payment: .existingExpense(UUID()), creating: false))
        XCTAssertThrowsError(try buy(2, payment: .newExpense(80_000), creating: true))
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testConcurrentClassesCannotBothConsumeLastCredit() async throws {
        try buy(1)
        let sessions = [LessonSession(date: purchaseDay, status: .attended),
                        LessonSession(date: purchaseDay.addingTimeInterval(86_400), status: .chargedAbsence)]
        let id = passID
        let destination = url
        let successes = await withTaskGroup(of: Bool.self) { group in
            for session in sessions {
                group.addTask {
                    do {
                        try JournalStore.saveLessonSession(session, in: id, replacing: nil, at: destination)
                        return true
                    } catch {
                        return false
                    }
                }
            }
            var count = 0
            for await success in group where success { count += 1 }
            return count
        }
        XCTAssertEqual(successes, 1)
        XCTAssertEqual(try pass().sessions.count, 1)
        XCTAssertEqual(try pass().remaining, 0)
    }

    func testChargeNoticeMatchesTheBalanceAfterTheAbsenceIsSaved() throws {
        try buy(5)
        let booking = LessonSession(date: purchaseDay)
        try save(booking)
        let notice = try pass().chargeNotice(for: booking)
        var absence = booking
        absence.status = .chargedAbsence
        try save(absence, replacing: booking)
        XCTAssertEqual(try pass().remaining, 4)
        XCTAssertTrue(notice.contains("5회에서 4회"), notice)
    }
}
