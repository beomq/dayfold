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

    /// Runs the service the app and the shortcut share, with a file of this test in place of the real journal.
    func testImportingAMessageTwiceKeepsOnePaymentAndNoneOfItsText() async throws {
        let token = UUID().uuidString
        let names = ["DAYFOLD_UI_TEST_JOURNAL", "DAYFOLD_UI_TEST_EVENTS"]
        for name in names { setenv(name, token, 1) }
        let folder = FileManager.default.temporaryDirectory
        let url = folder.appendingPathComponent("dayfold-ui-" + token + ".json")
        defer {
            for name in names { unsetenv(name) }
            try? FileManager.default.removeItem(at: url)
        }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = TimeZone(identifier: "Asia/Seoul")
        clock.dateFormat = "yyyy/MM/dd HH:mm"
        let text = "[Web발신]\nDay카드(1234) 승인\n홍*동님\n12,500원 일시불\n"
            + clock.string(from: Date().addingTimeInterval(-120)) + "\n구름찻집\n누적 230,000원"

        let first = try await PaymentImportService.save(CardMessageParser.parse(text), item: "보리차")
        let second = try await PaymentImportService.save(CardMessageParser.parse(text), item: "다른 품목")
        XCTAssertFalse(first.alreadyRecorded)
        XCTAssertTrue(second.alreadyRecorded)
        XCTAssertEqual(second.entry, first.entry)

        let stored = try JournalStore.load(from: url)
        XCTAssertEqual(stored, [first.entry])
        XCTAssertEqual(stored.first?.amount, 12_500)
        let file = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertTrue(file.contains("구름찻집"))
        for part in ["Web발신", "Day카드", "1234)", "홍*동", "승인", "일시불", "누적", "230,000"] {
            XCTAssertFalse(file.contains(part), part)
        }
    }

    func testEveryShortcutResultIsOneSentenceWithAtMostOneNextStep() {
        func sentences(_ text: String) -> Int { text.filter { ".?!".contains($0) }.count }
        let reasons: [CardMessageParser.ParseError] = [.missingBody, .senderNumberOnly, .notDomesticApproval,
                                                       .unclearAmount, .unclearTime, .unclearMerchant]
        for outcome in [PaymentShortcutRun.Outcome.saved, .duplicate] {
            XCTAssertEqual(sentences(outcome.result), 1)
            XCTAssertNil(outcome.nextStep)
        }
        for outcome in [PaymentShortcutRun.Outcome.locked, .saveFailed] + reasons.map({ .rejected($0) }) {
            XCTAssertEqual(sentences(outcome.result), 1, outcome.result)
            XCTAssertEqual(outcome.nextStep.map(sentences), 1, outcome.result)
        }
        for reason in reasons {
            XCTAssertFalse(reason.nextStep(inShortcut: false).contains("단축어"), "붙여넣은 문자에는 단축어 설정을 안내하지 않습니다.")
        }
    }

    private func koreanEvening(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var seoul = Calendar(identifier: .gregorian)
        seoul.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return seoul.date(from: DateComponents(year: year, month: month, day: day, hour: 20))!
    }

    func testMessageRewrittenWithItsYearFindsThePaymentAlreadyRecorded() throws {
        let october = koreanEvening(2026, 10, 3), december = koreanEvening(2026, 12, 20)
        let message = "Day카드 승인 12,500원 10/03 12:40 구름찻집"
        let first = try CardMessageParser.parse(message, receivedAt: october)
        let entry = JournalEntry(day: first.paidAt, kind: .expense, subject: first.merchant, amount: first.amount,
                                 payment: PaymentRecord(paidAt: first.paidAt, fingerprint: first.fingerprint))
        let rewritten = try CardMessageParser.parse(message.replacingOccurrences(of: "10/03", with: "2026/10/03"), receivedAt: december)
        XCTAssertNotEqual(rewritten.fingerprint, first.fingerprint)
        XCTAssertEqual(PaymentImportService.recorded(like: rewritten, in: [entry]), entry)
        // The same message keeps its own rule and is not asked about.
        XCTAssertNil(PaymentImportService.recorded(like: first, in: [entry]))

        var typedByHand = entry
        typedByHand.payment?.fingerprint = nil
        XCTAssertEqual(PaymentImportService.recorded(like: rewritten, in: [typedByHand]), typedByHand)
        for change in [("12:40", "12:41"), ("12,500", "12,600"), ("10/03", "10/02")] {
            let text = message.replacingOccurrences(of: change.0, with: change.1).replacingOccurrences(of: "10/0", with: "2026/10/0")
            let other = try CardMessageParser.parse(text, receivedAt: december)
            XCTAssertNil(PaymentImportService.recorded(like: other, in: [entry]), change.1)
        }
        // After saving it separately, sending either message again asks nothing more.
        var second = entry
        second.id = UUID()
        second.payment?.fingerprint = rewritten.fingerprint
        XCTAssertNil(PaymentImportService.recorded(like: rewritten, in: [entry, second]))
    }

    func testTheExampleOnTheScreenIsReadOnAnyDay() throws {
        for day in 0..<800 {
            let date = koreanEvening(2026, 12, 31).addingTimeInterval(Double(day) * 86_400)
            let example = try CardMessageParser.parse(PaymentImportView.example, receivedAt: date)
            XCTAssertEqual(example.amount, 12_500)
            XCTAssertEqual(example.merchant, "구름찻집")
        }
    }

    func testPuttingTheYearIntoTheDateAsToldMakesAnOldMessageReadable() throws {
        let december = koreanEvening(2026, 12, 20)
        let message = "Day카드 승인 12,500원 10/03 12:40 구름찻집"
        XCTAssertThrowsError(try CardMessageParser.parse(message, receivedAt: december)) { error in
            XCTAssertEqual(error as? CardMessageParser.ParseError, .unclearTime)
        }
        // The advice shows the form of a whole date. Written in that form, the date in the message is read.
        let advice = CardMessageParser.ParseError.unclearTime.nextStep(inShortcut: false)
        let form = try XCTUnwrap(advice.range(of: #"[0-9]{4}/[0-9]{2}/[0-9]{2} [0-9]{2}:[0-9]{2}"#, options: .regularExpression))
        XCTAssertNoThrow(try CardMessageParser.parse(message.replacingOccurrences(of: "10/03 12:40", with: advice[form]), receivedAt: december))
        XCTAssertNoThrow(try CardMessageParser.parse(message.replacingOccurrences(of: "10/03", with: "2026/10/03"), receivedAt: december))
        XCTAssertFalse(CardMessageParser.ParseError.unclearTime.nextStep(inShortcut: true).contains("문자"),
                       "단축어에서는 고칠 문자가 화면에 없습니다.")
    }

    private func rewrittenOctoberPayment() throws -> ParsedCardPayment {
        try CardMessageParser.parse("Day카드 승인 12,500원 2026/10/03 12:40 구름찻집", receivedAt: koreanEvening(2026, 12, 20))
    }

    private func recordedOctoberPayment(at merchant: String) throws -> JournalEntry {
        let paidAt = try rewrittenOctoberPayment().paidAt
        return JournalEntry(day: paidAt, kind: .expense, subject: merchant, amount: 12_500,
                            payment: PaymentRecord(paidAt: paidAt, fingerprint: String(repeating: "a", count: 64)))
    }

    func testAPaymentIsFoundAgainWhenItsMerchantWasEditedOrSpacedDifferently() throws {
        let payment = try rewrittenOctoberPayment()
        for merchant in ["구름찻집 강남점", "구름 찻집", "바람찻집", ""] {
            let entry = try recordedOctoberPayment(at: merchant)
            XCTAssertEqual(PaymentImportService.recorded(like: payment, in: [entry]), entry, merchant)
        }
        let other = try recordedOctoberPayment(at: "바람찻집")
        for merchant in ["구름찻집", "구름 찻집"] {
            let same = try recordedOctoberPayment(at: merchant)
            for entries in [[other, same], [same, other]] {
                XCTAssertEqual(PaymentImportService.recorded(like: payment, in: entries), same, merchant)
            }
        }
    }

    func testTheQuestionShowsTheRecordedMerchantAndCallsOnlyTheSameNameTheSamePayment() throws {
        let payment = try rewrittenOctoberPayment()
        func question(_ merchant: String) throws -> (title: String, message: String) {
            PaymentImportService.question(about: try recordedOctoberPayment(at: merchant), for: payment)
        }
        let same = try question("구름찻집")
        XCTAssertEqual(try question("구름 찻집").title, same.title)
        for merchant in ["구름찻집 강남점", "바람찻집"] {
            XCTAssertNotEqual(try question(merchant).title, same.title)
            XCTAssertTrue(try question(merchant).message.contains("‘" + merchant + "’"))
        }
        XCTAssertNotEqual(try question("").title, same.title)
        XCTAssertFalse(try question("").message.contains("‘’"))
    }
}
