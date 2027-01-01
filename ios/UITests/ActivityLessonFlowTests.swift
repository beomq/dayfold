import XCTest

final class ActivityLessonFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var agenda: XCUIElement { app.scrollViews["agendaPane"] }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchEnvironment["DAYFOLD_UI_TEST_JOURNAL"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(agenda.waitForExistence(timeout: 8))
    }

    private func tap(_ control: XCUIElement, in surface: XCUIElement? = nil,
                     file: StaticString = #filePath, line: UInt = #line) {
        if let surface, !control.isHittable {
            for towardBottom in [true, false] {
                for _ in 0..<5 {
                    if control.isHittable { break }
                    let high = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
                    let low = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.74))
                    if towardBottom { low.press(forDuration: 0.05, thenDragTo: high) }
                    else { high.press(forDuration: 0.05, thenDragTo: low) }
                }
                if control.isHittable { break }
            }
        }
        XCTAssertTrue(control.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(control.isHittable, "조작할 수 없는 항목 \(control)", file: file, line: line)
        control.tap()
    }

    private func input(_ text: String, id: String, dismiss: String) {
        let field = app.textFields[id]
        tap(field, in: app.collectionViews.firstMatch)
        field.typeText(text)
        tap(app.buttons[dismiss])
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func buttons(prefix: String, containing text: String = "") -> XCUIElementQuery {
        if text.isEmpty {
            return app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
        }
        return app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", prefix, text))
    }

    private func expect(_ control: XCUIElement, value expected: String, exact: Bool = false,
                        file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: exact ? "value == %@" : "value CONTAINS %@", expected)
        let match = XCTNSPredicateExpectation(predicate: predicate, object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 5), .completed,
                       "기대값 \(expected), 실제 \(String(describing: control.value))", file: file, line: line)
    }

    private func openLibrary(_ kind: String) {
        tap(agenda.buttons["journalLibrary-all"], in: agenda)
        let catalog = element("recordCatalogList")
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        tap(catalog.buttons["recordIndex-" + kind], in: catalog)
    }

    private func returnToHome(from close: XCUIElement) {
        tap(close)
        let catalog = element("recordCatalogList")
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        tap(app.buttons["recordCatalogClose"])
        XCTAssertTrue(agenda.waitForExistence(timeout: 5))
    }

    private func openActivity() {
        openLibrary("activity")
        XCTAssertTrue(app.buttons["activityAdd"].waitForExistence(timeout: 5))
    }

    private func addActivity(_ title: String, scheduled: Bool) {
        tap(app.buttons["activityAdd"])
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        input(title, id: "routineTitle", dismiss: "routineDismissKeyboard")
        if scheduled { tap(app.buttons["routineWeekly"]) }
        tap(app.buttons["routineSave"])
    }

    func testActivityCompletionAndDeferralKeepReasonOnOriginalDay() throws {
        let title = "Study"
        openActivity()
        addActivity(title, scheduled: true)
        let check = buttons(prefix: "activityCheck-", containing: title).firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        let id = String(check.identifier.dropFirst("activityCheck-".count))
        XCTAssertNotNil(UUID(uuidString: id))
        tap(check)
        expect(check, value: "완료", exact: true)
        tap(check)
        expect(check, value: "미완료", exact: true)

        tap(app.buttons["activityMore-" + id])
        tap(app.buttons["routineMiss-" + id])
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        tap(app.buttons["routineReason-overtime"])
        tap(app.buttons["routineMissTomorrow"])
        capture("activity-defer")
        tap(app.buttons["routineMissSave"])
        expect(check, value: "야근")

        tap(app.buttons["activityDateNext"])
        expect(check, value: "미룸")
        XCTAssertEqual(buttons(prefix: "activityCheck-", containing: title).count, 1,
                       "반복일과 미룬 날이 겹치면 한 번만 표시합니다.")
        app.terminate()
        app.launch()
        openActivity()
        expect(check, value: "야근")
    }

    func testCasualActivityCanBeCheckedWithoutAnExplanation() {
        openActivity()
        addActivity("Drama", scheduled: false)
        let check = buttons(prefix: "activityCheck-", containing: "Drama").firstMatch
        tap(check)
        expect(check, value: "완료", exact: true)
        tap(check)
        expect(check, value: "미완료", exact: true)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        returnToHome(from: app.navigationBars["루틴·활동 체크"].buttons["닫기"])
    }

    private func openExpenseLibrary() {
        openLibrary("expense")
        XCTAssertTrue(app.buttons["archiveAdd-expense"].waitForExistence(timeout: 5))
    }

    private func createExpense(_ merchant: String) throws -> String {
        openExpenseLibrary()
        tap(app.buttons["archiveAdd-expense"])
        input(merchant, id: "journalSubject", dismiss: "journalDismissKeyboard")
        input("450000", id: "journalAmount", dismiss: "journalDismissKeyboard")
        tap(app.buttons["journalSave"])
        let row = buttons(prefix: "journalEntry-", containing: merchant).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let id = String(row.identifier.dropFirst("journalEntry-".count))
        XCTAssertNotNil(UUID(uuidString: id))
        returnToHome(from: app.navigationBars["월별 지출 분석"].buttons["닫기"])
        return id
    }

    private func openLessons() {
        openLibrary("lessons")
        XCTAssertTrue(app.buttons["lessonAddPass"].waitForExistence(timeout: 5))
    }

    func testLessonRenewalReusesExpenseAndUndoRestoresBalance() throws {
        let merchant = "PT Studio"
        let passTitle = "PT Pass"
        let expenseID = try createExpense(merchant)
        openLessons()
        tap(app.buttons["lessonAddPass"])
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        input(passTitle, id: "lessonTitle", dismiss: "lessonDismissKeyboard")
        input("30", id: "lessonCount", dismiss: "lessonDismissKeyboard")
        input("8", id: "lessonInitialUsed", dismiss: "lessonDismissKeyboard")
        tap(app.buttons["lessonPaymentMode"])
        tap(app.buttons["기존 지출 연결"])
        tap(app.buttons["lessonPickExpense"])
        tap(app.buttons["lessonExpense-" + expenseID])
        tap(app.buttons["lessonSavePurchase"])
        let balance = element("lessonBalance")
        expect(balance, value: "총 30회 중 8회 사용, 22회 남음", exact: true)

        tap(app.buttons["lessonAttendNow"])
        expect(balance, value: "총 30회 중 9회 사용, 21회 남음", exact: true)
        XCTAssertFalse(app.buttons["lessonAttendNow"].isEnabled)
        let detail = element("lessonDetailList")
        let undo = buttons(prefix: "lessonUndo-").firstMatch
        tap(undo, in: detail)
        expect(balance, value: "총 30회 중 8회 사용, 22회 남음", exact: true)

        let session = buttons(prefix: "lessonSessionMenu-").firstMatch
        XCTAssertFalse(session.exists, "예약 없이 남긴 출석은 취소해도 일정이 생기지 않습니다.")
        tap(app.buttons["lessonSchedule"], in: detail)
        tap(app.buttons["lessonSaveSchedule"])
        tap(session, in: detail)
        tap(app.buttons["수업 취소 · 차감 없음"])
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        expect(balance, value: "22회 남음")
        tap(undo, in: detail)
        tap(session, in: detail)
        tap(app.buttons["결석 · 1회 차감"])
        tap(app.buttons["1회 차감"])
        expect(balance, value: "21회 남음")
        tap(undo, in: detail)
        expect(balance, value: "22회 남음")

        tap(app.buttons["lessonRenew"], in: detail)
        input("10", id: "lessonCount", dismiss: "lessonDismissKeyboard")
        tap(app.buttons["lessonPaymentMode"])
        tap(app.buttons["새 지출 기록"])
        input("90000", id: "lessonAmount", dismiss: "lessonDismissKeyboard")
        tap(app.buttons["lessonSavePurchase"])
        expect(balance, value: "총 40회 중 8회 사용, 32회 남음", exact: true)
        capture("lesson-renewed")
        let paid = element("lessonPaidTotal")
        for _ in 0..<4 where !paid.isHittable { detail.swipeUp() }
        expect(paid, value: "540,000원", exact: true)

        app.terminate()
        app.launch()
        openLessons()
        tap(buttons(prefix: "lessonRow-", containing: passTitle).firstMatch)
        expect(balance, value: "총 40회 중 8회 사용, 32회 남음", exact: true)
        returnToHome(from: app.navigationBars[passTitle].buttons["lessonClose"])
        app.terminate()
        app.launch()
        openExpenseLibrary()
        let archive = element("journalArchiveList")
        let total = element("journalExpenseTotal")
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.label, "540,000원")
        // The home screen behind the archive lists the expenses of today as well.
        let entries = archive.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "journalEntry-"))
        let original = archive.buttons["journalEntry-" + expenseID]
        for _ in 0..<5 where !original.isHittable { archive.swipeUp() }
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        XCTAssertTrue(original.label.contains("450,000원"))
        XCTAssertEqual(entries.matching(NSPredicate(format: "label CONTAINS %@", "90,000원")).count, 1)
        XCTAssertEqual(entries.count, 2,
                       "기존 지출 연결은 새 지출을 추가하지 않고, 새 결제만 한 건 추가합니다.")
    }

    func testLessonConfirmationsKeepTheDraftAndStateTheBalance() {
        let title = "PT Pass"
        let alert = app.alerts.firstMatch
        openLessons()
        tap(app.buttons["lessonAddPass"])
        input(title, id: "lessonTitle", dismiss: "lessonDismissKeyboard")
        tap(app.buttons["취소"].firstMatch)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["변경 사항 버리기"].exists)
        tap(alert.buttons["계속 작성"])
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        expect(app.textFields["lessonTitle"], value: title, exact: true)
        input("5", id: "lessonCount", dismiss: "lessonDismissKeyboard")
        tap(app.buttons["lessonSavePurchase"])

        let detail = element("lessonDetailList")
        let balance = element("lessonBalance")
        expect(balance, value: "5회 남음")
        tap(app.buttons["lessonSchedule"], in: detail)
        tap(app.buttons["lessonSaveSchedule"])
        let session = buttons(prefix: "lessonSessionMenu-").firstMatch
        tap(session, in: detail)
        tap(app.buttons["결석 · 1회 차감"])
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "5회에서 4회")).firstMatch.exists)
        tap(alert.buttons["취소"])
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        expect(balance, value: "5회 남음")
        tap(session, in: detail)
        tap(app.buttons["결석 · 1회 차감"])
        tap(alert.buttons["1회 차감"])
        expect(balance, value: "4회 남음")
    }
}
