import UIKit
import XCTest

final class PaymentFlowTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func openInbox() throws {
        app.terminate()
        app.open(try XCTUnwrap(URL(string: "dayfold://today")))
        let agenda = app.scrollViews["agendaPane"]
        XCTAssertTrue(agenda.waitForExistence(timeout: 8))
        let records = agenda.buttons["journalLibrary-all"]
        reveal(records, in: agenda)
        records.tap()
        let catalog = element("recordCatalogList")
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        let inbox = catalog.buttons["recordIndex-payments"]
        reveal(inbox, in: catalog)
        inbox.tap()
        XCTAssertTrue(app.buttons["expenseInboxImport"].waitForExistence(timeout: 5))
    }

    private func reveal(_ control: XCUIElement, in surface: XCUIElement) {
        for up in [true, false] {
            for _ in 0..<7 {
                if control.exists && control.isHittable { return }
                let top = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.3))
                let bottom = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.7))
                if up { bottom.press(forDuration: 0.05, thenDragTo: top) }
                else { top.press(forDuration: 0.05, thenDragTo: bottom) }
            }
        }
        XCTAssertTrue(control.isHittable, "화면에서 컨트롤을 찾을 수 없습니다. \(control)")
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// The home screen behind the sheet lists the same payment. It is a scroll view, the payments are a list.
    private func journalRows(merchant: String) -> XCUIElementQuery {
        app.collectionViews.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                         "journalEntry-", merchant))
    }

    private func message(merchant: String, transaction: String = "승인", paidAt: Date = Date().addingTimeInterval(-120)) -> String {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = TimeZone(identifier: "Asia/Seoul")
        clock.dateFormat = "MM/dd HH:mm"
        let date = clock.string(from: paidAt)
        return "[Web발신]\nDay카드 \(transaction)\n12,500원 일시불\n\(date)\n\(merchant)\n누적 230,000원"
    }

    @MainActor
    private func review(_ message: String) throws {
        try openInbox()
        app.buttons["expenseInboxImport"].tap()
        let paste = app.buttons["paymentImportPaste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        UIPasteboard.general.setItems([["public.utf8-plain-text": message]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: paste)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        paste.tap()
        let review = app.buttons["paymentImportReview"]
        XCTAssertTrue(review.isEnabled)
        review.tap()
    }

    private func waitForRemoval(_ control: XCUIElement) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed)
    }

    private func removeTestEntries(merchant: String) throws {
        try openInbox()
        var deleted = Set<String>()
        let rows = journalRows(merchant: merchant)
        while rows.firstMatch.exists {
            let row = rows.firstMatch
            let id = row.identifier
            guard deleted.insert(id).inserted else {
                XCTFail("테스트 결제가 삭제되지 않았습니다. \(id)")
                return
            }
            row.tap()
            let delete = app.buttons["journalDelete"]
            reveal(delete, in: app.collectionViews.firstMatch)
            delete.tap()
            app.buttons["삭제"].tap()
            waitForRemoval(app.buttons["journalSave"])
            try openInbox()
        }
    }

    @MainActor
    func testApprovalImportedOnceAndSettlementPersists() throws {
        let marker = UUID().uuidString
        let merchant = "CafeQA" + marker.prefix(4) + "x" + marker.suffix(4)
        let receipt = message(merchant: merchant)
        addTeardownBlock { try self.removeTestEntries(merchant: merchant) }
        for expected in ["지출을 기록했어요", "이미 기록한 결제예요"] {
            try review(receipt)
            let save = app.buttons["paymentImportSave"]
            XCTAssertTrue(save.waitForExistence(timeout: 5))
            save.tap()
            let result = element("paymentImportResult")
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            XCTAssertEqual(result.label, expected)
            app.buttons["완료"].tap()
        }

        try openInbox()
        let rows = journalRows(merchant: merchant)
        XCTAssertEqual(rows.count, 1)
        let id = rows.firstMatch.identifier
        rows.firstMatch.tap()
        let split = app.buttons["expenseSplitMode"]
        reveal(split, in: app.collectionViews.firstMatch)
        split.tap()
        app.buttons["절반 정산"].tap()
        app.buttons["journalSave"].tap()
        waitForRemoval(app.buttons["journalSave"])

        try openInbox()
        app.collectionViews.buttons[id].tap()
        let amount = app.textFields["journalAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual((amount.value as? String)?.filter(\.isNumber), "12500")
        let due = element("expenseOutstanding")
        reveal(due, in: app.collectionViews.firstMatch)
        XCTAssertEqual((due.value as? String)?.filter(\.isNumber), "6250")
    }

    @MainActor
    func testCancellationIsNotSavedAsPayment() throws {
        let merchant = "CancelQA" + UUID().uuidString.prefix(8)
        try review(message(merchant: merchant, transaction: "승인취소"))
        XCTAssertTrue(element("paymentImportError").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["paymentImportSave"].exists)
        try openInbox()
        XCTAssertEqual(journalRows(merchant: merchant).count, 0)
    }

    @MainActor
    func testNearbyPaymentCanSkipSuggestionAndKeepExpense() throws {
        let marker = UUID().uuidString.prefix(8)
        let title = "LunchQA" + marker
        let merchant = "NearbyQA" + marker
        let receipt = message(merchant: merchant, paidAt: Date().addingTimeInterval(-300))
        try openInbox()
        app.buttons["expenseInboxClose"].tap()
        let closeCatalog = app.buttons["recordCatalogClose"]
        XCTAssertTrue(closeCatalog.waitForExistence(timeout: 5))
        closeCatalog.tap()
        let add = app.buttons["agenda_add"]
        let agenda = app.scrollViews["agendaPane"]
        reveal(add, in: agenda)
        add.tap()
        app.buttons["planEvent"].tap()
        let field = app.textFields["eventTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(title)
        app.buttons["eventCategory"].tap()
        app.buttons["개인 약속"].tap()
        app.buttons["saveEvent"].tap()
        waitForRemoval(field)
        let event = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                     "agendaEvent-", title)).firstMatch
        reveal(event, in: agenda)
        let eventID = String(event.identifier.dropFirst("agendaEvent-".count))
        let eventURL = try XCTUnwrap(URL(string: "dayfold://event?id=" + eventID))
        addTeardownBlock {
            self.app.terminate()
            self.app.open(eventURL)
            guard field.waitForExistence(timeout: 8), field.value as? String == title else { return }
            let delete = self.app.buttons["deleteEvent"]
            self.reveal(delete, in: self.app.collectionViews.firstMatch)
            delete.tap()
            self.app.buttons["삭제"].tap()
            self.waitForRemoval(field)
        }
        addTeardownBlock { try self.removeTestEntries(merchant: merchant) }
        try review(receipt)
        app.buttons["paymentImportSave"].tap()
        XCTAssertTrue(element("paymentImportResult").waitForExistence(timeout: 6))
        XCTAssertTrue(element("paymentImportSuggestion").exists)
        app.buttons["완료"].tap()
        let row = journalRows(merchant: merchant).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let id = String(row.identifier.dropFirst("journalEntry-".count))
        let skip = app.buttons["expenseInboxSkip-" + id]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        waitForRemoval(skip)
        try openInbox()
        XCTAssertEqual(journalRows(merchant: merchant).count, 1)
        XCTAssertFalse(skip.exists)
    }

    private func openImport() {
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launchEnvironment["DAYFOLD_UI_TEST_EVENTS"] = UUID().uuidString
        app.launch()
        openPayments()
        app.buttons["expenseInboxImport"].tap()
        XCTAssertTrue(app.buttons["paymentImportReview"].waitForExistence(timeout: 5))
    }

    private func openPayments() {
        let agenda = app.scrollViews["agendaPane"]
        XCTAssertTrue(agenda.waitForExistence(timeout: 8))
        let records = agenda.buttons["journalLibrary-all"]
        reveal(records, in: agenda)
        records.tap()
        let catalog = element("recordCatalogList")
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        let inbox = catalog.buttons["recordIndex-payments"]
        reveal(inbox, in: catalog)
        inbox.tap()
        XCTAssertTrue(app.buttons["expenseInboxImport"].waitForExistence(timeout: 5))
    }

    /// Types at the end of the message, without the clipboard.
    private func write(_ text: String) {
        let field = element("paymentMessageText")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.9)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText(text)
        app.buttons["paymentImportDismissKeyboard"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    }

    private func clock(_ date: Date) -> String {
        String(message(merchant: "", paidAt: date).split(separator: "\n")[3])
    }

    @MainActor
    func testUnreadMessageShowsTheReasonNextToItUntilTheTextChanges() {
        openImport()
        let review = app.buttons["paymentImportReview"]
        let error = element("paymentImportError")
        XCTAssertFalse(review.isEnabled)
        XCTAssertTrue(element("paymentImportExample").exists)
        write("Day Card 승인 12,500원 사용처: Cloud Tea")
        review.tap()
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(error.isHittable)
        XCTAssertGreaterThanOrEqual(error.frame.minY, review.frame.maxY - 1)
        XCTAssertLessThan(error.frame.minY - review.frame.maxY, 44, "안내가 확인 버튼에서 떨어져 있습니다.")

        write(" " + clock(Date().addingTimeInterval(-120)))
        waitForRemoval(error)
        XCTAssertFalse(app.buttons["paymentImportSave"].exists)
        review.tap()
        let save = app.buttons["paymentImportSave"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "원문은 저장하지 않아요")).firstMatch.exists)
        save.tap()
        XCTAssertTrue(element("paymentImportResult").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["paymentImportOpenEntry"].exists)
        app.buttons["완료"].tap()
        XCTAssertTrue(journalRows(merchant: "Cloud Tea").firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(journalRows(merchant: "Cloud Tea").count, 1)
    }

    /// Adds an appointment near now, so that a saved payment suggests linking it.
    private func addLunch() {
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launchEnvironment["DAYFOLD_UI_TEST_EVENTS"] = UUID().uuidString
        app.launch()
        let agenda = app.scrollViews["agendaPane"]
        XCTAssertTrue(agenda.waitForExistence(timeout: 8))
        let add = app.buttons["agenda_add"]
        reveal(add, in: agenda)
        add.tap()
        app.buttons["planEvent"].tap()
        let title = app.textFields["eventTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap()
        title.typeText("Lunch")
        app.buttons["eventCategory"].tap()
        app.buttons["개인 약속"].tap()
        app.buttons["saveEvent"].tap()
        waitForRemoval(title)
    }

    @MainActor
    func testSavedResultIsInViewAtTheLargestText() {
        addLunch()
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        openPayments()
        let form = app.collectionViews.firstMatch
        func press(_ id: String) {
            let button = app.buttons[id]
            reveal(button, in: form)
            button.tap()
        }
        press("expenseInboxImport")
        write("Day Card 승인 12,500원 " + clock(Date().addingTimeInterval(-300)) + " Cloud Tea")
        press("paymentImportReview")
        press("paymentImportSave")
        let result = element("paymentImportResult")
        XCTAssertTrue(result.waitForExistence(timeout: 6), "저장 결과가 화면 밖에 있습니다.")
        XCTAssertTrue(result.isHittable)
        XCTAssertEqual(result.label, "지출을 기록했어요")
        // The suggestion makes the result longer than the screen.
        reveal(element("paymentImportSuggestion"), in: form)
    }

    @MainActor
    func testSavedPaymentOpensItsAppointmentChoiceInTheList() {
        addLunch()
        openPayments()
        app.buttons["expenseInboxImport"].tap()
        write("Day Card 승인 12,500원 " + clock(Date().addingTimeInterval(-300)) + " Cloud Tea")
        app.buttons["paymentImportReview"].tap()
        let save = app.buttons["paymentImportSave"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        let open = app.buttons["paymentImportOpenEntry"]
        XCTAssertTrue(open.waitForExistence(timeout: 6))
        open.tap()
        waitForRemoval(open)
        let row = journalRows(merchant: "Cloud Tea").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let id = String(row.identifier.dropFirst("journalEntry-".count))
        XCTAssertTrue(app.buttons["expenseInboxLink-" + id].isHittable)
        XCTAssertTrue(app.buttons["expenseInboxSkip-" + id].isHittable)
        XCTAssertEqual(journalRows(merchant: "Cloud Tea").count, 1)
    }

    @MainActor
    func testSamePaymentWrittenDifferentlyAsksBeforeSavingItAgain() {
        openImport()
        let paidAt = Date().addingTimeInterval(-120), short = clock(paidAt)
        let year = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "Asia/Seoul")!, from: paidAt).year!
        let review = app.buttons["paymentImportReview"], save = app.buttons["paymentImportSave"], alert = app.alerts.firstMatch
        func preview(_ date: String) {
            write("Day Card 승인 12,500원 " + date + " Cloud Tea")
            review.tap()
            XCTAssertTrue(save.waitForExistence(timeout: 5))
        }
        preview(short)
        save.tap()
        XCTAssertTrue(element("paymentImportResult").waitForExistence(timeout: 5))
        app.buttons["완료"].tap()
        let rows = journalRows(merchant: "Cloud Tea")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))

        app.buttons["expenseInboxImport"].tap()
        preview("\(year)/" + short)
        save.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertFalse(element("paymentImportResult").exists)
        alert.buttons["취소"].tap()
        waitForRemoval(alert)
        save.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["기록한 내역 열기"].tap()
        waitForRemoval(save)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)

        app.buttons["expenseInboxImport"].tap()
        preview("\(year)/" + short)
        save.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["그래도 따로 저장"].tap()
        XCTAssertTrue(element("paymentImportResult").waitForExistence(timeout: 5))
        XCTAssertEqual(element("paymentImportResult").label, "지출을 기록했어요")
        app.buttons["완료"].tap()
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
    }
}
